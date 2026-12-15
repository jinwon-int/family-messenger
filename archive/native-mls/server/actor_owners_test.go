// Bot-owner nickname tests (#1077 v1.1, actor_owners.go).
// Pinned here: the operator file rules (version 1, actor ids both sides, no
// self-ownership, no owned owner, strict JSON, size bound); with the file the
// GET lists "owners", a bot's own PUT /v2/me/nickname is 403 owned_actor, only
// the owner's device may PUT /v2/actors/{actor}/nickname (everyone else and
// every unlisted actor 403 not_owner), "" clears, the usual 400s apply; an
// owned actor's value lists only when its current owner wrote it (a value the
// bot wrote before it was listed, or a previous owner's, stays hidden); a
// changed file is picked up without a restart; an unreadable or invalid file
// fails the owner route closed (500 actor_owners_unavailable) and drops
// "owners" from the GET while people keep working; without the file the
// route is absent (404) and the GET has no "owners"; a database whose
// actor_nickname predates set_by gains the column and keeps its rows.
package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// ownersRelay: alice a1, bob b1, bots botx x1 and boty y1; ownersJSON (if not
// "") is written to the -actor-owners file before the routes are built.
func ownersRelay(t *testing.T, ownersJSON string) (*relay, *httptest.Server, *testIssuer, string) {
	t.Helper()
	r, srv, st, _, first := newEnforcedRelay(t, testPolicy())
	iss := newTestIssuer(t)
	r.access = iss.verifier()
	enrollDevice(t, st, first, "a1", "alice")
	enrollDevice(t, st, first, "b1", "bob")
	enrollDevice(t, st, first, "x1", "botx")
	enrollDevice(t, st, first, "y1", "boty")
	path := filepath.Join(t.TempDir(), "actor-owners.json")
	if ownersJSON != "" {
		writeOwners(t, path, ownersJSON)
	}
	r.owners = newActorOwners(path)
	srv.Config.Handler = r.routes()
	return r, srv, iss, path
}

var ownersClock = time.Unix(1_800_000_000, 0)

// writeOwners replaces the file by rename (the documented operator path) and
// steps its mtime so the size+mtime cache always sees the change.
func writeOwners(t *testing.T, path, body string) {
	t.Helper()
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(body), 0o640); err != nil {
		t.Fatal(err)
	}
	ownersClock = ownersClock.Add(time.Second)
	if err := os.Chtimes(tmp, ownersClock, ownersClock); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(tmp, path); err != nil {
		t.Fatal(err)
	}
}

func ownedPath(actor string) string { return "/v2/actors/" + actor + "/nickname" }

func putOwned(t *testing.T, srv *httptest.Server, device, token, actor, nickname string) (int, []byte) {
	t.Helper()
	return doAuth(t, srv, "PUT", ownedPath(actor), nicknameBody(t, device, nickname), token)
}

func expectErr(t *testing.T, what string, code int, raw []byte, wantCode int, wantErr string) {
	t.Helper()
	if code != wantCode || !strings.Contains(string(raw), `"error":"`+wantErr+`"`) {
		t.Fatalf("%s: got %d %s, want %d %s", what, code, raw, wantCode, wantErr)
	}
}

func TestActorOwnersParse(t *testing.T) {
	good := map[string]map[string]string{
		`{"version":1,"owners":{}}`:                              {},
		`{"version":1,"owners":{"botx":"alice","boty":"alice"}}`: {"botx": "alice", "boty": "alice"},
		"\n {\"version\":1,\"owners\":{\"botx\":\"bob\"}}\n":     {"botx": "bob"},
	}
	for raw, want := range good {
		got, err := parseActorOwners([]byte(raw))
		if err != nil || !sameNicknames(got, want) || got == nil {
			t.Fatalf("parse %q: %v %v", raw, got, err)
		}
	}
	for _, raw := range []string{
		``,
		`{}`,
		`{"version":2,"owners":{}}`,
		`{"version":1}`,
		`{"version":1,"owners":null}`,
		`{"version":1,"owners":{},"extra":1}`,
		`{"version":1,"owners":{"bot x":"alice"}}`,
		`{"version":1,"owners":{"botx":"al!ce"}}`,
		`{"version":1,"owners":{"botx":""}}`,
		`{"version":1,"owners":{"botx":"botx"}}`,
		`{"version":1,"owners":{"botx":"boty","boty":"alice"}}`,
		`{"version":1,"owners":{"botx":"alice"}} {}`,
		`{"version":1,"owners":{"botx":"` + strings.Repeat("a", maxActorOwnersBytes) + `"}}`,
	} {
		if got, err := parseActorOwners([]byte(raw)); err == nil {
			t.Fatalf("parse %.80q: accepted %v", raw, got)
		}
	}
}

func TestOwnerNicknameFlow(t *testing.T) {
	_, srv, iss, _ := ownersRelay(t, `{"version":1,"owners":{"botx":"alice","boty":"bob"}}`)
	alice, bob, botx := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil), iss.mint("subject-botx", nil)

	l := getNicknames(t, srv, "b1", bob)
	if !sameNicknames(l.Owners, map[string]string{"botx": "alice", "boty": "bob"}) || len(l.Nicknames) != 0 {
		t.Fatalf("initial list: %+v", l)
	}

	// A bot never names itself.
	code, raw := doAuth(t, srv, "PUT", nicknamePath, nicknameBody(t, "x1", "가짜"), botx)
	expectErr(t, "bot self put", code, raw, http.StatusForbidden, "owned_actor")
	// Only the owner's device writes: not another person, not for an unlisted actor.
	code, raw = putOwned(t, srv, "b1", bob, "botx", "엑스")
	expectErr(t, "foreign owner put", code, raw, http.StatusForbidden, "not_owner")
	code, raw = putOwned(t, srv, "a1", alice, "bob", "밥")
	expectErr(t, "unlisted actor put", code, raw, http.StatusForbidden, "not_owner")
	code, raw = putOwned(t, srv, "x1", botx, "botx", "엑스")
	expectErr(t, "bot via owner route", code, raw, http.StatusForbidden, "not_owner")

	// Request errors before the owner check.
	code, raw = putOwned(t, srv, "a1", alice, "bot.x", "엑스")
	expectErr(t, "bad target", code, raw, http.StatusBadRequest, "bad_identifier")
	code, raw = putOwned(t, srv, "a1", alice, "botx", " 엑스")
	expectErr(t, "bad nickname", code, raw, http.StatusBadRequest, "bad_nickname")
	code, raw = doAuth(t, srv, "PUT", ownedPath("botx"), mustJSON(t, map[string]any{"device": "a1"}), alice)
	expectErr(t, "nickname missing", code, raw, http.StatusBadRequest, "nickname_required")
	code, raw = putOwned(t, srv, "b1", alice, "botx", "엑스")
	expectErr(t, "foreign device", code, raw, http.StatusForbidden, "device_subject_mismatch")
	if code, _ := doAuth(t, srv, "PUT", ownedPath("botx"), nicknameBody(t, "a1", "엑스"), ""); code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated owner put: %d", code)
	}

	// The owner writes; the answer names the bot actor; every device sees it.
	code, raw = putOwned(t, srv, "a1", alice, "botx", "엑스🎭")
	if code != http.StatusOK {
		t.Fatalf("owner put: %d %s", code, raw)
	}
	var e nicknameEntry
	decodeInto(t, raw, &e)
	if e.Actor != "botx" || e.Nickname != "엑스🎭" || e.UpdatedAt == 0 {
		t.Fatalf("owner put answer: %+v", e)
	}
	putNickname(t, srv, "b1", bob, "밥") // people are unchanged
	if l := getNicknames(t, srv, "x1", botx); !sameNicknames(l.Nicknames, map[string]string{"botx": "엑스🎭", "bob": "밥"}) {
		t.Fatalf("after owner put: %+v", l)
	}
	if code, raw := putOwned(t, srv, "b1", bob, "boty", "와이"); code != http.StatusOK {
		t.Fatalf("second owner put: %d %s", code, raw)
	}

	// "" clears back to the client's fixed name.
	if code, raw := putOwned(t, srv, "a1", alice, "botx", ""); code != http.StatusOK {
		t.Fatalf("owner clear: %d %s", code, raw)
	}
	if l := getNicknames(t, srv, "a1", alice); !sameNicknames(l.Nicknames, map[string]string{"bob": "밥", "boty": "와이"}) {
		t.Fatalf("after owner clear: %+v", l)
	}
}

func TestOwnerNicknameListsOnlyCurrentOwnersValue(t *testing.T) {
	_, srv, iss, path := ownersRelay(t, `{"version":1,"owners":{"boty":"bob"}}`)
	alice, bob, botx := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil), iss.mint("subject-botx", nil)

	// botx is not listed yet: its own value is an ordinary self nickname.
	putNickname(t, srv, "x1", botx, "가짜")
	if l := getNicknames(t, srv, "a1", alice); l.Nicknames["botx"] != "가짜" {
		t.Fatalf("unlisted bot self value: %+v", l)
	}

	// Listed now (no restart): the bot's own value is hidden, not deleted.
	writeOwners(t, path, `{"version":1,"owners":{"botx":"alice","boty":"bob"}}`)
	l := getNicknames(t, srv, "a1", alice)
	if _, shown := l.Nicknames["botx"]; shown || l.Owners["botx"] != "alice" {
		t.Fatalf("after listing botx: %+v", l)
	}
	if code, raw := putOwned(t, srv, "a1", alice, "botx", "엑스"); code != http.StatusOK {
		t.Fatalf("owner put: %d %s", code, raw)
	}
	if l := getNicknames(t, srv, "a1", alice); l.Nicknames["botx"] != "엑스" {
		t.Fatalf("owner value: %+v", l)
	}

	// Ownership moves: the previous owner's value hides until the new one writes.
	writeOwners(t, path, `{"version":1,"owners":{"botx":"bob","boty":"bob"}}`)
	if l := getNicknames(t, srv, "b1", bob); l.Nicknames["botx"] != "" || l.Owners["botx"] != "bob" {
		t.Fatalf("after transfer: %+v", l)
	}
	code, raw := putOwned(t, srv, "a1", alice, "botx", "엑스2")
	expectErr(t, "previous owner", code, raw, http.StatusForbidden, "not_owner")
	if code, raw := putOwned(t, srv, "b1", bob, "botx", "밥의 봇"); code != http.StatusOK {
		t.Fatalf("new owner put: %d %s", code, raw)
	}
	if l := getNicknames(t, srv, "a1", alice); l.Nicknames["botx"] != "밥의 봇" {
		t.Fatalf("new owner value: %+v", l)
	}
}

func TestOwnerFileUnavailableFailsClosed(t *testing.T) {
	_, srv, iss, path := ownersRelay(t, `{"version":1,"owners":{"botx":"alice"}}`)
	alice, bob, botx := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil), iss.mint("subject-botx", nil)
	if code, raw := putOwned(t, srv, "a1", alice, "botx", "엑스"); code != http.StatusOK {
		t.Fatalf("owner put: %d %s", code, raw)
	}

	for _, broken := range []string{`{"version":1,"owners":{"botx":"botx"}}`, `not json`, ""} {
		if broken == "" {
			if err := os.Remove(path); err != nil {
				t.Fatal(err)
			}
		} else {
			writeOwners(t, path, broken)
		}
		code, raw := putOwned(t, srv, "a1", alice, "botx", "엑스2")
		expectErr(t, "owner put on "+broken, code, raw, http.StatusInternalServerError, "actor_owners_unavailable")
		code, raw = doAuth(t, srv, "GET", nicknamesPath+"?device=b1", nil, bob)
		if code != http.StatusOK || strings.Contains(string(raw), `"owners"`) {
			t.Fatalf("get on %q: %d %s", broken, code, raw)
		}
		putNickname(t, srv, "b1", bob, "밥") // people keep working
	}
	// Meanwhile the bot could store a value about itself; once the file is
	// back it stays hidden and the owner's value is gone too (overwritten).
	putNickname(t, srv, "x1", botx, "가짜")
	writeOwners(t, path, `{"version":1,"owners":{"botx":"alice"}}`)
	if l := getNicknames(t, srv, "a1", alice); !sameNicknames(l.Nicknames, map[string]string{"bob": "밥"}) || l.Owners["botx"] != "alice" {
		t.Fatalf("after fix: %+v", l)
	}
}

func TestOwnerRouteAbsentWithoutFile(t *testing.T) {
	_, srv, _, _, iss := roomOrderRelay(t) // no -actor-owners
	alice := iss.mint("subject-alice", nil)
	if code, raw := doAuth(t, srv, "PUT", ownedPath("bob"), nicknameBody(t, "a1", "밥"), alice); code != http.StatusNotFound {
		t.Fatalf("owner route without file: %d %s", code, raw)
	}
	code, raw := doAuth(t, srv, "GET", nicknamesPath+"?device=a1", nil, alice)
	if code != http.StatusOK || strings.Contains(string(raw), `"owners"`) {
		t.Fatalf("get without file: %d %s", code, raw)
	}
}

func TestNicknameSetByColumnAddedToOldTable(t *testing.T) {
	dataDir := t.TempDir()
	r, srv, _ := newTestRelayAt(t, testPolicy(), dataDir)
	srv.Close()
	// A #1077 v1 database: the table without set_by, one person's row.
	for _, q := range []string{
		`DROP TABLE actor_nickname`,
		`CREATE TABLE actor_nickname (actor TEXT PRIMARY KEY, nickname TEXT NOT NULL, updated_at INTEGER NOT NULL)`,
		`INSERT INTO actor_nickname VALUES ('alice', '엄마', 5)`,
	} {
		if _, err := r.db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	if err := r.db.Close(); err != nil {
		t.Fatal(err)
	}
	r2, srv2, _ := newTestRelayAt(t, testPolicy(), dataDir)
	defer srv2.Close()
	var setBy, nickname string
	if err := r2.db.QueryRow(`SELECT nickname, set_by FROM actor_nickname WHERE actor = 'alice'`).Scan(&nickname, &setBy); err != nil {
		t.Fatalf("read migrated row: %v", err)
	}
	if nickname != "엄마" || setBy != "" {
		t.Fatalf("migrated row: %q %q", nickname, setBy)
	}
}
