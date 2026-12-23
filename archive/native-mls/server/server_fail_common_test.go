// failCommon pins (#1047 B-5): the room write routes answer the shared store
// errors with the same status and body, and each log line names its own route.
// Refusals (4xx) are not logged, except a non-member's close.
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

const (
	policyUnreadableBody = `{"error":"device_policy_unavailable","detail":"device policy chain unreadable; writes fail closed"}`
	ghostNotAllowedBody  = `{"error":"device_not_allowed","detail":"device \"ghost\" is not active in the native device policy"}`
)

// captureBareLog is captureLog without the timestamp, so a line can be compared
// from its first character.
func captureBareLog(t *testing.T) *bytes.Buffer {
	t.Helper()
	var logged bytes.Buffer
	captureLog(t, &logged)
	flags := log.Flags()
	log.SetFlags(0)
	t.Cleanup(func() { log.SetFlags(flags) })
	return &logged
}

// tamperPolicy makes the policy chain in dir unreadable until restore runs.
func tamperPolicy(t *testing.T, dir string) (restore func()) {
	t.Helper()
	genesis := filepath.Join(dir, "policy-000001.json")
	original, err := os.ReadFile(genesis)
	if err != nil {
		t.Fatalf("read genesis: %v", err)
	}
	if err := os.WriteFile(genesis, []byte(`{"revision":1,"tampered":true}`), 0600); err != nil {
		t.Fatalf("tamper genesis: %v", err)
	}
	return func() {
		t.Helper()
		if err := os.WriteFile(genesis, original, 0600); err != nil {
			t.Fatalf("restore genesis: %v", err)
		}
	}
}

func TestFailCommonAnswersAndLogsPerRoute(t *testing.T) {
	routes := []struct{ name, extra string }{{"mute", `,"muted":true`}, {"read", `,"seq":0`}, {"typing", ``}}

	r, srv, st, dir, first := newEnforcedRelay(t, testPolicy())
	seedActors(t, srv, st, first)
	logged := captureBareLog(t)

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
	check("unknown device", "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("active non-member", "r", "c1", http.StatusForbidden, `{"error":"not_a_member"}`, "")

	restore := tamperPolicy(t, dir)
	check("unreadable policy", "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "room=r: native device policy chain: ")
	restore()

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

// The event, close, key package and blob routes keep errors of their own next
// to the shared ones: a missing key package or blob, close's logged refusal,
// and a 500 line that does not name the device (event, key package publish,
// blobs).
func TestFailCommonNextToRouteErrors(t *testing.T) {
	r, srv, st, dir, first := newEnforcedRelay(t, testPolicy())
	seedActors(t, srv, st, first)
	logged := captureBareLog(t)

	event := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "POST", "/v2/rooms/"+room+"/events", postEventBody(t, device, "x1", "application", 1, nil, nil, []byte("hi")))
	}
	closeRoom := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "POST", "/v2/rooms/"+room+"/close?device="+device, nil)
	}
	consume := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "GET", "/v2/rooms/"+room+"/keypackages?device=b1&consumer="+device, nil)
	}
	lobby := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "GET", "/v2/lobby/keypackages?device=b1&consumer="+device+"&room="+room, nil)
	}
	publish := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "POST", "/v2/rooms/"+room+"/keypackages", lobbyPublishBody(t, device, "k1"))
	}
	putBlob := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "POST", "/v2/rooms/"+room+"/blobs?device="+device, []byte("hi"))
	}
	getBlob := func(room, device string) (int, []byte) {
		return doJSON(t, srv, "GET", "/v2/rooms/"+room+"/blobs/"+blobSum([]byte("none"))+"?device="+device, nil)
	}
	// wantLog is a prefix of the one line logged; "" when nothing may be.
	check := func(name string, call func(room, device string) (int, []byte), room, device string, status int, body, wantLog string) {
		t.Helper()
		logged.Reset()
		code, raw := call(room, device)
		if got := strings.TrimSpace(string(raw)); code != status || got != body {
			t.Errorf("%s: status=%d body=%s, want %d %s", name, code, got, status, body)
		}
		if got := logged.String(); (wantLog == "" && got != "") || !strings.HasPrefix(got, wantLog) {
			t.Errorf("%s: log %q, want prefix %q", name, got, wantLog)
		}
	}
	const (
		noRoom    = `{"error":"no_such_room"}`
		noKey     = `{"error":"no_live_key_package"}`
		notMember = `{"error":"not_a_member"}`
		closed    = `{"error":"room_closed"}`
		internal  = `{"error":"internal"}`
	)

	check("close unknown room", closeRoom, "nope", "a1", http.StatusNotFound, noRoom, "")
	check("consume unknown room", consume, "nope", "a1", http.StatusNotFound, noRoom, "")
	check("lobby unfounded room", lobby, "nope", "a1", http.StatusNotFound, noKey, "")
	check("consume no key", consume, "r", "a1", http.StatusNotFound, noKey, "")
	check("lobby no key", lobby, "r", "a1", http.StatusNotFound, noKey, "")
	check("put blob unknown room", putBlob, "nope", "a1", http.StatusNotFound, noRoom, "")
	check("get blob unknown room", getBlob, "nope", "a1", http.StatusNotFound, noRoom, "")
	check("get blob no blob", getBlob, "r", "a1", http.StatusNotFound, `{"error":"no_such_blob"}`, "")

	check("event unknown device", event, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("close unknown device", closeRoom, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("consume unknown device", consume, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("lobby unknown device", lobby, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("publish unknown device", publish, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("put blob unknown device", putBlob, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")
	check("get blob unknown device", getBlob, "r", "ghost", http.StatusForbidden, ghostNotAllowedBody, "")

	check("event non-member", event, "r", "c1", http.StatusForbidden, notMember, "")
	check("close non-member", closeRoom, "r", "c1", http.StatusForbidden, notMember, "close room=r device=c1: not a tracked member\n")
	check("consume non-member", consume, "r", "c1", http.StatusForbidden, notMember, "")
	check("lobby non-member", lobby, "r", "c1", http.StatusForbidden, notMember, "")
	check("put blob non-member", putBlob, "r", "c1", http.StatusForbidden, notMember, "")
	check("get blob non-member", getBlob, "r", "c1", http.StatusForbidden, notMember, "")

	restore := tamperPolicy(t, dir)
	check("event unreadable policy", event, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "post event room=r: native device policy chain: ")
	check("close unreadable policy", closeRoom, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "close room=r: native device policy chain: ")
	check("consume unreadable policy", consume, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "consume keypackage room=r: native device policy chain: ")
	check("lobby unreadable policy", lobby, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "consume lobby keypackage room=r: native device policy chain: ")
	check("publish unreadable policy", publish, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "post keypackages room=r: native device policy chain: ")
	check("put blob unreadable policy", putBlob, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "post blob room=r: native device policy chain: ")
	check("get blob unreadable policy", getBlob, "r", "a1", http.StatusInternalServerError, policyUnreadableBody, "get blob room=r: native device policy chain: ")
	restore()

	check("close", closeRoom, "r", "a1", http.StatusOK, `{"closed":true}`, "")
	check("close again", closeRoom, "r", "a1", http.StatusOK, `{"closed":true}`, "")
	check("event closed room", event, "r", "a1", http.StatusGone, closed, "")
	check("consume closed room", consume, "r", "a1", http.StatusGone, closed, "")
	check("lobby closed room", lobby, "r", "a1", http.StatusGone, closed, "")
	check("publish closed room", publish, "r", "a1", http.StatusGone, closed, "")
	check("put blob closed room", putBlob, "r", "a1", http.StatusGone, closed, "")
	check("get blob closed room", getBlob, "r", "a1", http.StatusGone, closed, "")

	if _, err := r.db.Exec(`ALTER TABLE mls_rooms RENAME TO mls_rooms_gone`); err != nil {
		t.Fatalf("break the store: %v", err)
	}
	check("event store failure", event, "r", "a1", http.StatusInternalServerError, internal, "post event room=r: no such table")
	check("close store failure", closeRoom, "r", "a1", http.StatusInternalServerError, internal, "close room=r device=a1: no such table")
	check("consume store failure", consume, "r", "a1", http.StatusInternalServerError, internal, "consume keypackage room=r device=b1: no such table")
	check("lobby store failure", lobby, "r", "a1", http.StatusInternalServerError, internal, "consume lobby keypackage room=r device=b1: no such table")
	check("publish store failure", publish, "r", "a1", http.StatusInternalServerError, internal, "post keypackages room=r: no such table")
	check("put blob store failure", putBlob, "r", "a1", http.StatusInternalServerError, internal, "post blob room=r: no such table")
	check("get blob store failure", getBlob, "r", "a1", http.StatusInternalServerError, internal, "get blob room=r: no such table")
}
