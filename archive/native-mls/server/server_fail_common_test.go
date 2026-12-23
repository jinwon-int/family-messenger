// failCommon pins (#1047 B-5): POST /mute, /read and /typing answer the shared
// store errors with the same status and body, and each log line names its own
// route. Refusals (4xx) are not logged.
package main

import (
	"bytes"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestFailCommonAnswersAndLogsPerRoute(t *testing.T) {
	const unavailable = `{"error":"device_policy_unavailable","detail":"device policy chain unreadable; writes fail closed"}`
	routes := []struct{ name, extra string }{{"mute", `,"muted":true`}, {"read", `,"seq":0`}, {"typing", ``}}

	r, srv, st, dir, first := newEnforcedRelay(t, testPolicy())
	seedActors(t, srv, st, first)
	var logged bytes.Buffer
	prev, flags := log.Writer(), log.Flags()
	log.SetOutput(&logged)
	log.SetFlags(0)
	t.Cleanup(func() { log.SetOutput(prev); log.SetFlags(flags) })

	// check posts to all three routes; wantLog is the line after "post <route> ",
	// "" when nothing may be logged.
	check := func(name, room, device string, status int, body, wantLog string) {
		t.Helper()
		for _, route := range routes {
			logged.Reset()
			code, raw := doJSON(t, srv, "POST", "/v2/rooms/"+room+"/"+route.name, []byte(`{"device":"`+device+`"`+route.extra+`}`))
			if got := strings.TrimSpace(string(raw)); code != status || got != body {
				t.Errorf("%s %s: status=%d body=%s, want %d %s", route.name, name, code, got, status, body)
			}
			want := ""
			if wantLog != "" {
				want = "post " + route.name + " " + wantLog
			}
			if got := logged.String(); (want == "" && got != "") || !strings.HasPrefix(got, want) {
				t.Errorf("%s %s: log %q, want prefix %q", route.name, name, got, want)
			}
		}
	}

	check("unknown room", "nope", "a1", http.StatusNotFound, `{"error":"no_such_room"}`, "")
	check("unknown device", "r", "ghost", http.StatusForbidden,
		`{"error":"device_not_allowed","detail":"device \"ghost\" is not active in the native device policy"}`, "")
	check("active non-member", "r", "c1", http.StatusForbidden, `{"error":"not_a_member"}`, "")

	genesis := filepath.Join(dir, "policy-000001.json")
	original, err := os.ReadFile(genesis)
	if err != nil {
		t.Fatalf("read genesis: %v", err)
	}
	if err := os.WriteFile(genesis, []byte(`{"revision":1,"tampered":true}`), 0600); err != nil {
		t.Fatalf("tamper genesis: %v", err)
	}
	check("unreadable policy", "r", "a1", http.StatusInternalServerError, unavailable, "room=r: native device policy chain: ")
	if err := os.WriteFile(genesis, original, 0600); err != nil {
		t.Fatalf("restore genesis: %v", err)
	}

	if code, raw := doJSON(t, srv, "POST", "/v2/rooms/r/close?device=a1", nil); code != http.StatusOK {
		t.Fatalf("close: status=%d body=%s", code, raw)
	}
	check("closed room", "r", "a1", http.StatusGone, `{"error":"room_closed"}`, "")

	// Any other store error is a bare 500; the cause stays in the log.
	if _, err := r.db.Exec(`ALTER TABLE mls_rooms RENAME TO mls_rooms_gone`); err != nil {
		t.Fatalf("break the store: %v", err)
	}
	check("store failure", "r", "a1", http.StatusInternalServerError, `{"error":"internal"}`, "room=r device=a1: no such table")
}
