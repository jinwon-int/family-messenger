// Room key packages: publish and consume (handlers in server.go; the lobby pool
// is lobby.go).
package main

import (
	"database/sql"
	"errors"
	"fmt"
	"time"
)

var errNoKeyPackage = fmt.Errorf("no live key package")

// keyPackagesResult is postKeyPackages' outcome in store terms.
type keyPackagesResult = keyPackagesResponse

// postKeyPackages stores key packages with a shared TTL and a per-device live
// cap, sweeping expired rows in the same transaction. A (room, device, ref)
// that already holds byte-identical bytes is accepted idempotently and not
// counted against the cap; different bytes under a stored ref are a conflict
// (M5), so a lost response can be retried but a ref can never be repointed.
func (s *relay) postKeyPackages(room, device string, pkgs []keyPackageInput) (keyPackagesResult, error) {
	now := time.Now().Unix()
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		return keyPackagesResult{}, err
	}
	defer tx.Rollback()
	// M3b: policy-active gate before any room state is touched, so a denied
	// device cannot even materialize a room row. A nil active set (no
	// -device-state) means enforcement is off: every device may post.
	if active, err := s.enforceDevicePolicy(); err != nil {
		return keyPackagesResult{}, err
	} else if active != nil {
		if _, ok := active[device]; !ok {
			return keyPackagesResult{}, deviceNotAllowed{Device: device}
		}
	}
	if _, _, err := s.ensureRoom(tx, room, "", device, now); err != nil {
		return keyPackagesResult{}, err
	}
	row, err := readRoom(tx, room)
	if err != nil {
		return keyPackagesResult{}, err
	}
	if row.closed {
		return keyPackagesResult{}, errClosed
	}
	if _, err := tx.Exec(`DELETE FROM mls_keypackages WHERE expires_at <= ?`, now); err != nil {
		return keyPackagesResult{}, err
	}
	var fresh []keyPackageInput
	res := keyPackagesResult{}
	for _, pkg := range pkgs {
		var existing []byte
		err := tx.QueryRow(`SELECT bytes FROM mls_keypackages WHERE room = ? AND device = ? AND ref = ?`,
			room, device, pkg.Ref).Scan(&existing)
		switch {
		case err == nil:
			if string(existing) != string(pkg.Bytes) {
				return keyPackagesResult{}, keyPackageRefConflict{Ref: pkg.Ref}
			}
			res.Duplicates++
		case errors.Is(err, sql.ErrNoRows):
			fresh = append(fresh, pkg)
		default:
			return keyPackagesResult{}, err
		}
	}
	var live int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM mls_keypackages WHERE room = ? AND device = ? AND consumed_by IS NULL AND expires_at > ?`,
		room, device, now).Scan(&live); err != nil {
		return keyPackagesResult{}, err
	}
	if live+len(fresh) > s.policy.KeyPackagesMaxPerDevice {
		return keyPackagesResult{}, keyPackageLimit{live, s.policy.KeyPackagesMaxPerDevice}
	}
	for _, pkg := range fresh {
		if _, err := tx.Exec(`INSERT INTO mls_keypackages (room, device, ref, bytes, expires_at) VALUES (?, ?, ?, ?, ?)`,
			room, device, pkg.Ref, pkg.Bytes, now+s.policy.KeyPackageTTLSeconds); err != nil {
			return keyPackagesResult{}, err
		}
	}
	if err := tx.Commit(); err != nil {
		return keyPackagesResult{}, err
	}
	res.Stored = len(fresh)
	res.Live = live + len(fresh)
	return res, nil
}

// consumeKeyPackage atomically marks one live package as consumed by the
// requesting device; concurrent consumers each get a distinct package.
func (s *relay) consumeKeyPackage(room, device, consumer string) (storedKeyPackage, error) {
	now := time.Now().Unix()
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		return storedKeyPackage{}, err
	}
	defer tx.Rollback()
	row, err := readRoom(tx, room)
	if errors.Is(err, sql.ErrNoRows) {
		return storedKeyPackage{}, errNoRoom
	}
	if err != nil {
		return storedKeyPackage{}, err
	}
	if row.closed {
		return storedKeyPackage{}, errClosed
	}
	// Review 2 G-M3: consuming is a write (the package is spent) and gets the
	// same in-transaction gate as every other write — the consumer must be
	// policy-active and, once the room has a membership, a tracked member.
	// Otherwise any active device could drain every member's packages in
	// every room and block invitations.
	if active, err := s.enforceDevicePolicy(); err != nil {
		return storedKeyPackage{}, err
	} else if active != nil {
		if _, ok := active[consumer]; !ok {
			return storedKeyPackage{}, deviceNotAllowed{Device: consumer}
		}
		tracked, err := readMembers(tx, room)
		if err != nil {
			return storedKeyPackage{}, err
		}
		if len(tracked) > 0 && !memberOf(tracked, consumer) {
			return storedKeyPackage{}, errNotMember
		}
	}
	pkg := storedKeyPackage{}
	err = tx.QueryRow(`SELECT ref, bytes, expires_at FROM mls_keypackages
		WHERE room = ? AND device = ? AND consumed_by IS NULL AND expires_at > ?
		ORDER BY rowid LIMIT 1`, room, device, now).Scan(&pkg.Ref, &pkg.Bytes, &pkg.ExpiresAt)
	if errors.Is(err, sql.ErrNoRows) {
		return storedKeyPackage{}, errNoKeyPackage
	}
	if err != nil {
		return storedKeyPackage{}, err
	}
	if _, err := tx.Exec(`UPDATE mls_keypackages SET consumed_by = ? WHERE room = ? AND device = ? AND ref = ?`,
		consumer, room, device, pkg.Ref); err != nil {
		return storedKeyPackage{}, err
	}
	if err := tx.Commit(); err != nil {
		return storedKeyPackage{}, err
	}
	return pkg, nil
}
