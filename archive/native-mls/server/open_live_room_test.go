// openLiveRoom pins (#1047 B-5): the room check shared by event reads, typing,
// read, mute, key package consume and blobs. The routes' 404 and 410 answers
// are covered by their own tests.
package main

import (
	"errors"
	"testing"
)

func TestOpenLiveRoom(t *testing.T) {
	r, srv, st, _, first := newEnforcedRelay(t, testPolicy())
	seedActors(t, srv, st, first)

	open := func(room string) (roomRow, error) {
		t.Helper()
		tx, err := r.db.Begin()
		if err != nil {
			t.Fatalf("begin: %v", err)
		}
		defer tx.Rollback()
		return openLiveRoom(tx, room)
	}

	if row, err := open("nope"); err != errNoRoom || row != (roomRow{}) {
		t.Errorf("unknown room: %+v, %v", row, err)
	}
	// seedActors: one commit (epoch 1), then one application event.
	want := roomRow{groupID: "r", epoch: 1, revision: 2, lastSeq: 2}
	if row, err := open("r"); err != nil || row != want {
		t.Errorf("open room: %+v, %v, want %+v", row, err, want)
	}
	if _, err := r.db.Exec(`UPDATE mls_rooms SET closed_at = 1 WHERE room = 'r'`); err != nil {
		t.Fatalf("close: %v", err)
	}
	if row, err := open("r"); err != errClosed || row != (roomRow{}) {
		t.Errorf("closed room: %+v, %v", row, err)
	}
	// A store failure is neither: the caller answers 500, not 404 or 410.
	if _, err := r.db.Exec(`ALTER TABLE mls_rooms RENAME TO mls_rooms_gone`); err != nil {
		t.Fatalf("break the store: %v", err)
	}
	if row, err := open("r"); err == nil || errors.Is(err, errNoRoom) || errors.Is(err, errClosed) || row != (roomRow{}) {
		t.Errorf("store failure: %+v, %v", row, err)
	}
}
