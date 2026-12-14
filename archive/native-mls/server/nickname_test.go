// Person nickname tests (nickname v1, #1077, nickname.go).
// Pinned here: a relay with nothing stored answers
// {"nicknames":{},"updated_at":0}; PUT stores the caller actor's nickname
// (last write wins) and "" clears it, which drops the actor from the list but
// keeps updated_at moving; the row is keyed by the device-policy actor so a
// second device of the same person overwrites it and nobody can write
// another actor's; every bound device reads the whole family list; the
// character rule (trimmed, 1..20 code points, no controls / bidi controls /
// separators / invisible characters, one visible character; emoji sequences
// allowed); authentication answers the room-order codes (401 unauthorized,
// 400 device_required / bad_identifier, 403 device_subject_mismatch for
// foreign, unknown and revoked devices alike, 500 device_policy_unavailable);
// the routes exist only with a verifier and a device store; and the row
// survives a restart and an open over a database that predates the table.
package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/jinwon-int/family-messenger/archive/native-mls/server/internal/devicepolicy"
)

func nicknameBody(t *testing.T, device, nickname string) []byte {
	t.Helper()
	return mustJSON(t, map[string]any{"device": device, "nickname": nickname})
}

func getNicknames(t *testing.T, srv *httptest.Server, device, token string) nicknameList {
	t.Helper()
	code, raw := doAuth(t, srv, "GET", nicknamesPath+"?device="+device, nil, token)
	if code != http.StatusOK {
		t.Fatalf("get nicknames %s: %d %s", device, code, raw)
	}
	var l nicknameList
	decodeInto(t, raw, &l)
	if l.Nicknames == nil {
		t.Fatalf("get nicknames %s: nicknames is null in %s", device, raw)
	}
	return l
}

func putNickname(t *testing.T, srv *httptest.Server, device, token, nickname string) nicknameEntry {
	t.Helper()
	code, raw := doAuth(t, srv, "PUT", nicknamePath, nicknameBody(t, device, nickname), token)
	if code != http.StatusOK {
		t.Fatalf("put nickname %s %q: %d %s", device, nickname, code, raw)
	}
	var e nicknameEntry
	decodeInto(t, raw, &e)
	return e
}

func sameNicknames(got, want map[string]string) bool {
	if len(got) != len(want) {
		return false
	}
	for k, v := range want {
		if got[k] != v {
			return false
		}
	}
	return true
}

func TestNicknameSetReadClear(t *testing.T) {
	_, srv, _, _, iss := roomOrderRelay(t) // alice a1 a2 (a3 revoked), bob b1
	alice, bob := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil)

	// Nothing stored: the exact empty body, no-store headers.
	resp, body := doHeadersResp(t, srv, "GET", nicknamesPath+"?device=b1", map[string]string{"Cf-Access-Jwt-Assertion": bob})
	if resp.StatusCode != http.StatusOK || body != "{\"nicknames\":{},\"updated_at\":0}\n" {
		t.Fatalf("empty get: %d %q", resp.StatusCode, body)
	}
	if resp.Header.Get("Cache-Control") != "no-store" || !strings.HasPrefix(resp.Header.Get("Content-Type"), "application/json") {
		t.Fatalf("empty get headers: %v", resp.Header)
	}

	// a1 sets alice's nickname; the answer names the chain actor.
	got := putNickname(t, srv, "a1", alice, "엄마🍎")
	if got.Actor != "alice" || got.Nickname != "엄마🍎" || got.UpdatedAt <= 0 {
		t.Fatalf("alice put: %+v", got)
	}
	// Every bound device reads the family list — alice's own and bob's.
	for _, c := range []struct{ device, token string }{{"a1", alice}, {"a2", alice}, {"b1", bob}} {
		if l := getNicknames(t, srv, c.device, c.token); !sameNicknames(l.Nicknames, map[string]string{"alice": "엄마🍎"}) || l.UpdatedAt != got.UpdatedAt {
			t.Fatalf("%s get: %+v", c.device, l)
		}
	}
	// a2 (same person) overwrites; bob adds his own.
	putNickname(t, srv, "a2", alice, "진원")
	if e := putNickname(t, srv, "b1", bob, "아빠"); e.Actor != "bob" {
		t.Fatalf("bob put: %+v", e)
	}
	if l := getNicknames(t, srv, "a1", alice); !sameNicknames(l.Nicknames, map[string]string{"alice": "진원", "bob": "아빠"}) {
		t.Fatalf("after overwrite: %+v", l)
	}
	// An identical write is fine (idempotent value).
	putNickname(t, srv, "a1", alice, "진원")

	// "" clears alice: absent from the list, bob untouched, updated_at > 0.
	cleared := putNickname(t, srv, "a1", alice, "")
	if cleared.Actor != "alice" || cleared.Nickname != "" || cleared.UpdatedAt <= 0 {
		t.Fatalf("clear: %+v", cleared)
	}
	l := getNicknames(t, srv, "b1", bob)
	if !sameNicknames(l.Nicknames, map[string]string{"bob": "아빠"}) || l.UpdatedAt < cleared.UpdatedAt {
		t.Fatalf("after clear: %+v", l)
	}
	// Clearing a never-set actor is fine too.
	_, srv2, _, _, iss2 := roomOrderRelay(t)
	if e := putNickname(t, srv2, "b1", iss2.mint("subject-bob", nil), ""); e.Actor != "bob" || e.Nickname != "" {
		t.Fatalf("clear never set: %+v", e)
	}
}

func TestNicknameValidation(t *testing.T) {
	_, srv, _, _, iss := roomOrderRelay(t)
	alice := iss.mint("subject-alice", nil)

	cases := []struct {
		name, body, code string
		status           int
	}{
		{"21 characters", string(nicknameBody(t, "a1", strings.Repeat("가", 21))), "bad_nickname", 400},
		{"leading space", string(nicknameBody(t, "a1", " 엄마")), "bad_nickname", 400},
		{"trailing space", string(nicknameBody(t, "a1", "엄마 ")), "bad_nickname", 400},
		{"trailing ideographic space", string(nicknameBody(t, "a1", "엄마\u3000")), "bad_nickname", 400},
		{"only spaces", string(nicknameBody(t, "a1", "   ")), "bad_nickname", 400},
		{"newline", string(nicknameBody(t, "a1", "엄\n마")), "bad_nickname", 400},
		{"tab", string(nicknameBody(t, "a1", "엄\t마")), "bad_nickname", 400},
		{"C1 control", string(nicknameBody(t, "a1", "엄\u0085마")), "bad_nickname", 400},
		{"RLO", string(nicknameBody(t, "a1", "엄마\u202e")), "bad_nickname", 400},
		{"LRI", string(nicknameBody(t, "a1", "\u2066엄마")), "bad_nickname", 400},
		{"RLM", string(nicknameBody(t, "a1", "엄\u200f마")), "bad_nickname", 400},
		{"ALM", string(nicknameBody(t, "a1", "엄\u061c마")), "bad_nickname", 400},
		{"line separator", string(nicknameBody(t, "a1", "엄\u2028마")), "bad_nickname", 400},
		{"zero width space", string(nicknameBody(t, "a1", "엄\u200b마")), "bad_nickname", 400},
		{"word joiner", string(nicknameBody(t, "a1", "엄\u2060마")), "bad_nickname", 400},
		{"BOM", string(nicknameBody(t, "a1", "엄\ufeff마")), "bad_nickname", 400},
		{"only a variation selector", string(nicknameBody(t, "a1", "\ufe0f")), "bad_nickname", 400},
		{"only a combining mark", string(nicknameBody(t, "a1", "\u0301")), "bad_nickname", 400},
		{"missing nickname", `{"device":"a1"}`, "nickname_required", 400},
		{"null nickname", `{"device":"a1","nickname":null}`, "bad_request", 400},
		{"nickname not a string", `{"device":"a1","nickname":7}`, "bad_request", 400},
		{"missing device", `{"nickname":"엄마"}`, "device_required", 400},
		{"empty device", `{"device":"","nickname":"엄마"}`, "device_required", 400},
		{"bad device", `{"device":"a 1","nickname":"엄마"}`, "bad_identifier", 400},
		{"unknown field", `{"device":"a1","nickname":"엄마","actor":"bob"}`, "bad_request", 400},
		{"duplicate key", `{"device":"a1","nickname":"엄마","nickname":"아빠"}`, "bad_request", 400},
		{"empty body", ``, "empty_body", 400},
	}
	for _, c := range cases {
		code, raw := doAuth(t, srv, "PUT", nicknamePath, []byte(c.body), alice)
		if code != c.status || errField(t, raw) != c.code {
			t.Fatalf("%s: %d %s, want %d %s", c.name, code, raw, c.status, c.code)
		}
	}
	// The 400 says why.
	if _, raw := doAuth(t, srv, "PUT", nicknamePath, nicknameBody(t, "a1", "엄마\u202e"), alice); !strings.Contains(string(raw), "U+202E") {
		t.Fatalf("detail: %s", raw)
	}
	// Nothing above was stored.
	if l := getNicknames(t, srv, "a1", alice); len(l.Nicknames) != 0 || l.UpdatedAt != 0 {
		t.Fatalf("after refused puts: %+v", l)
	}
	// Accepted: exactly 20 code points, Hangul + emoji, ZWJ sequences,
	// variation selectors, inner spaces, Latin with digits and punctuation.
	for _, name := range []string{
		strings.Repeat("가", 20),
		"쩡이🍎",
		"진군✳\ufe0f",
		"👨\u200d👩\u200d👧",
		"우리 엄마",
		"Mom-2!",
		"e\u0301", // e + combining acute: a letter is visible
	} {
		if e := putNickname(t, srv, "a1", alice, name); e.Nickname != name {
			t.Fatalf("accepted %q: %+v", name, e)
		}
		if l := getNicknames(t, srv, "a2", alice); l.Nicknames["alice"] != name {
			t.Fatalf("read back %q: %+v", name, l)
		}
	}
	// GET query validation.
	for p, want := range map[string]string{
		nicknamesPath:                   "device_required",
		nicknamesPath + "?device=":      "device_required",
		nicknamesPath + "?device=a%201": "bad_identifier",
	} {
		if code, raw := doAuth(t, srv, "GET", p, nil, alice); code != http.StatusBadRequest || errField(t, raw) != want {
			t.Fatalf("GET %s: %d %s, want %s", p, code, raw, want)
		}
	}
}

func TestNicknameAuth(t *testing.T) {
	_, srv, _, dir, iss := roomOrderRelay(t)
	alice, bob := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil)
	putA1 := nicknameBody(t, "a1", "엄마")

	// No / invalid token → bare 401 like /v2/me.
	for name, headers := range map[string]map[string]string{
		"none":    {},
		"garbage": {"Cf-Access-Jwt-Assertion": "not.a.jwt"},
		"cookie":  {"Cookie": "CF_Authorization=" + alice},
	} {
		for _, m := range []struct {
			method, path string
			body         []byte
		}{{"GET", nicknamesPath + "?device=a1", nil}, {"PUT", nicknamePath, putA1}} {
			code, raw := doHeaders(t, srv, m.method, m.path, m.body, headers)
			if code != http.StatusUnauthorized || errField(t, raw) != "unauthorized" {
				t.Fatalf("%s %s: %d %s", name, m.method, code, raw)
			}
		}
	}
	// Cross-site browser request refused before anything else.
	if code, _ := doHeaders(t, srv, "PUT", nicknamePath, putA1, map[string]string{"Cf-Access-Jwt-Assertion": alice, "Sec-Fetch-Site": "cross-site"}); code != http.StatusForbidden {
		t.Fatalf("cross-site: %d", code)
	}
	// Another subject's device, an unknown device and a revoked device: one
	// indistinguishable 403 (bindDevice), on GET and PUT.
	for name, c := range map[string]struct{ device, token string }{
		"bob token, alice device": {"a1", bob},
		"alice token, bob device": {"b1", alice},
		"unknown device":          {"zz9", alice},
		"revoked device":          {"a3", alice},
	} {
		if code, raw := doAuth(t, srv, "GET", nicknamesPath+"?device="+c.device, nil, c.token); code != http.StatusForbidden || errField(t, raw) != "device_subject_mismatch" {
			t.Fatalf("%s GET: %d %s", name, code, raw)
		}
		if code, raw := doAuth(t, srv, "PUT", nicknamePath, nicknameBody(t, c.device, "가짜"), c.token); code != http.StatusForbidden || errField(t, raw) != "device_subject_mismatch" {
			t.Fatalf("%s PUT: %d %s", name, code, raw)
		}
	}
	// None of the refused writes stored anything.
	if l := getNicknames(t, srv, "a1", alice); len(l.Nicknames) != 0 {
		t.Fatalf("after refused writes: %+v", l)
	}
	// Methods: PUT only on /me/nickname, GET only on /nicknames.
	if code, _ := doAuth(t, srv, "POST", nicknamePath, putA1, alice); code != http.StatusMethodNotAllowed {
		t.Fatalf("POST nickname: %d", code)
	}
	if code, _ := doAuth(t, srv, "GET", nicknamePath+"?device=a1", nil, alice); code != http.StatusMethodNotAllowed {
		t.Fatalf("GET nickname: %d", code)
	}
	if code, _ := doAuth(t, srv, "PUT", nicknamesPath, putA1, alice); code != http.StatusMethodNotAllowed {
		t.Fatalf("PUT nicknames: %d", code)
	}
	// A tampered chain fails closed.
	genesis := filepath.Join(dir, "policy-000001.json")
	if err := os.WriteFile(genesis, []byte(`{"revision":1,"tampered":true}`), 0600); err != nil {
		t.Fatal(err)
	}
	if code, raw := doAuth(t, srv, "PUT", nicknamePath, putA1, alice); code != http.StatusInternalServerError || errField(t, raw) != "device_policy_unavailable" {
		t.Fatalf("corrupt chain PUT: %d %s", code, raw)
	}
	if code, raw := doAuth(t, srv, "GET", nicknamesPath+"?device=a1", nil, alice); code != http.StatusInternalServerError || errField(t, raw) != "device_policy_unavailable" {
		t.Fatalf("corrupt chain GET: %d %s", code, raw)
	}
}

// The actor is the chain record's, not the device id's prefix: a device
// named like bob's but enrolled under alice writes alice's nickname.
func TestNicknameActorComesFromPolicyChain(t *testing.T) {
	_, srv, st, _, iss := roomOrderRelay(t)
	enrollDevice(t, st, map[string]string{"alice": "a1"}, "bob-lookalike", "alice")
	alice, bob := iss.mint("subject-alice", nil), iss.mint("subject-bob", nil)
	if e := putNickname(t, srv, "bob-lookalike", alice, "엄마"); e.Actor != "alice" {
		t.Fatalf("lookalike put: %+v", e)
	}
	if l := getNicknames(t, srv, "b1", bob); !sameNicknames(l.Nicknames, map[string]string{"alice": "엄마"}) {
		t.Fatalf("bob reads: %+v", l)
	}
}

// The routes exist only with a verifier AND a device store (404 = old relay
// to the clients, which keep their built-in names).
func TestNicknameAbsentWithoutVerifierOrStore(t *testing.T) {
	_, srv, _, _, _ := newEnforcedRelay(t, testPolicy())
	if code, _ := doJSON(t, srv, "GET", nicknamesPath+"?device=a1", nil); code != http.StatusNotFound {
		t.Fatalf("GET without verifier: %d", code)
	}
	if code, _ := doJSON(t, srv, "PUT", nicknamePath, []byte(`{}`)); code != http.StatusNotFound {
		t.Fatalf("PUT without verifier: %d", code)
	}
	r, srv2 := newTestRelay(t, testPolicy())
	iss := newTestIssuer(t)
	r.access = iss.verifier()
	srv2.Config.Handler = r.routes()
	tok := iss.mint("s", nil)
	if code, _ := doAuth(t, srv2, "GET", nicknamesPath+"?device=a1", nil, tok); code != http.StatusNotFound {
		t.Fatalf("GET without store: %d", code)
	}
	if code, _ := doAuth(t, srv2, "PUT", nicknamePath, []byte(`{}`), tok); code != http.StatusNotFound {
		t.Fatalf("PUT without store: %d", code)
	}
}

// The row lives in the relay's one SQLite file (what the snapshot copies):
// it survives a restart, and opening a database from before #1077 (no
// actor_nickname table, e.g. a restored older snapshot) creates the table
// and answers an empty list without touching the other tables.
func TestNicknameSurvivesRestartAndOldDatabase(t *testing.T) {
	policyDir := t.TempDir()
	if err := os.Chmod(policyDir, 0700); err != nil {
		t.Fatal(err)
	}
	st, err := devicepolicy.OpenDevicePolicyStore(policyDir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Init(); err != nil {
		t.Fatal(err)
	}
	iss := newTestIssuer(t)
	alice := iss.mint("subject-alice", nil)
	start := func(dataDir string) (*relay, *httptest.Server) {
		r, srv, _ := newTestRelayAt(t, testPolicy(), dataDir)
		r.devices = st
		r.access = iss.verifier()
		srv.Config.Handler = r.routes()
		return r, srv
	}
	stop := func(r *relay, srv *httptest.Server) {
		srv.Close()
		if err := r.db.Close(); err != nil {
			t.Fatalf("close relay: %v", err)
		}
	}

	dataDir := t.TempDir()
	r1, srv1 := start(dataDir)
	enrollDevice(t, st, map[string]string{}, "a1", "alice")
	putNickname(t, srv1, "a1", alice, "엄마")
	stop(r1, srv1)

	r2, srv2 := start(dataDir)
	if l := getNicknames(t, srv2, "a1", alice); !sameNicknames(l.Nicknames, map[string]string{"alice": "엄마"}) {
		t.Fatalf("after restart: %+v", l)
	}
	// Simulate a pre-#1077 database: drop the table, keep a marker row elsewhere.
	if _, err := r2.db.Exec(`DROP TABLE actor_nickname`); err != nil {
		t.Fatal(err)
	}
	if _, err := r2.db.Exec(`INSERT INTO push_devices (device, token, topic, updated_at) VALUES ('a1', x'00', 't', 1)`); err != nil {
		t.Fatal(err)
	}
	stop(r2, srv2)

	r3, srv3 := start(dataDir)
	if l := getNicknames(t, srv3, "a1", alice); len(l.Nicknames) != 0 || l.UpdatedAt != 0 {
		t.Fatalf("old database: %+v", l)
	}
	var n int
	if err := r3.db.QueryRow(`SELECT COUNT(*) FROM push_devices`).Scan(&n); err != nil || n != 1 {
		t.Fatalf("other tables touched: n=%d err=%v", n, err)
	}
	if e := putNickname(t, srv3, "a1", alice, "엄마"); e.Actor != "alice" {
		t.Fatalf("set on old database: %+v", e)
	}
}

// The character rule in isolation (the clients mirror it).
func TestNicknameProblem(t *testing.T) {
	for _, ok := range []string{"a", "엄마", "쩡이🍎", "진군✳\ufe0f", strings.Repeat("🍎", 20), "a b"} {
		if p := nicknameProblem(ok); p != "" {
			t.Fatalf("%q refused: %s", ok, p)
		}
	}
	for bad, want := range map[string]string{
		strings.Repeat("🍎", 21): "longer than 20",
		" a":                    "leading or trailing",
		"a\u00a0":               "leading or trailing", // NBSP is white space
		"a\x7fb":                "U+007F",
		"a\u202ab":              "U+202A",
		"\u200d":                "no visible", // ZWJ alone
		"\x80":                  "not valid UTF-8",
	} {
		if p := nicknameProblem(bad); !strings.Contains(p, want) {
			t.Fatalf("%q: %q, want %q", bad, p, want)
		}
	}
}
