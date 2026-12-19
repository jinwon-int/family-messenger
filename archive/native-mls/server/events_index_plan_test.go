package main

import (
	"strings"
	"testing"
)

// #1130: prune() (every post and every advancing ack) and GET
// /v2/lobby/welcomes (every client sync round) run under the relay mutex. A
// plan that walks mls_events by room or by table reads every ciphertext row,
// which made every request on the relay wait as the table grew. Pin the plans:
// each statement reaches mls_events only through the index meant for it.
func TestHotEventQueriesUseTheirIndexes(t *testing.T) {
	st, err := openStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	for _, c := range []struct {
		name  string
		query string
		args  []any
		index string
	}{
		{"prune keep window", pruneKeepCommitWelcomeSQL, []any{"r", int64(1), int64(1)}, "mls_events_room_kind_created"},
		{"prune hard max", pruneHardCommitWelcomeSQL, []any{"r", int64(1)}, "mls_events_room_kind_created"},
		{"prune stale application", pruneStaleApplicationSQL, []any{"r", int64(1)}, "mls_events_room_kind_created"},
		{"lobby welcomes", pendingWelcomesSQL, []any{"device", maxListedWelcomes}, "mls_events_welcome"},
	} {
		rows, err := st.Query("EXPLAIN QUERY PLAN "+c.query, c.args...)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		var plan []string
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatalf("%s: %v", c.name, err)
			}
			plan = append(plan, detail)
		}
		rows.Close()
		var events []string
		for _, line := range plan {
			// mls_events appears as itself or under the alias e.
			if strings.Contains(line, " mls_events") || strings.HasPrefix(line, "SCAN e") || strings.HasPrefix(line, "SEARCH e ") {
				events = append(events, line)
			}
		}
		if len(events) != 1 || !strings.Contains(events[0], "USING INDEX "+c.index) {
			t.Errorf("%s: mls_events must be reached only through %s, plan: %q", c.name, c.index, plan)
		}
	}
}

// The keep-window `+seq` only steers the planner; it must still delete exactly
// the commits and Welcomes at or below the cursor and epoch, nothing else.
func TestPruneKeepWindowStatementSelectsTheSameRows(t *testing.T) {
	st, err := openStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if _, err := st.Exec(`INSERT INTO mls_rooms(room, group_id, created_at) VALUES ('r', 'g', 1), ('o', 'g2', 1)`); err != nil {
		t.Fatal(err)
	}
	insert := `INSERT INTO mls_events(room, seq, device, client_id, kind, epoch, bytes, sha256, created_at) VALUES (?, ?, 'd', ?, ?, ?, x'00', 'h', 1)`
	for _, e := range []struct {
		room  string
		seq   int64
		kind  string
		epoch int64
	}{
		{"r", 1, "commit", 1}, {"r", 2, "welcome", 1}, {"r", 3, "application", 1},
		{"r", 4, "commit", 2}, {"r", 5, "commit", 5}, {"r", 9, "welcome", 2}, {"o", 1, "commit", 1},
	} {
		if _, err := st.Exec(insert, e.room, e.seq, e.room+e.kind+string(rune('0'+e.seq)), e.kind, e.epoch); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := st.Exec(pruneKeepCommitWelcomeSQL, "r", int64(2), int64(4)); err != nil {
		t.Fatal(err)
	}
	rows, err := st.Query(`SELECT room || ':' || seq FROM mls_events ORDER BY room, seq`)
	if err != nil {
		t.Fatal(err)
	}
	var left []string
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err != nil {
			t.Fatal(err)
		}
		left = append(left, k)
	}
	rows.Close()
	// Removed: r:1, r:2, r:4 (commit/welcome, epoch <= 2, seq <= 4). Kept: the
	// application row, the epoch-5 commit, the Welcome past the cursor, room o.
	if got, want := strings.Join(left, ","), "o:1,r:3,r:5,r:9"; got != want {
		t.Fatalf("rows left %s, want %s", got, want)
	}
}
