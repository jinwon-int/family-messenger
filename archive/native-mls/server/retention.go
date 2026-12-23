// Retention: what a write transaction may delete from a room (§3.4), and the
// reader cursors that gate it.
package main

import (
	"database/sql"

	"github.com/jinwon-int/family-messenger/archive/native-mls/server/internal/devicepolicy"
)

// prune enforces the §3.4 retention rules inside the caller's write
// transaction: application events once every recorded cursor passed them and
// the TTL elapsed, commit/welcome events outside the last N epochs, and
// expired key packages. The gate is the minimum durable cursor over every
// known reader (posters and Welcome targets), so a device that has not read
// yet — including one offline across a relay restart — blocks deletion. With
// enforcement on (active != nil), cursors of devices that have left the
// device policy are dropped first: a revoked device never reads again and
// must not hold the room's pruning hostage. Cursors of members removed by
// commit are dropped once the device has read its removal (seq >=
// removed_seq) or the removal grace elapsed (H3a).
// prune's statements run on every post and every advancing ack, under the
// relay mutex. Each must reach only the rows it touches through
// mls_events_room_kind_created (#1130; plans pinned by events_index_plan_test).
// In the keep window `+seq` stops the planner, which has no statistics, from
// preferring the primary-key seq range: that range covers nearly the whole room.
const (
	pruneKeepCommitWelcomeSQL = `DELETE FROM mls_events WHERE room = ? AND kind IN ('commit','welcome') AND epoch <= ? AND +seq <= ?`
	pruneHardCommitWelcomeSQL = `DELETE FROM mls_events WHERE room = ? AND kind IN ('commit','welcome') AND epoch <= ?`
	pruneStaleApplicationSQL  = `SELECT seq FROM mls_events WHERE room = ? AND kind = 'application' AND created_at < ?`
)

func (s *relay) prune(tx *sql.Tx, room string, epoch int64, now int64, active map[string]devicepolicy.DeviceV4) error {
	if _, err := tx.Exec(`DELETE FROM mls_keypackages WHERE room = ? AND expires_at <= ?`, room, now); err != nil {
		return err
	}
	// #380: lobby packages are room-independent; sweeping them here as well
	// keeps the table bounded even for a device that never touches the lobby
	// routes again (consumed rows stay until expiry as an audit trail).
	if err := sweepLobbyKeyPackages(tx, now); err != nil {
		return err
	}
	if active != nil {
		if err := dropStaleCursors(tx, room, active); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(`DELETE FROM mls_cursors WHERE room = ? AND removed_at IS NOT NULL
		AND (seq >= removed_seq OR removed_at <= ?)`, room, now-s.policy.RemovedCursorGraceSeconds); err != nil {
		return err
	}
	// Commit/Welcome retention (review 2 L: an offline member whose last read
	// lies more than CommitWelcomeKeepEpochs behind lost the commits it needs
	// to catch up). Outside the keep window a commit/welcome goes only once
	// every known reader's cursor passed it — the same gate as application
	// events — with CommitWelcomeHardMaxEpochs as the unconditional backstop
	// so a reader that never acks cannot pin commits (exempt from the byte
	// cap, G-H2) forever: such a reader needs a new Welcome anyway.
	var minCursor sql.NullInt64
	if err := tx.QueryRow(`SELECT MIN(seq) FROM mls_cursors WHERE room = ?`, room).Scan(&minCursor); err != nil {
		return err
	}
	// #499: expired blob rows (files go in the next sweep, blobs.go).
	if err := s.pruneBlobs(tx, room, now, minCursor); err != nil {
		return err
	}
	if minCursor.Valid {
		if _, err := tx.Exec(pruneKeepCommitWelcomeSQL,
			room, epoch-s.policy.CommitWelcomeKeepEpochs, minCursor.Int64); err != nil {
			return err
		}
	}
	if s.policy.CommitWelcomeHardMaxEpochs > 0 {
		if _, err := tx.Exec(pruneHardCommitWelcomeSQL,
			room, epoch-s.policy.CommitWelcomeHardMaxEpochs); err != nil {
			return err
		}
	}
	rows, err := tx.Query(pruneStaleApplicationSQL,
		room, now-s.policy.AppEventTTLSeconds)
	if err != nil {
		return err
	}
	var stale []int64
	for rows.Next() {
		var seq int64
		if err := rows.Scan(&seq); err != nil {
			rows.Close()
			return err
		}
		stale = append(stale, seq)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	if len(stale) == 0 {
		return nil
	}
	if !minCursor.Valid {
		return nil // no known reader: keep everything
	}
	for _, seq := range stale {
		if minCursor.Int64 >= seq {
			if _, err := tx.Exec(`DELETE FROM mls_events WHERE room = ? AND seq = ?`, room, seq); err != nil {
				return err
			}
		}
	}
	return nil
}

// dropStaleCursors removes reader cursors of devices no longer active in the
// device policy (revoked or vanished). M1 follow-up: a removed or tombstoned
// device must not pin application events forever.
func dropStaleCursors(tx *sql.Tx, room string, active map[string]devicepolicy.DeviceV4) error {
	rows, err := tx.Query(`SELECT DISTINCT device FROM mls_cursors WHERE room = ?`, room)
	if err != nil {
		return err
	}
	var stale []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			rows.Close()
			return err
		}
		if _, ok := active[d]; !ok {
			stale = append(stale, d)
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, d := range stale {
		if _, err := tx.Exec(`DELETE FROM mls_cursors WHERE room = ? AND device = ?`, room, d); err != nil {
			return err
		}
	}
	return nil
}
