// native-mls v2 relay (#177 §3.4). Four routes, three tables plus room
// closure, one SQLite file owned by the native track. The operational
// server/ schema 12 is untouched: this module never imports it and uses its
// own database file. CAS reads, count checks and inserts share one
// transaction that starts as BEGIN IMMEDIATE (the DSN carries
// _txlock=immediate, so db.Begin() takes the write lock up front — B2/B3).
package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"

	"github.com/jinwon-int/family-messenger/archive/native-mls/server/internal/devicepolicy"

	_ "github.com/mattn/go-sqlite3"
)

const (
	storeFile = "native-mls-v2.db"
	// storeLockFile is a zero-size flock anchor next to the database. The
	// relay holds it exclusively for its whole lifetime; the offline
	// -reset-room path takes the same lock, so it cannot run under a live
	// relay and a second relay cannot open the same data dir (H3 recovery).
	storeLockFile = "native-mls-v2.lock"
)

// errStoreLocked: another process (normally the running relay) holds the
// data-dir lock.
var errStoreLocked = errors.New("data dir is locked by another process (is the relay running?)")

// store is the relay's SQLite handle plus the data-dir lock; Close releases
// both so a restart (or the offline reset tool) can take over the file.
type store struct {
	*sql.DB
	lock *os.File
	// dir is the -data-dir; the blob store (#499, blobs.go) lives under it.
	dir string
}

func (s *store) Close() error {
	err := s.DB.Close()
	if s.lock != nil {
		_ = syscall.Flock(int(s.lock.Fd()), syscall.LOCK_UN)
		s.lock.Close()
		s.lock = nil
	}
	return err
}

// lockDataDir takes the exclusive, non-blocking data-dir lock.
func lockDataDir(dataDir string) (*os.File, error) {
	f, err := os.OpenFile(filepath.Join(dataDir, storeLockFile), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, errStoreLocked
		}
		return nil, fmt.Errorf("lock %s: %w", storeLockFile, err)
	}
	return f, nil
}

// sqliteURI mirrors server/internal/chat/sqlite.go sqliteURI() for the
// durability posture (DELETE journal, synchronous FULL, foreign keys,
// secure_delete, 5 s busy_timeout) and adds _txlock=immediate so every
// transaction is BEGIN IMMEDIATE: the write lock is taken at Begin, not at
// the first write, which is what the CAS-read-then-insert discipline needs
// (M6). The native track never imports the live module.
func sqliteURI(path string) string {
	return "file:" + filepath.ToSlash(path) +
		"?_journal_mode=DELETE&_synchronous=FULL&_foreign_keys=on&_busy_timeout=5000&_secure_delete=on&_txlock=immediate"
}

const schema = `
CREATE TABLE IF NOT EXISTS mls_rooms (
	room       TEXT PRIMARY KEY,
	group_id   TEXT NOT NULL,
	epoch      INTEGER NOT NULL DEFAULT 0,
	revision   INTEGER NOT NULL DEFAULT 0,
	last_seq   INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	closed_at  INTEGER,
	creator    TEXT,
	founding_actors TEXT
);
CREATE TABLE IF NOT EXISTS mls_events (
	room       TEXT NOT NULL REFERENCES mls_rooms(room),
	seq        INTEGER NOT NULL,
	device     TEXT NOT NULL,
	client_id  TEXT NOT NULL,
	kind       TEXT NOT NULL CHECK (kind IN ('commit','welcome','application')),
	epoch      INTEGER NOT NULL,
	targets    TEXT,
	bytes      BLOB NOT NULL,
	sha256     TEXT NOT NULL,
	created_at INTEGER NOT NULL,
	UNIQUE (room, device, client_id),
	PRIMARY KEY (room, seq)
);
CREATE TABLE IF NOT EXISTS mls_keypackages (
	room        TEXT NOT NULL REFERENCES mls_rooms(room),
	device      TEXT NOT NULL,
	ref         TEXT NOT NULL,
	bytes       BLOB NOT NULL,
	consumed_by TEXT,
	expires_at  INTEGER NOT NULL,
	PRIMARY KEY (room, device, ref)
);
CREATE TABLE IF NOT EXISTS mls_cursors (
	room        TEXT NOT NULL REFERENCES mls_rooms(room),
	device      TEXT NOT NULL,
	seq         INTEGER NOT NULL,
	removed_at  INTEGER,
	removed_seq INTEGER,
	PRIMARY KEY (room, device)
);
CREATE TABLE IF NOT EXISTS mls_members (
	room      TEXT NOT NULL REFERENCES mls_rooms(room),
	device    TEXT NOT NULL,
	actor     TEXT NOT NULL,
	added_seq INTEGER NOT NULL,
	PRIMARY KEY (room, device)
);
CREATE TABLE IF NOT EXISTS mls_room_exclusions (
	room        TEXT NOT NULL REFERENCES mls_rooms(room),
	device      TEXT NOT NULL,
	removed_seq INTEGER NOT NULL,
	removed_at  INTEGER NOT NULL,
	by_device   TEXT NOT NULL,
	PRIMARY KEY (room, device)
);
CREATE INDEX IF NOT EXISTS mls_room_exclusions_device ON mls_room_exclusions(device);
CREATE INDEX IF NOT EXISTS mls_events_device ON mls_events(device);
-- #1130: prune() runs on every post and every advancing ack under the relay
-- mutex; without these it read the whole room (ciphertext included) each time,
-- and GET /v2/lobby/welcomes read the whole table. Built once on first open.
CREATE INDEX IF NOT EXISTS mls_events_room_kind_created ON mls_events(room, kind, created_at);
CREATE INDEX IF NOT EXISTS mls_events_welcome ON mls_events(created_at, room, seq) WHERE kind = 'welcome';
CREATE TABLE IF NOT EXISTS mls_read (
	room       TEXT NOT NULL REFERENCES mls_rooms(room),
	actor      TEXT NOT NULL,
	seq        INTEGER NOT NULL,
	updated_at INTEGER NOT NULL,
	PRIMARY KEY (room, actor)
);
CREATE TABLE IF NOT EXISTS mls_mute (
	room       TEXT NOT NULL REFERENCES mls_rooms(room),
	actor      TEXT NOT NULL,
	updated_at INTEGER NOT NULL,
	PRIMARY KEY (room, actor)
);
CREATE TABLE IF NOT EXISTS mls_lobby_keypackages (
	device        TEXT NOT NULL,
	ref           TEXT NOT NULL,
	bytes         BLOB NOT NULL,
	consumed_by   TEXT,
	consumed_room TEXT,
	created_at    INTEGER NOT NULL,
	expires_at    INTEGER NOT NULL,
	PRIMARY KEY (device, ref)
);
CREATE TABLE IF NOT EXISTS push_devices (
	device     TEXT PRIMARY KEY,
	token      BLOB NOT NULL,
	topic      TEXT NOT NULL,
	updated_at INTEGER NOT NULL,
	platform   TEXT NOT NULL DEFAULT 'apns'
);
CREATE TABLE IF NOT EXISTS device_candidates (
	device      TEXT PRIMARY KEY,
	subject     TEXT NOT NULL,
	actor       TEXT NOT NULL,
	signing_key TEXT NOT NULL,
	fingerprint TEXT NOT NULL,
	created_at  INTEGER NOT NULL,
	expires_at  INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS device_candidates_subject ON device_candidates(subject, expires_at);
CREATE TABLE IF NOT EXISTS mls_blobs (
	room       TEXT NOT NULL REFERENCES mls_rooms(room),
	id         TEXT NOT NULL,
	device     TEXT NOT NULL,
	size       INTEGER NOT NULL,
	after_seq  INTEGER NOT NULL,
	created_at INTEGER NOT NULL,
	PRIMARY KEY (room, id)
);
CREATE INDEX IF NOT EXISTS mls_blobs_device ON mls_blobs(device);
CREATE TABLE IF NOT EXISTS actor_room_order (
	actor      TEXT PRIMARY KEY,
	rooms      TEXT NOT NULL,
	revision   INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS actor_nickname (
	actor      TEXT PRIMARY KEY,
	nickname   TEXT NOT NULL,
	updated_at INTEGER NOT NULL
);
`

func openStore(dataDir string) (*store, error) {
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, err
	}
	st, err := openStoreRaw(dataDir, false)
	if err != nil {
		return nil, err
	}
	if _, err := st.Exec(schema); err != nil {
		st.Close()
		return nil, err
	}
	if err := migrate(st.DB); err != nil {
		st.Close()
		return nil, err
	}
	if err := prepareBlobDir(dataDir); err != nil {
		st.Close()
		return nil, err
	}
	return st, nil
}

// openStoreRaw takes the data-dir lock and opens the database exactly as it
// is on disk: no schema creation, no migration. readOnly opens with
// mode=ro so even a bug cannot write (review 2 L: the -reset-room dry run
// used to run CREATE TABLE/ALTER TABLE through openStore). The directory
// must already exist.
func openStoreRaw(dataDir string, readOnly bool) (*store, error) {
	lock, err := lockDataDir(dataDir)
	if err != nil {
		return nil, err
	}
	uri := sqliteURI(filepath.Join(dataDir, storeFile))
	if readOnly {
		uri += "&mode=ro"
	}
	db, err := sql.Open("sqlite3", uri)
	if err != nil {
		lock.Close()
		return nil, err
	}
	st := &store{DB: db, lock: lock, dir: dataDir}
	// One connection: with _txlock=immediate every Begin takes the write
	// lock, and busy_timeout covers an external reader; the relay mutex on
	// top means the process never races itself.
	db.SetMaxOpenConns(1)
	return st, nil
}

// migrate adds columns to tables created before they existed (CREATE TABLE
// IF NOT EXISTS leaves an old table untouched): the H3a removal-grace
// columns on mls_cursors and the durable per-room seq counter on mls_rooms.
// last_seq is backfilled from the surviving events; it must never go
// backwards, which MAX(seq) over a pruned table cannot promise.
func migrate(db *sql.DB) error {
	for _, c := range []struct{ table, column, decl string }{
		{"mls_cursors", "removed_at", "INTEGER"},
		{"mls_cursors", "removed_seq", "INTEGER"},
		{"mls_rooms", "last_seq", "INTEGER NOT NULL DEFAULT 0"},
		// G-M4: rooms founded before the column existed keep creator NULL —
		// they count for nobody, which only ever lets an old device exceed
		// the new cap, never blocks a new room.
		{"mls_rooms", "creator", "TEXT"},
		// #372: JSON array of the founding commit's actors, written in the
		// founding transaction. Rooms founded before the column existed keep
		// NULL and derive the set from the earliest mls_members rows on first
		// use (foundingActors) — the founding commit event itself is pruned.
		{"mls_rooms", "founding_actors", "TEXT"},
		// #904 G3: registrations made before FCM existed are all APNs.
		{"push_devices", "platform", "TEXT NOT NULL DEFAULT 'apns'"},
		// #1077 v1.1: who wrote the nickname (the actor itself, or its owner
		// for an owned bot, actor_owners.go). Rows from before the column
		// keep '' — a person's own value still lists, an owned actor's does
		// not (its owner never wrote it).
		{"actor_nickname", "set_by", "TEXT NOT NULL DEFAULT ''"},
	} {
		added, err := ensureColumn(db, c.table, c.column, c.decl)
		if err != nil {
			return err
		}
		if added && c.column == "last_seq" {
			if _, err := db.Exec(`UPDATE mls_rooms SET last_seq =
				(SELECT COALESCE(MAX(seq), 0) FROM mls_events e WHERE e.room = mls_rooms.room)`); err != nil {
				return fmt.Errorf("backfill mls_rooms.last_seq: %w", err)
			}
		}
	}
	return nil
}

// ensureColumn adds column to table unless PRAGMA table_info already lists
// it; reports whether it was added.
func ensureColumn(db *sql.DB, table, column, decl string) (bool, error) {
	rows, err := db.Query(`PRAGMA table_info(` + table + `)`)
	if err != nil {
		return false, err
	}
	have := false
	for rows.Next() {
		var cid int
		var name, typ string
		var notNull int
		var dflt sql.NullString
		var pk int
		if err := rows.Scan(&cid, &name, &typ, &notNull, &dflt, &pk); err != nil {
			rows.Close()
			return false, err
		}
		if name == column {
			have = true
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return false, err
	}
	if have {
		return false, nil
	}
	if _, err := db.Exec(`ALTER TABLE ` + table + ` ADD COLUMN ` + column + ` ` + decl); err != nil {
		return false, fmt.Errorf("migrate %s.%s: %w", table, column, err)
	}
	return true, nil
}

var errClosed = errors.New("room closed")

// eventInput is the validated store-side form of one POST /events body.
// revision is a pointer so an absent CAS field and epoch=0 stay distinct.
// members is the client-replicated post-commit leaf list (§3.3); the relay
// enforces its membership policy against it because it cannot parse MLS
// commit payloads.
type eventInput struct {
	groupID  string
	device   string
	clientID string
	kind     string
	epoch    int64
	revision *int64
	targets  []string
	members  []memberWire
	bytes    []byte
}

// storedEvent is storeEvent's result; duplicate marks a byte-equal replay of
// an existing (room, device, client_id) row (K4 -> HTTP 200 instead of 201).
type storedEvent struct {
	seq       int64
	epoch     int64
	revision  int64
	duplicate bool
}

type roomRow struct {
	groupID  string
	epoch    int64
	revision int64
	lastSeq  int64
	closed   bool
}

// ensureRoom lazily creates the room row inside the caller's transaction,
// recording the founding device (G-M4: the room-creation cap is counted per
// creator). created reports whether THIS call founded the room; the cap is
// checked immediately after the insert so the over-cap row only ever lives
// inside the caller's transaction — the error rolls it back.
func (s *relay) ensureRoom(tx *sql.Tx, room, groupID, device string, now int64) (roomRow, bool, error) {
	if groupID == "" {
		groupID = room
	}
	res, err := tx.Exec(`INSERT INTO mls_rooms (room, group_id, epoch, revision, created_at, creator)
		VALUES (?, ?, 0, 0, ?, ?) ON CONFLICT (room) DO NOTHING`, room, groupID, now, device)
	if err != nil {
		return roomRow{}, false, err
	}
	created, err := res.RowsAffected()
	if err != nil {
		return roomRow{}, false, err
	}
	if created > 0 && s.policy.RoomsMaxPerDevice > 0 {
		var founded int
		if err := tx.QueryRow(`SELECT COUNT(*) FROM mls_rooms WHERE creator = ?`, device).Scan(&founded); err != nil {
			return roomRow{}, false, err
		}
		if founded > s.policy.RoomsMaxPerDevice {
			return roomRow{}, false, roomCreationCap{Used: int64(founded), Cap: int64(s.policy.RoomsMaxPerDevice)}
		}
	}
	row, err := readRoom(tx, room)
	if err != nil {
		return roomRow{}, false, err
	}
	return row, created > 0, nil
}

func readRoom(q interface{ QueryRow(string, ...any) *sql.Row }, room string) (roomRow, error) {
	row := roomRow{}
	var closed sql.NullInt64
	err := q.QueryRow(`SELECT group_id, epoch, revision, last_seq, closed_at FROM mls_rooms WHERE room = ?`, room).
		Scan(&row.groupID, &row.epoch, &row.revision, &row.lastSeq, &closed)
	if errors.Is(err, sql.ErrNoRows) {
		return roomRow{}, err
	}
	if err != nil {
		return roomRow{}, err
	}
	row.closed = closed.Valid
	return row, nil
}

// closeRoom tombstones a room (B1): all four routes then answer 410 until an
// operator deletes the file. Expired key packages are swept in the same
// write. With membership enforcement on, only a tracked member may close
// (errNotMember); an unknown room is errNoRoom.
func closeRoom(db *sql.DB, room, device string, active map[string]devicepolicy.DeviceV4, enforce bool, now int64) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := readRoom(tx, room); errors.Is(err, sql.ErrNoRows) {
		return errNoRoom
	} else if err != nil {
		return err
	}
	if enforce {
		// G-M3: the closer must still be policy-active at write time (the
		// handler's bind ran before the transaction) and a tracked member.
		if _, ok := active[device]; !ok {
			return deviceNotAllowed{Device: device}
		}
		tracked, err := readMembers(tx, room)
		if err != nil {
			return err
		}
		if !memberOf(tracked, device) {
			return errNotMember
		}
	}
	if _, err := tx.Exec(`UPDATE mls_rooms SET closed_at = ? WHERE room = ? AND closed_at IS NULL`, now, room); err != nil {
		return err
	}
	// #499: a closed room's blobs are unreachable (410) — drop the rows now;
	// closeRoomDB's sweep removes the files.
	if _, err := tx.Exec(`DELETE FROM mls_blobs WHERE room = ?`, room); err != nil {
		return err
	}
	if _, err := tx.Exec(`DELETE FROM mls_keypackages WHERE expires_at <= ?`, now); err != nil {
		return err
	}
	return tx.Commit()
}

// closeRoomDB serializes the §3.4 deletion path (B1) with every other
// writer: the relay mutex is held so a closure cannot interleave with a
// CAS/count+insert transaction, then closeRoom does the SQLite work. The
// membership gate is on exactly when the device-policy store is wired.
func (s *relay) closeRoomDB(room, device string, now int64) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	active, err := s.enforceDevicePolicy()
	if err != nil {
		return err
	}
	if err := closeRoom(s.db.DB, room, device, active, active != nil, now); err != nil {
		return err
	}
	if _, err := s.sweepBlobsLocked(time.Unix(now, 0)); err != nil {
		log.Printf("close room=%s: blob sweep: %v", room, err)
	}
	return nil
}

// storeEvent appends one event under CAS discipline. Body validation happened
// in the handler; everything below (room read, CAS, idempotency, seq
// allocation, pruning, byte cap, insert) is one BEGIN IMMEDIATE transaction.
func (s *relay) storeEvent(room string, ev eventInput) (storedEvent, error) {
	now := time.Now().Unix()
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		return storedEvent{}, err
	}
	defer tx.Rollback()

	// M3b: authorization runs before the K4 replay and the CAS reads on
	// purpose — a revoked or non-member sender gets 403 without learning the
	// current epoch/revision from a 409, while an allowed sender's byte-equal
	// retry below still replays as the 200 duplicate. G-M4 moves it ahead of
	// the lazy room creation too: a denied device must not even materialize
	// a room row (the keypackage path's gate already worked this way), and
	// under enforcement a non-member's 403 no longer reveals whether the
	// room exists. With enforcement off the order is unobservable.
	active, tracked, err := s.authorizeEvent(tx, room, ev)
	if err != nil {
		return storedEvent{}, err
	}
	row, _, err := s.ensureRoom(tx, room, ev.groupID, ev.device, now)
	if err != nil {
		return storedEvent{}, err
	}
	if row.closed {
		return storedEvent{}, errClosed
	}
	// K4 before CAS: a byte-equal replay of a stored event is the 200 duplicate
	// even if a commit has since moved the epoch (lost response + concurrent
	// commit); different bytes under a taken client_id are reuse regardless.
	// A replayed commit answers the epoch it produced, as the 201 did (L1).
	var prevSeq int64
	var prevEpoch int64
	var prevKind string
	var prevBytes []byte
	err = tx.QueryRow(`SELECT seq, epoch, kind, bytes FROM mls_events WHERE room = ? AND device = ? AND client_id = ?`,
		room, ev.device, ev.clientID).Scan(&prevSeq, &prevEpoch, &prevKind, &prevBytes)
	if err == nil {
		if string(prevBytes) == string(ev.bytes) {
			if prevKind == "commit" {
				prevEpoch++
			}
			return storedEvent{seq: prevSeq, epoch: prevEpoch, revision: row.revision, duplicate: true}, nil
		}
		return storedEvent{}, clientIDReuse{Device: ev.device, ClientID: ev.clientID}
	} else if !errors.Is(err, sql.ErrNoRows) {
		return storedEvent{}, err
	}
	if ev.revision != nil && *ev.revision != row.revision {
		return storedEvent{}, casMismatch{row.epoch, row.revision}
	}
	if ev.epoch != row.epoch {
		return storedEvent{}, casMismatch{row.epoch, row.revision}
	}
	if ev.kind == "welcome" && len(ev.targets) == 0 {
		return storedEvent{}, errWelcomeTargets
	}
	// seq comes from the room's durable counter, not MAX(seq) over the
	// events: pruning (also on GET now) may empty the table and the order
	// must never restart.
	seq := row.lastSeq + 1
	newEpoch, newRevision := row.epoch, row.revision+1
	if ev.kind == "commit" {
		newEpoch = row.epoch + 1
	}
	// Every device that posts, and every Welcome target, becomes a known
	// reader of the room: its durable cursor gates application-event pruning
	// until it reads (poster from 0, a Welcome target from just before its
	// Welcome — it cannot decrypt anything earlier). Registered before the
	// prune below so a first-time poster is already a gate.
	if err := registerCursor(tx, room, ev.device, 0); err != nil {
		return storedEvent{}, err
	}
	if ev.kind == "welcome" {
		for _, target := range ev.targets {
			if err := registerCursor(tx, room, target, seq-1); err != nil {
				return storedEvent{}, err
			}
		}
	}
	// H2: reclaim retention-expired bytes BEFORE measuring the room against
	// its cap, so a room full of stale application events does not refuse
	// the commit that would let it move on. The new row's epoch is strictly
	// above the commit/welcome retention window, so pruning at newEpoch
	// before the insert is equivalent to pruning after it.
	if err := s.prune(tx, room, newEpoch, now, active); err != nil {
		return storedEvent{}, err
	}
	// B5: cap the room by event bytes, not by count. Commits are exempt
	// (review 2 G-H2): a room pinned at the cap by readers that never ack
	// could otherwise not even accept the commit that removes them, leaving
	// -reset-room as the only way out. Commits stay bounded without the cap —
	// each one advances the epoch and the epoch retention window prunes them.
	if ev.kind != "commit" {
		// #499: blob bytes count toward the same caps (blobs.go).
		used, err := roomStoredBytes(tx, room)
		if err != nil {
			return storedEvent{}, err
		}
		if s.policy.RoomBytesCap > 0 && used+int64(len(ev.bytes)) > s.policy.RoomBytesCap {
			return storedEvent{}, roomBytesCap{used, s.policy.RoomBytesCap}
		}
		// G-M4: the fleet bound for the sender — its stored event bytes
		// across every room (closed rooms included: the bytes are still on
		// disk), so spreading many small rooms cannot outrun the per-room
		// cap. The mls_events(device) index keeps this off the full table.
		usedDevice, err := deviceStoredBytes(tx, ev.device)
		if err != nil {
			return storedEvent{}, err
		}
		if s.policy.DeviceBytesCap > 0 && usedDevice+int64(len(ev.bytes)) > s.policy.DeviceBytesCap {
			return storedEvent{}, deviceBytesCap{usedDevice, s.policy.DeviceBytesCap}
		}
	}
	var targets sql.NullString
	if len(ev.targets) > 0 {
		targets = sql.NullString{String: encodeTargets(ev.targets), Valid: true}
	}
	if _, err := tx.Exec(`INSERT INTO mls_events (room, seq, device, client_id, kind, epoch, targets, bytes, sha256, created_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		room, seq, ev.device, ev.clientID, ev.kind, ev.epoch, targets, ev.bytes, sha256Hex(ev.bytes), now); err != nil {
		return storedEvent{}, err
	}
	// M3b: apply the membership diff in the same transaction as the commit
	// insert, so a crash cannot leave membership and the log disagree.
	founding := active != nil && ev.kind == "commit" && len(tracked) == 0
	if active != nil && ev.kind == "commit" {
		if err := applyMembership(tx, room, tracked, ev, seq, now); err != nil {
			return storedEvent{}, err
		}
	}
	if _, err := tx.Exec(`UPDATE mls_rooms SET epoch = ?, revision = ?, last_seq = ? WHERE room = ?`, newEpoch, newRevision, seq, room); err != nil {
		return storedEvent{}, err
	}
	if err := tx.Commit(); err != nil {
		return storedEvent{}, err
	}
	if founding {
		// H3: room names are first-come among authenticated devices. The
		// founding commit is the squatting-relevant moment, so it is logged
		// with sender, actor and the seeded roster; -reset-room is the
		// operator's recovery path (DEVICES-V4.md).
		log.Printf("room %s founded: sender=%s actor=%s seq=%d members=%s",
			room, ev.device, active[ev.device].Actor, seq, describeMembers(ev.members))
	}
	return storedEvent{seq: seq, epoch: newEpoch, revision: newRevision}, nil
}

// describeMembers renders a replicated member list as device(actor),... for
// the founding-commit log line.
func describeMembers(members []memberWire) string {
	parts := make([]string, 0, len(members))
	for _, m := range members {
		parts = append(parts, m.Device+"("+m.Actor+")")
	}
	return strings.Join(parts, ",")
}

// enforceDevicePolicy replays the native device-policy chain (M3b) and
// returns the active-device set. A nil set with nil error means the relay
// runs without -device-state: enforcement is off and POSTs behave exactly as
// before. A chain error is fail-closed: no write proceeds.
func (s *relay) enforceDevicePolicy() (map[string]devicepolicy.DeviceV4, error) {
	if s.devices == nil {
		return nil, nil
	}
	_, wire, err := s.devices.Read()
	if err != nil {
		return nil, policyUnavailable{Err: err}
	}
	active := make(map[string]devicepolicy.DeviceV4, len(wire.Devices))
	for _, d := range wire.Devices {
		if d.Status == devicepolicy.StatusActive {
			active[d.ID] = d
		}
	}
	return active, nil
}

// authorizeEvent is the §3.3 membership gate, run inside the store
// transaction. Every poster must be policy-active; a commit's sender must be
// a tracked member, and its replicated member list may only seed the first
// membership (every seeded device active, the sender among them — H3b) or
// add active devices of actors already on the room roster — or, when the
// sender's policy actor is one of the room's founding actors (#372), of an
// actor not yet on the roster — and drop tracked devices. Returns the active
// set and the pre-commit tracked membership (nil tracked = bootstrap commit).
func (s *relay) authorizeEvent(tx *sql.Tx, room string, ev eventInput) (map[string]devicepolicy.DeviceV4, []memberRow, error) {
	active, err := s.enforceDevicePolicy()
	if err != nil {
		return nil, nil, err
	}
	if active == nil {
		return nil, nil, nil
	}
	if _, ok := active[ev.device]; !ok {
		return nil, nil, deviceNotAllowed{Device: ev.device}
	}
	tracked, err := readMembers(tx, room)
	if err != nil {
		return nil, nil, err
	}
	if ev.kind != "commit" {
		// Review 2 G-H1: once a room has a seeded membership, application and
		// welcome events may only come from tracked members. An active
		// outsider (or a member already removed) used to be accepted here and
		// — because every poster becomes a known reader — turned into a
		// permanent pruning gate that never acks (DEVICES-V4.md promises the
		// opposite). Before the founding commit the legacy behaviour stays.
		if len(tracked) > 0 && !memberOf(tracked, ev.device) {
			return nil, nil, errNotMember
		}
		return active, nil, nil
	}
	if len(tracked) == 0 {
		// Bootstrap: the room's first commit carries the founding member
		// list; every founding device must be policy-active, carry its
		// policy actor (G-H3) and the sender must found itself in (the
		// handler already rejects the structural case; this is the
		// store-level line).
		senderListed := false
		for _, m := range ev.members {
			d, ok := active[m.Device]
			if !ok {
				return nil, nil, commitMemberNotActive{Device: m.Device}
			}
			if d.Actor != m.Actor {
				return nil, nil, commitActorMismatch{Device: m.Device, Posted: m.Actor, Policy: d.Actor}
			}
			if m.Device == ev.device {
				senderListed = true
			}
		}
		if !senderListed {
			return nil, nil, commitSenderNotMember{Device: ev.device}
		}
		return active, nil, nil
	}
	senderTracked := false
	roster := map[string]bool{}
	byDevice := map[string]bool{}
	for _, m := range tracked {
		roster[m.Actor] = true
		byDevice[m.Device] = true
		if m.Device == ev.device {
			senderTracked = true
		}
	}
	if !senderTracked {
		return nil, nil, commitSenderNotMember{Device: ev.device}
	}
	// founders is loaded lazily: only a commit that adds an off-roster actor
	// needs it (#372).
	var founders map[string]bool
	for _, m := range ev.members {
		if byDevice[m.Device] {
			continue
		}
		d, ok := active[m.Device]
		if !ok {
			return nil, nil, commitMemberNotActive{Device: m.Device}
		}
		// G-H3: the replicated actor must be the device's policy actor —
		// otherwise a member could smuggle another actor's device onto the
		// roster under a roster actor's name and the founding log would lie.
		if d.Actor != m.Actor {
			return nil, nil, commitActorMismatch{Device: m.Device, Posted: m.Actor, Policy: d.Actor}
		}
		if roster[m.Actor] {
			continue
		}
		// #372 founding-actor admission: a device of an actor not yet on the
		// roster may be added only by a sender whose policy actor was in the
		// founding commit's member list. Actors admitted later are roster
		// actors, not founding actors — they gain no admission privilege.
		if founders == nil {
			founders, err = foundingActors(tx, room)
			if err != nil {
				return nil, nil, err
			}
		}
		if !founders[active[ev.device].Actor] {
			return nil, nil, commitActorNotInRoster{Actor: m.Actor}
		}
	}
	return active, tracked, nil
}

// encodeFoundingActors renders the founding commit's member list as the
// mls_rooms.founding_actors value: a JSON array of unique, sorted actors.
func encodeFoundingActors(members []memberWire) (string, error) {
	seen := map[string]bool{}
	actors := make([]string, 0, len(members))
	for _, m := range members {
		if seen[m.Actor] {
			continue
		}
		seen[m.Actor] = true
		actors = append(actors, m.Actor)
	}
	sort.Strings(actors)
	raw, err := json.Marshal(actors)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}

// foundingActors returns the room's founding-actor set (#372), inside the
// caller's transaction. Normally it is the founding_actors column written by
// the founding commit. A room founded before the column existed has NULL: the
// set is then derived from mls_members — the distinct actors of the rows
// sharing the lowest added_seq, i.e. the seats the founding commit created
// (mls_events cannot serve here: commits are pruned by epoch retention; the
// member rows survive until a removal commit) — and backfilled into the
// column so the derivation runs once. Only called for a room with a seeded
// membership, so the row exists.
func foundingActors(tx *sql.Tx, room string) (map[string]bool, error) {
	var stored sql.NullString
	if err := tx.QueryRow(`SELECT founding_actors FROM mls_rooms WHERE room = ?`, room).Scan(&stored); err != nil {
		return nil, err
	}
	out := map[string]bool{}
	if stored.Valid {
		var actors []string
		if err := json.Unmarshal([]byte(stored.String), &actors); err != nil {
			return nil, fmt.Errorf("room %s founding_actors: %w", room, err)
		}
		for _, a := range actors {
			out[a] = true
		}
		return out, nil
	}
	rows, err := tx.Query(`SELECT DISTINCT actor FROM mls_members WHERE room = ?
		AND added_seq = (SELECT MIN(added_seq) FROM mls_members WHERE room = ?) ORDER BY actor`, room, room)
	if err != nil {
		return nil, err
	}
	derived := []memberWire{}
	for rows.Next() {
		var actor string
		if err := rows.Scan(&actor); err != nil {
			rows.Close()
			return nil, err
		}
		out[actor] = true
		derived = append(derived, memberWire{Actor: actor})
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(derived) == 0 {
		return out, nil
	}
	encoded, err := encodeFoundingActors(derived)
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(`UPDATE mls_rooms SET founding_actors = ? WHERE room = ? AND founding_actors IS NULL`, encoded, room); err != nil {
		return nil, err
	}
	return out, nil
}

// memberOf reports whether device is in the tracked membership.
func memberOf(tracked []memberRow, device string) bool {
	for _, m := range tracked {
		if m.Device == device {
			return true
		}
	}
	return false
}

// memberRow is one tracked room membership entry.
type memberRow struct {
	Device string
	Actor  string
}

func readMembers(tx *sql.Tx, room string) ([]memberRow, error) {
	rows, err := tx.Query(`SELECT device, actor FROM mls_members WHERE room = ? ORDER BY rowid`, room)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []memberRow{}
	for rows.Next() {
		var m memberRow
		if err := rows.Scan(&m.Device, &m.Actor); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// applyMembership applies the commit's replicated member list on top of the
// tracked membership, inside the caller's transaction. An empty tracked set
// is the bootstrap seed; afterwards the diff adds new devices (reviving a
// previously removed cursor as a plain reader) and removes tracked devices
// the list no longer contains. A removed device's reader cursor is not
// deleted: it is marked removed_at/removed_seq and keeps gating
// application-event pruning until the device reads its own removal or the
// grace elapses (H3a), so a member that is removed while offline can still
// fetch what led up to it.
func applyMembership(tx *sql.Tx, room string, tracked []memberRow, ev eventInput, seq int64, now int64) error {
	if len(tracked) == 0 {
		seated := make([]any, 0, len(ev.members)+1)
		for _, m := range ev.members {
			if _, err := tx.Exec(`INSERT OR IGNORE INTO mls_members (room, device, actor, added_seq) VALUES (?, ?, ?, ?)`,
				room, m.Device, m.Actor, seq); err != nil {
				return err
			}
			seated = append(seated, m.Device)
		}
		// G-H1: before the founding commit any active device could post and
		// so hold a reader cursor; from here on only members read, so the
		// cursors of devices the founding list does not seat are dropped —
		// otherwise an active non-member would gate pruning forever.
		placeholders := strings.TrimSuffix(strings.Repeat("?,", len(seated)), ",")
		args := append([]any{room}, seated...)
		if _, err := tx.Exec(`DELETE FROM mls_cursors WHERE room = ? AND device NOT IN (`+placeholders+`)`, args...); err != nil {
			return err
		}
		// #372: the founding commit fixes the room's founding-actor set in
		// the same transaction as the seats it creates.
		founders, err := encodeFoundingActors(ev.members)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE mls_rooms SET founding_actors = ? WHERE room = ?`, founders, room); err != nil {
			return err
		}
		return nil
	}
	trackedSet := make(map[string]bool, len(tracked))
	for _, m := range tracked {
		trackedSet[m.Device] = true
	}
	for _, m := range ev.members {
		if trackedSet[m.Device] {
			continue
		}
		if _, err := tx.Exec(`INSERT OR IGNORE INTO mls_members (room, device, actor, added_seq) VALUES (?, ?, ?, ?)`,
			room, m.Device, m.Actor, seq); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE mls_cursors SET removed_at = NULL, removed_seq = NULL WHERE room = ? AND device = ?`,
			room, m.Device); err != nil {
			return err
		}
		// #616: adding the device back lifts its exclusion.
		if _, err := tx.Exec(`DELETE FROM mls_room_exclusions WHERE room = ? AND device = ?`, room, m.Device); err != nil {
			return err
		}
	}
	postedList := make(map[string]bool, len(ev.members))
	for _, m := range ev.members {
		postedList[m.Device] = true
	}
	for _, m := range tracked {
		if postedList[m.Device] {
			continue
		}
		if _, err := tx.Exec(`DELETE FROM mls_members WHERE room = ? AND device = ?`, room, m.Device); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE mls_cursors SET removed_at = ?, removed_seq = ? WHERE room = ? AND device = ? AND removed_at IS NULL`,
			now, seq, room, m.Device); err != nil {
			return err
		}
		// #616: unlike the cursor mark above (pruned once the device reads
		// its removal or the grace elapses), the exclusion is durable: a
		// device removed by commit stays out of the sibling-rescan set until
		// a later commit adds it back.
		if _, err := tx.Exec(`INSERT INTO mls_room_exclusions (room, device, removed_seq, removed_at, by_device) VALUES (?, ?, ?, ?, ?)
			ON CONFLICT (room, device) DO UPDATE SET removed_seq = excluded.removed_seq, removed_at = excluded.removed_at, by_device = excluded.by_device`,
			room, m.Device, seq, now, ev.device); err != nil {
			return err
		}
	}
	return nil
}

// excludedRooms lists the open rooms the device was removed from by commit
// and not added back since (#616), for GET /v2/lobby/status.
func (s *relay) excludedRooms(device string) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	rows, err := s.db.Query(`SELECT x.room FROM mls_room_exclusions x JOIN mls_rooms r ON r.room = x.room
		WHERE x.device = ? AND r.closed_at IS NULL ORDER BY x.room LIMIT ?`, device, maxListedRooms)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var room string
		if err := rows.Scan(&room); err != nil {
			return nil, err
		}
		out = append(out, room)
	}
	return out, rows.Err()
}

// eventsPage is readEvents' result: one page of rows, the room's CAS state,
// the highest seq scanned (next_after) and the device's durable cursor after
// the request (the ack'd value, 0 for a device that never acked).
type eventsPage struct {
	rows      []storedRow
	room      roomRow
	nextAfter int64
	cursor    int64
	// firstSeq is the lowest seq the room still holds (0 when empty): a
	// reader whose `after` lies below firstSeq-1 has a pruned gap and must
	// not pretend the page is contiguous history.
	firstSeq int64
	// members is the tracked roster at the end of this page's transaction
	// (#261): the outer membership the relay enforces, read in the same
	// transaction as the rows so a client can check a commit's inner roster
	// delta against it. Empty for a room that has no seeded membership yet.
	members []memberRow
	// readSeq is the reader's actor-wide read position (#571 B, read.go):
	// keyed by the actor of the reader's mls_members row, 0 when the reader
	// is not a tracked member or nobody of that actor has posted a read yet.
	readSeq int64
	// muted is the reader's actor-wide notification setting (mute.go),
	// false when the reader is not a tracked member or never muted the room.
	muted bool
}

// maxPageBytes bounds the event bytes one GET page carries (review 2 L: with
// limit=2000 and a 64 MiB room a page could reach ~86 MiB of base64 inside
// the 60 s write timeout). A page stops before the row that would exceed it;
// the first row is always returned so one oversized event still pages.
const maxPageBytes = 8 << 20

// readEvents returns one page (limit rows scanned in seq order after `after`)
// of the per-room total order, filtering welcome events targeted at other
// devices (B4: filter, never 403). nextAfter is the highest seq scanned.
//
// M2: reading never moves the device's durable cursor — `after` is a pure
// read offset, so a response lost on the wire can be re-read. The cursor
// (mls_cursors, the application-event pruning gate) moves only on an explicit
// acknowledgement (ack != nil): the device asserts it has durably processed
// everything up to ack, the cursor becomes max(current, ack), and when that
// advanced the room is pruned in the same transaction (H2). ack must not
// exceed the room's last_seq (badAck) and is accepted only from a known
// reader: a device with a cursor (poster, Welcome target, removed member
// within its grace) or a tracked member of the room; with membership
// tracking on, any other device of a seeded room is errNotMember — it must
// not become a pruning gate by merely reading.
func (s *relay) readEvents(room, device string, after int64, limit int, ack *int64) (eventsPage, error) {
	now := time.Now().Unix()
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		return eventsPage{}, err
	}
	defer tx.Rollback()
	row, err := readRoom(tx, room)
	if errors.Is(err, sql.ErrNoRows) {
		return eventsPage{}, errNoRoom
	}
	if err != nil {
		return eventsPage{}, err
	}
	if row.closed {
		return eventsPage{}, errClosed
	}
	var firstSeq sql.NullInt64
	if err := tx.QueryRow(`SELECT MIN(seq) FROM mls_events WHERE room = ?`, room).Scan(&firstSeq); err != nil {
		return eventsPage{}, err
	}
	rows, err := tx.Query(`SELECT seq, device, client_id, kind, epoch, targets, bytes, sha256, created_at
		FROM mls_events WHERE room = ? AND seq > ? ORDER BY seq LIMIT ?`, room, after, limit)
	if err != nil {
		return eventsPage{}, err
	}
	page := eventsPage{rows: []storedRow{}, room: row, nextAfter: after, firstSeq: firstSeq.Int64}
	var pageBytes int64
	for rows.Next() {
		var r storedRow
		var targets sql.NullString
		if err := rows.Scan(&r.Seq, &r.Device, &r.ClientID, &r.Kind, &r.Epoch, &targets, &r.Bytes, &r.Sha256, &r.CreatedAt); err != nil {
			rows.Close()
			return eventsPage{}, err
		}
		visible := !(r.Kind == "welcome" && !targetedAt(targets.String, device))
		// Byte budget: a visible row that would push the page over the
		// budget ends the page *before* it — nextAfter stays at the previous
		// row so the next request starts exactly here, no gap, no repeat.
		if visible && len(page.rows) > 0 && pageBytes+int64(len(r.Bytes)) > maxPageBytes {
			break
		}
		if r.Seq > page.nextAfter {
			page.nextAfter = r.Seq
		}
		if !visible {
			continue
		}
		pageBytes += int64(len(r.Bytes))
		page.rows = append(page.rows, r)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return eventsPage{}, err
	}
	if page.members, err = readMembers(tx, room); err != nil {
		return eventsPage{}, err
	}
	if actor := actorOfMember(page.members, device); actor != "" {
		if page.readSeq, err = readActorSeq(tx, room, actor); err != nil {
			return eventsPage{}, err
		}
		if page.muted, err = readActorMuted(tx, room, actor); err != nil {
			return eventsPage{}, err
		}
	}
	if ack == nil {
		cur, err := readCursor(tx, room, device)
		if err != nil {
			return eventsPage{}, err
		}
		page.cursor = cur
		return page, tx.Commit()
	}
	cur, advanced, err := ackCursor(tx, s.devices != nil, room, device, *ack, row.lastSeq)
	if err != nil {
		return eventsPage{}, err
	}
	page.cursor = cur
	if advanced {
		// A chain that cannot be read must not close GET (deny is write-side);
		// the prune simply waits for the next write.
		active, err := s.enforceDevicePolicy()
		if err != nil {
			log.Printf("get events room=%s: prune skipped: %v", room, err)
		} else if err := s.prune(tx, room, row.epoch, now, active); err != nil {
			return eventsPage{}, err
		}
	}
	if err := tx.Commit(); err != nil {
		return eventsPage{}, err
	}
	return page, nil
}

// badAck: ?ack= names a seq the room has not produced yet (400).
type badAck struct{ Ack, LastSeq int64 }

func (e badAck) Error() string {
	return fmt.Sprintf("ack %d exceeds the room's last_seq %d", e.Ack, e.LastSeq)
}

// readCursor returns the device's durable cursor, 0 when it has none.
func readCursor(tx *sql.Tx, room, device string) (int64, error) {
	var cur int64
	err := tx.QueryRow(`SELECT seq FROM mls_cursors WHERE room = ? AND device = ?`, room, device).Scan(&cur)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return cur, err
}

// ackCursor applies an acknowledgement: the reader's durable cursor becomes
// max(current, ack) and the result plus whether it moved are returned. A
// device without a cursor row may only create one when it is a legitimate
// reader: with membership tracking on and a seeded room, a tracked member
// (errNotMember otherwise — a removed member whose grace already dropped its
// row is a non-member too). ack above the room's last_seq is badAck; the
// membership verdict comes first so the 400 does not act as an oracle for
// outsiders.
func ackCursor(tx *sql.Tx, membership bool, room, device string, ack, lastSeq int64) (int64, bool, error) {
	var prev int64
	err := tx.QueryRow(`SELECT seq FROM mls_cursors WHERE room = ? AND device = ?`, room, device).Scan(&prev)
	exists := err == nil
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return 0, false, err
	}
	if !exists {
		// Review 2 L (unseeded-room ack): a device without a cursor row only
		// becomes a reader here when the room's roster seats it. Every
		// legitimate reader of an unseeded room (poster, Welcome target)
		// already holds a row from registerCursor, so an unknown device
		// acking before the founding commit — or against an empty roster —
		// must not create the cursor that would gate pruning forever. With
		// membership tracking on, an outsider of a seeded room is refused
		// (403); otherwise the ack is ignored and the cursor reported as 0.
		tracked, err := readMembers(tx, room)
		if err != nil {
			return 0, false, err
		}
		member := false
		for _, m := range tracked {
			if m.Device == device {
				member = true
			}
		}
		if !member {
			if membership && len(tracked) > 0 {
				return 0, false, errNotMember
			}
			if ack > lastSeq {
				return 0, false, badAck{Ack: ack, LastSeq: lastSeq}
			}
			return 0, false, nil
		}
	}
	if ack > lastSeq {
		return 0, false, badAck{Ack: ack, LastSeq: lastSeq}
	}
	if exists {
		if ack <= prev {
			return prev, false, nil
		}
		_, err := tx.Exec(`UPDATE mls_cursors SET seq = ? WHERE room = ? AND device = ?`, ack, room, device)
		return ack, err == nil, err
	}
	_, err = tx.Exec(`INSERT INTO mls_cursors (room, device, seq) VALUES (?, ?, ?)`, room, device, ack)
	// A fresh row at 0 is a floor, not progress: it must not trigger a prune.
	return ack, err == nil && ack > 0, err
}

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

// typingGate is the write-side membership gate without a write (#562): the
// room must exist and be open, device must be policy-active and, once the
// room has a membership, a tracked member — the consumeKeyPackage gate on a
// read-only transaction. It never creates the room (no ensureRoom): a typing
// signal must not be able to found a room or pin anything on disk.
func (s *relay) typingGate(room, device string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	row, err := readRoom(tx, room)
	if errors.Is(err, sql.ErrNoRows) {
		return errNoRoom
	}
	if err != nil {
		return err
	}
	if row.closed {
		return errClosed
	}
	active, err := s.enforceDevicePolicy()
	if err != nil {
		return err
	}
	if active == nil {
		return nil
	}
	if _, ok := active[device]; !ok {
		return deviceNotAllowed{Device: device}
	}
	tracked, err := readMembers(tx, room)
	if err != nil {
		return err
	}
	if len(tracked) > 0 && !memberOf(tracked, device) {
		return errNotMember
	}
	return nil
}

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

// registerCursor makes device a known reader of room without moving an
// existing cursor (INSERT OR IGNORE): a first post or Welcome sets the floor,
// only an explicit ?ack= advances it (M2).
func registerCursor(tx *sql.Tx, room, device string, seq int64) error {
	_, err := tx.Exec(`INSERT OR IGNORE INTO mls_cursors (room, device, seq) VALUES (?, ?, ?)`, room, device, seq)
	return err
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

func targetedAt(encoded, device string) bool {
	for _, t := range strings.Split(encoded, ",") {
		if t == device {
			return true
		}
	}
	return false
}

func encodeTargets(targets []string) string { return strings.Join(targets, ",") }

var errNoRoom = fmt.Errorf("no such room")
var errNotMember = fmt.Errorf("device is not a tracked member of the room")
var errNoKeyPackage = fmt.Errorf("no live key package")
var errWelcomeTargets = fmt.Errorf("welcome requires targets")
