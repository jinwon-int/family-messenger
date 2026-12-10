package main

import (
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// #904 G3 — POST /v2/push/devices with fcm_token, FCM HTTP v1 data-only send.

const (
	testFCMProject = "hande-test"
	testFCMEmail   = "relay@hande-test.iam.gserviceaccount.com"
	testFCMKeyID   = "kid-1"
	iosTopic       = "com.seoyoon-family.hande"
	androidTopic   = "com.seoyoon_family.hande"
)

func fcmBody(device, token, topic string) []byte {
	b, _ := json.Marshal(map[string]any{"device": device, "fcm_token": token, "topic": topic})
	return b
}

var (
	testFCMKeyOnce sync.Once
	testFCMKeyVal  *rsa.PrivateKey
)

// testFCMKey: one 2048-bit RSA key for the whole test binary (generation is slow).
func testFCMKey(t *testing.T) *rsa.PrivateKey {
	t.Helper()
	testFCMKeyOnce.Do(func() {
		key, err := rsa.GenerateKey(rand.Reader, 2048)
		if err != nil {
			panic(err)
		}
		testFCMKeyVal = key
	})
	return testFCMKeyVal
}

func testFCMAccount(t *testing.T) *fcmAccount {
	t.Helper()
	return &fcmAccount{projectID: testFCMProject, clientEmail: testFCMEmail, keyID: testFCMKeyID, key: testFCMKey(t)}
}

// fakeFCM stands in for oauth2.googleapis.com/token and fcm.googleapis.com.
type fakeFCM struct {
	srv *httptest.Server

	mu           sync.Mutex
	assertions   []string
	sends        []fcmCall
	issued       int
	expiresIn    int64             // token reply expires_in (default 3600)
	oauthError   string            // when set, the token endpoint answers 400 {"error": …}
	rejectAccess map[string]bool   // access tokens answered 401 UNAUTHENTICATED
	rejectAll    bool              // every access token answered 401
	reply        map[string]string // fcm token -> "unregistered" | "notfound" | "invalid"
}

type fcmCall struct {
	path, auth, contentType, token string
	body                           []byte
}

func newFakeFCM(t *testing.T) *fakeFCM {
	f := &fakeFCM{rejectAccess: map[string]bool{}, reply: map[string]string{}, expiresIn: 3600}
	f.srv = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		body, _ := io.ReadAll(req.Body)
		w.Header().Set("content-type", "application/json")
		if req.URL.Path == "/token" {
			form, _ := url.ParseQuery(string(body))
			f.mu.Lock()
			defer f.mu.Unlock()
			if req.Method != http.MethodPost || req.Header.Get("content-type") != "application/x-www-form-urlencoded" || form.Get("grant_type") != fcmGrantType {
				w.WriteHeader(http.StatusBadRequest)
				_, _ = w.Write([]byte(`{"error":"unsupported_grant_type"}`))
				return
			}
			f.assertions = append(f.assertions, form.Get("assertion"))
			if f.oauthError != "" {
				w.WriteHeader(http.StatusBadRequest)
				_, _ = w.Write([]byte(`{"error":"` + f.oauthError + `","error_description":"Invalid JWT Signature."}`))
				return
			}
			f.issued++
			_, _ = w.Write([]byte(`{"access_token":"at-` + strconv.Itoa(f.issued) + `","token_type":"Bearer","expires_in":` + strconv.FormatInt(f.expiresIn, 10) + `}`))
			return
		}
		var env fcmEnvelope
		_ = json.Unmarshal(body, &env)
		call := fcmCall{path: req.URL.Path, auth: req.Header.Get("authorization"), contentType: req.Header.Get("content-type"), token: env.Message.Token, body: body}
		f.mu.Lock()
		f.sends = append(f.sends, call)
		access := strings.TrimPrefix(call.auth, "Bearer ")
		unauth := f.rejectAll || f.rejectAccess[access]
		how := f.reply[env.Message.Token]
		f.mu.Unlock()
		switch {
		case unauth:
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":{"code":401,"message":"Request had invalid authentication credentials.","status":"UNAUTHENTICATED"}}`))
		case how == "unregistered":
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte(`{"error":{"code":404,"message":"Requested entity was not found.","status":"NOT_FOUND","details":[{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"UNREGISTERED"}]}}`))
		case how == "notfound": // e.g. a wrong project id: 404 without an FcmError
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte(`{"error":{"code":404,"message":"Requested entity was not found.","status":"NOT_FOUND"}}`))
		case how == "invalid":
			w.WriteHeader(http.StatusBadRequest)
			_, _ = w.Write([]byte(`{"error":{"code":400,"message":"bad","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.BadRequest","fieldViolations":[{"field":"message.token","description":"x"}]},{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"INVALID_ARGUMENT"}]}}`))
		default:
			_, _ = w.Write([]byte(`{"name":"projects/` + testFCMProject + `/messages/0:1"}`))
		}
	}))
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeFCM) sender(t *testing.T) *fcmSender {
	t.Helper()
	s, err := newFCMSender(testFCMAccount(t), f.srv.URL+"/token", f.srv.URL, f.srv.Client())
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func (f *fakeFCM) taken() []fcmCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := f.sends
	f.sends = nil
	return out
}

func (f *fakeFCM) exchanges() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.assertions)
}

func (f *fakeFCM) set(fn func()) {
	f.mu.Lock()
	defer f.mu.Unlock()
	fn()
}

// verifyFCMAssertion checks the RS256 JWT the relay posted to the token endpoint.
func verifyFCMAssertion(t *testing.T, jwt string, pub *rsa.PublicKey, aud string) {
	t.Helper()
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		t.Fatalf("assertion parts = %d", len(parts))
	}
	var header, claims map[string]any
	for i, v := range []*map[string]any{&header, &claims} {
		raw, err := base64.RawURLEncoding.DecodeString(parts[i])
		if err != nil || json.Unmarshal(raw, v) != nil {
			t.Fatalf("assertion part %d: %v", i, err)
		}
	}
	if header["alg"] != "RS256" || header["typ"] != "JWT" || header["kid"] != testFCMKeyID {
		t.Fatalf("assertion header %v", header)
	}
	if claims["iss"] != testFCMEmail || claims["scope"] != fcmScope || claims["aud"] != aud {
		t.Fatalf("assertion claims %v", claims)
	}
	iat, _ := claims["iat"].(float64)
	exp, _ := claims["exp"].(float64)
	if iat == 0 || exp-iat != 3600 {
		t.Fatalf("assertion iat=%v exp=%v, want a one-hour lifetime", claims["iat"], claims["exp"])
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		t.Fatalf("assertion signature: %v", err)
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(pub, crypto.SHA256, digest[:], sig); err != nil {
		t.Fatalf("assertion signature does not verify: %v", err)
	}
}

func pushRow(t *testing.T, r *relay, device string) (platform, token, topic string, ok bool) {
	t.Helper()
	var tok []byte
	err := r.db.QueryRow(`SELECT platform, token, topic FROM push_devices WHERE device = ?`, device).Scan(&platform, &tok, &topic)
	if err != nil {
		return "", "", "", false
	}
	return platform, string(tok), topic, true
}

func TestFCMRegistrationWire(t *testing.T) {
	r, srv := newTestRelay(t, testPolicy())
	const tok = "fID-1:APA91b_abcDEF-123"
	for i := 0; i < 2; i++ {
		if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody("f1", tok, androidTopic)); st != http.StatusNoContent {
			t.Fatalf("register #%d: %d %s", i, st, raw)
		}
	}
	if platform, token, topic, ok := pushRow(t, r, "f1"); !ok || platform != platformFCM || token != tok || topic != androidTopic {
		t.Fatalf("fcm row = %q %q %q %v", platform, token, topic, ok)
	}
	if n := tableCount(t, r, `SELECT COUNT(*) FROM push_devices`); n != 1 {
		t.Fatalf("registrations = %d, want 1", n)
	}
	// The pre-G3 body is stored as apns, as it always was.
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", pushBody("a1", []byte{0xaa, 0xbb}, iosTopic)); st != http.StatusNoContent {
		t.Fatalf("apns register: %d %s", st, raw)
	}
	if platform, token, _, ok := pushRow(t, r, "a1"); !ok || platform != platformAPNs || hex.EncodeToString([]byte(token)) != "aabb" {
		t.Fatalf("apns row = %q %x %v", platform, token, ok)
	}
	// A device id that re-registers with the other kind of token changes platform.
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", pushBody("f1", []byte{0x01}, iosTopic)); st != http.StatusNoContent {
		t.Fatalf("re-register as apns: %d %s", st, raw)
	}
	if platform, _, _, _ := pushRow(t, r, "f1"); platform != platformAPNs {
		t.Fatalf("platform after apns re-register = %q", platform)
	}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody("f1", tok, androidTopic)); st != http.StatusNoContent {
		t.Fatalf("re-register as fcm: %d %s", st, raw)
	}
	if platform, token, _, _ := pushRow(t, r, "f1"); platform != platformFCM || token != tok {
		t.Fatalf("after fcm re-register = %q %q", platform, token)
	}

	both, _ := json.Marshal(map[string]any{"device": "f1", "fcm_token": tok, "apns_token": "AQ==", "topic": androidTopic})
	bad := []struct {
		body []byte
		code string
	}{
		{both, "push_token_conflict"},
		{fcmBody("f1", "has space", androidTopic), "bad_fcm_token"},
		{fcmBody("f1", "tab\there", androidTopic), "bad_fcm_token"},
		{fcmBody("f1", "한글", androidTopic), "bad_fcm_token"},
		{fcmBody("f1", strings.Repeat("a", maxFCMTokenLen+1), androidTopic), "bad_fcm_token"},
		{fcmBody("f1", tok, iosTopic), "bad_topic"},                                  // '-' is not legal in an application id
		{fcmBody("f1", tok, "com..example"), "bad_topic"},                            //
		{pushBody("a1", []byte{1}, androidTopic), "bad_topic"},                       // '_' is still refused for a bundle id
		{[]byte(`{"device":"f1","topic":"` + androidTopic + `"}`), "bad_apns_token"}, // neither token: unchanged code
		{fcmBody("f.1", tok, androidTopic), "bad_identifier"},
		{[]byte(`{"device":"f1","fcm_token":"x","topic":"` + androidTopic + `","sender":"x"}`), "bad_request"},
		{[]byte(`{"device":"f1","fcm_token":7,"topic":"` + androidTopic + `"}`), "bad_request"},
	}
	for _, b := range bad {
		if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", b.body); st != http.StatusBadRequest || errField(t, raw) != b.code {
			t.Fatalf("POST %.80s: %d %s, want 400 %s", b.body, st, raw, b.code)
		}
	}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody("f2", strings.Repeat("a", maxFCMTokenLen), androidTopic)); st != http.StatusNoContent {
		t.Fatalf("max-length fcm token: %d %s", st, raw)
	}

	// The allow-list covers both kinds of topic.
	r.pushTopics = map[string]bool{iosTopic: true, androidTopic: true}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody("f1", tok, "com.other_app.x")); st != http.StatusBadRequest || errField(t, raw) != "topic_not_allowed" {
		t.Fatalf("disallowed fcm topic: %d %s", st, raw)
	}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody("f1", tok, androidTopic)); st != http.StatusNoContent {
		t.Fatalf("allowed fcm topic: %d %s", st, raw)
	}

	for i := 0; i < 2; i++ {
		if st, raw := doJSON(t, srv, "DELETE", "/v2/push/devices?device=f1", nil); st != http.StatusNoContent {
			t.Fatalf("delete #%d: %d %s", i, st, raw)
		}
	}
	if _, _, _, ok := pushRow(t, r, "f1"); ok {
		t.Fatal("fcm row survived DELETE")
	}
}

// Without -fcm-service-account nothing changes for a relay that already runs
// APNs: an fcm row is stored, is never handed to the APNs sender (which would
// answer BadDeviceToken and get the row dropped), and stays registered.
func TestFCMRowsAreStoredButNeverSentWithoutCredentials(t *testing.T) {
	r, srv := newTestRelay(t, testPolicy())
	apns := newFakeAPNs(t)
	sender, err := newAPNsSender(apns.srv.URL, "TEAM123456", "KEY1234567", testAPNsKey(t), apns.srv.Client())
	if err != nil {
		t.Fatal(err)
	}
	r.push = sender // r.fcm stays nil
	const fcmTok = "fID-1:APA91b_only-stored"
	a1Tok := []byte{0xa1, 0x01}
	for _, reg := range [][]byte{pushBody("a1", a1Tok, iosTopic), pushBody("b1", []byte{0xb1, 0x01}, iosTopic), fcmBody("f1", fcmTok, androidTopic)} {
		if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", reg); st != http.StatusNoContent {
			t.Fatalf("register %s: %d %s", reg, st, raw)
		}
	}
	post := func(device, client string) int64 {
		t.Helper()
		st, raw := doJSON(t, srv, "POST", "/v2/rooms/r/events", postEventBody(t, device, client, "application", 0, nil, nil, []byte(client)))
		if st != http.StatusCreated {
			t.Fatalf("post %s: %d %s", client, st, raw)
		}
		r.pushWG.Wait()
		return decodeEventResponse(t, raw).Seq
	}
	post("a1", "m1")
	post("f1", "m2") // a1 is behind and gets its APNs alert as before
	if calls := apns.taken(); len(calls) != 1 || calls[0].token != hex.EncodeToString(a1Tok) {
		t.Fatalf("apns calls after f1's message = %+v, want one alert to a1", calls)
	}
	seq := post("b1", "m3") // a1 and f1 are both behind
	targets, err := r.pushTargets("r", "b1", "application", seq)
	if err != nil {
		t.Fatal(err)
	}
	platforms := map[string]string{}
	for _, tg := range targets {
		platforms[tg.device] = tg.platform
	}
	if len(platforms) != 2 || platforms["a1"] != platformAPNs || platforms["f1"] != platformFCM {
		t.Fatalf("targets = %v, want a1:apns f1:fcm", platforms)
	}
	calls := apns.taken()
	if len(calls) != 1 || calls[0].token != hex.EncodeToString(a1Tok) {
		t.Fatalf("apns calls after b1's message = %+v, want one alert to a1 and nothing for f1", calls)
	}
	for _, c := range calls {
		if strings.Contains(c.token, hex.EncodeToString([]byte(fcmTok))) {
			t.Fatal("an fcm token was sent to APNs")
		}
	}
	if platform, token, _, ok := pushRow(t, r, "f1"); !ok || platform != platformFCM || token != fcmTok {
		t.Fatalf("fcm row after unsent pushes = %q %q %v, want it kept", platform, token, ok)
	}

	// No sender at all: registrations are stored, nothing is sent or dropped.
	r.push = nil
	post("b1", "m4")
	if calls := apns.taken(); len(calls) != 0 {
		t.Fatalf("pushed without any sender: %+v", calls)
	}
	if n := tableCount(t, r, `SELECT COUNT(*) FROM push_devices`); n != 3 {
		t.Fatalf("registrations = %d, want 3", n)
	}
}

func TestFCMDataOnlyWakeUp(t *testing.T) {
	r, srv := newTestRelay(t, testPolicy())
	fake := newFakeFCM(t)
	r.fcm = fake.sender(t) // r.push stays nil: an apns row is stored and not sent
	tokens := map[string]string{"f1": "fID-1:APA91b_one", "f2": "fID-2:APA91b_two"}
	for dev, tok := range tokens {
		if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody(dev, tok, androidTopic)); st != http.StatusNoContent {
			t.Fatalf("register %s: %d %s", dev, st, raw)
		}
	}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", pushBody("a1", []byte{0xa1}, iosTopic)); st != http.StatusNoContent {
		t.Fatalf("register a1: %d %s", st, raw)
	}
	post := func(device, client, kind string, epoch int64) int64 {
		t.Helper()
		st, raw := doJSON(t, srv, "POST", "/v2/rooms/r/events", postEventBody(t, device, client, kind, epoch, nil, nil, []byte(client)))
		if st != http.StatusCreated && st != http.StatusOK {
			t.Fatalf("post %s: %d %s", client, st, raw)
		}
		r.pushWG.Wait()
		return decodeEventResponse(t, raw).Seq
	}
	devicesOf := func(calls []fcmCall) string {
		var out []string
		for _, c := range calls {
			for dev, tok := range tokens {
				if c.token == tok {
					out = append(out, dev)
				}
			}
		}
		return strings.Join(sortStrings(out), ",")
	}

	post("a1", "m1", "application", 0) // founding post: nobody else is in the room
	post("f1", "m2", "application", 0) // only a1 (apns, no sender) is behind
	if calls := fake.taken(); len(calls) != 0 {
		t.Fatalf("fcm sends before any fcm device was behind: %s", devicesOf(calls))
	}
	seq := post("f2", "m3", "application", 0) // f1 is behind; f2 is the sender
	calls := fake.taken()
	if devicesOf(calls) != "f1" || len(calls) != 1 {
		t.Fatalf("woke %q (%d calls), want f1 once", devicesOf(calls), len(calls))
	}
	c := calls[0]
	want := `{"message":{"token":"fID-1:APA91b_one","data":{"room":"r","seq":"` + jsonInt(seq) + `"},"android":{"priority":"HIGH","ttl":"86400s","restricted_package_name":"` + androidTopic + `"}}}`
	if string(c.body) != want {
		t.Fatalf("body = %s, want %s", c.body, want)
	}
	if c.path != "/v1/projects/"+testFCMProject+"/messages:send" || c.auth != "Bearer at-1" || !strings.HasPrefix(c.contentType, "application/json") {
		t.Fatalf("request path=%q auth=%q content-type=%q", c.path, c.auth, c.contentType)
	}
	for _, leak := range []string{"m3", "f2", "a1", "notification", "title", "body"} {
		if strings.Contains(string(c.body), `"`+leak+`"`) {
			t.Fatalf("body carries %q: %s", leak, c.body)
		}
	}
	fake.mu.Lock()
	assertion := fake.assertions[0]
	fake.mu.Unlock()
	verifyFCMAssertion(t, assertion, &testFCMKey(t).PublicKey, fake.srv.URL+"/token")

	// The access token is reused; a replay and a commit do not push.
	post("f1", "m4", "application", 0)
	if calls := fake.taken(); devicesOf(calls) != "f2" || calls[0].auth != "Bearer at-1" {
		t.Fatalf("second wake-up = %q", devicesOf(calls))
	}
	post("f1", "m4", "application", 0)
	post("f1", "m5", "commit", 0)
	if calls := fake.taken(); len(calls) != 0 {
		t.Fatalf("replay/commit pushed %s", devicesOf(calls))
	}
	if n := fake.exchanges(); n != 1 {
		t.Fatalf("token exchanges = %d, want 1 (cached)", n)
	}

	// FCM says f2's token is UNREGISTERED: it is dropped, f1 stays.
	fake.set(func() { fake.reply[tokens["f2"]] = "unregistered" })
	post("a1", "m6", "application", 1)
	if got := devicesOf(fake.taken()); got != "f1,f2" {
		t.Fatalf("woke %q, want f1,f2", got)
	}
	if _, _, _, ok := pushRow(t, r, "f2"); ok {
		t.Fatal("UNREGISTERED token still registered")
	}
	// A 404 without the UNREGISTERED error code (a wrong project id answers
	// like that) and a 400 must not erase a registration.
	for _, how := range []string{"notfound", "invalid"} {
		fake.set(func() { fake.reply[tokens["f1"]] = how })
		post("a1", "m7-"+how, "application", 1)
		if got := devicesOf(fake.taken()); got != "f1" {
			t.Fatalf("%s: woke %q, want f1", how, got)
		}
		if _, _, _, ok := pushRow(t, r, "f1"); !ok {
			t.Fatalf("%s reply dropped the registration", how)
		}
	}
	if n := tableCount(t, r, `SELECT COUNT(*) FROM push_devices`); n != 2 {
		t.Fatalf("registrations = %d, want a1 and f1", n)
	}
}

func TestFCMDropOnlyTheRejectedToken(t *testing.T) {
	r, _ := newTestRelay(t, testPolicy())
	if err := r.savePushDevice(pushRegistration{Device: "f1", FCMToken: "new-token", Topic: androidTopic}, 1); err != nil {
		t.Fatal(err)
	}
	// UNREGISTERED for an older token must not erase the rotation that replaced it.
	if err := r.deletePushDevice("f1", []byte("old-token")); err != nil {
		t.Fatal(err)
	}
	if _, token, _, ok := pushRow(t, r, "f1"); !ok || token != "new-token" {
		t.Fatalf("rotated fcm token was dropped (%q %v)", token, ok)
	}
}

func TestFCMAccessTokenCacheAndRefresh(t *testing.T) {
	fake := newFakeFCM(t)
	s := fake.sender(t)
	now := time.Unix(1_800_000_000, 0)
	s.now = func() time.Time { return now }
	send := func() fcmResult { return s.send(context.Background(), "tok", androidTopic, "r", 7) }
	lastAuth := func() (string, int) {
		calls := fake.taken()
		if len(calls) == 0 {
			return "", 0
		}
		return calls[len(calls)-1].auth, len(calls)
	}

	if res := send(); res.err != nil || res.status != http.StatusOK {
		t.Fatalf("first send: %+v", res)
	}
	if auth, n := lastAuth(); auth != "Bearer at-1" || n != 1 {
		t.Fatalf("first send auth=%q posts=%d", auth, n)
	}
	now = now.Add(54 * time.Minute)
	send()
	if auth, _ := lastAuth(); auth != "Bearer at-1" || fake.exchanges() != 1 {
		t.Fatalf("token re-fetched inside its lifetime: auth=%q exchanges=%d", auth, fake.exchanges())
	}
	now = now.Add(2 * time.Minute) // 56 minutes: past the 55-minute cap
	send()
	if auth, _ := lastAuth(); auth != "Bearer at-2" || fake.exchanges() != 2 {
		t.Fatalf("token not re-fetched after 55 minutes: auth=%q exchanges=%d", auth, fake.exchanges())
	}

	// FCM refuses the cached token: one fresh exchange, one retry, delivered.
	fake.set(func() { fake.rejectAccess["at-2"] = true })
	if res := send(); res.err != nil || res.status != http.StatusOK {
		t.Fatalf("send after a 401: %+v", res)
	}
	if auth, n := lastAuth(); auth != "Bearer at-3" || n != 2 || fake.exchanges() != 3 {
		t.Fatalf("401 retry: auth=%q posts=%d exchanges=%d, want at-3, 2 posts, 3 exchanges", auth, n, fake.exchanges())
	}
	// Every token refused: exactly one retry, then the 401 is reported.
	fake.set(func() { fake.rejectAll = true })
	if res := send(); res.err != nil || res.status != http.StatusUnauthorized || res.code != "UNAUTHENTICATED" {
		t.Fatalf("send with every token refused: %+v", res)
	}
	if _, n := lastAuth(); n != 2 {
		t.Fatalf("posts while refused = %d, want 2 (no retry loop)", n)
	}
	fake.set(func() { fake.rejectAll = false })

	// A shorter expires_in shortens the cache (minus the five-minute skew).
	fake.set(func() { fake.expiresIn = 600 })
	s.invalidate(s.access)
	send()
	before := fake.exchanges()
	now = now.Add(4 * time.Minute)
	send()
	if fake.exchanges() != before {
		t.Fatal("token re-fetched inside a 10-minute expires_in")
	}
	now = now.Add(2 * time.Minute)
	send()
	if fake.exchanges() != before+1 {
		t.Fatal("token kept past expires_in minus skew")
	}
	fake.taken()

	// An expires_in the relay cannot use, and an OAuth refusal, are errors —
	// nothing is posted to FCM and the error carries only the short code.
	fake.set(func() { fake.expiresIn = 200 })
	s.invalidate(s.access)
	if res := send(); res.err == nil || !strings.Contains(res.err.Error(), "expires_in") {
		t.Fatalf("unusable expires_in accepted: %+v", res)
	}
	fake.set(func() { fake.expiresIn = 3600; fake.oauthError = "invalid_grant" })
	res := send()
	if res.err == nil || !strings.Contains(res.err.Error(), "invalid_grant") {
		t.Fatalf("oauth refusal: %+v", res)
	}
	fake.mu.Lock()
	last := fake.assertions[len(fake.assertions)-1]
	fake.mu.Unlock()
	if strings.Contains(res.err.Error(), last) || strings.Contains(res.err.Error(), "Invalid JWT") {
		t.Fatalf("oauth error leaks the assertion or the reply text: %v", res.err)
	}
	if calls := fake.taken(); len(calls) != 0 {
		t.Fatalf("posted to FCM without an access token: %d", len(calls))
	}
}

func TestFCMServiceAccountHandling(t *testing.T) {
	key := testFCMKey(t)
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	keyPEM := string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))
	doc := func(mut func(m map[string]any)) []byte {
		m := map[string]any{
			"type": "service_account", "project_id": testFCMProject, "private_key_id": testFCMKeyID,
			"private_key": keyPEM, "client_email": testFCMEmail, "token_uri": "https://evil.example/token",
		}
		if mut != nil {
			mut(m)
		}
		b, _ := json.Marshal(m)
		return b
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "service-account.json")
	if err := os.WriteFile(path, doc(nil), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, 0o644); err != nil { // explicit: WriteFile's mode is masked by umask
		t.Fatal(err)
	}
	if _, err := loadFCMServiceAccount(path); err == nil || !strings.Contains(err.Error(), "group/world") {
		t.Fatalf("0644 service account accepted: %v", err)
	}
	if err := os.Chmod(path, 0o600); err != nil {
		t.Fatal(err)
	}
	acct, err := loadFCMServiceAccount(path)
	if err != nil || acct.projectID != testFCMProject || acct.clientEmail != testFCMEmail || acct.keyID != testFCMKeyID || !acct.key.Equal(key) {
		t.Fatalf("load: %+v %v", acct, err)
	}
	if _, err := loadFCMServiceAccount(dir); err == nil {
		t.Fatal("a directory was accepted")
	}

	ecKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	ecDER, _ := x509.MarshalPKCS8PrivateKey(ecKey)
	small, err := rsa.GenerateKey(rand.Reader, 1024)
	if err != nil {
		t.Fatal(err)
	}
	smallDER, _ := x509.MarshalPKCS8PrivateKey(small)
	pemOf := func(typ string, b []byte) string { return string(pem.EncodeToMemory(&pem.Block{Type: typ, Bytes: b})) }
	for name, raw := range map[string][]byte{
		"not json":         []byte("nope"),
		"wrong type":       doc(func(m map[string]any) { m["type"] = "authorized_user" }),
		"no project":       doc(func(m map[string]any) { delete(m, "project_id") }),
		"project with /":   doc(func(m map[string]any) { m["project_id"] = "a/../b" }),
		"uppercase":        doc(func(m map[string]any) { m["project_id"] = "Hande" }),
		"no email":         doc(func(m map[string]any) { m["client_email"] = "" }),
		"email no at":      doc(func(m map[string]any) { m["client_email"] = "relay.example" }),
		"no key":           doc(func(m map[string]any) { m["private_key"] = "" }),
		"pkcs1 pem type":   doc(func(m map[string]any) { m["private_key"] = pemOf("RSA PRIVATE KEY", der) }),
		"ec key":           doc(func(m map[string]any) { m["private_key"] = pemOf("PRIVATE KEY", ecDER) }),
		"1024-bit rsa":     doc(func(m map[string]any) { m["private_key"] = pemOf("PRIVATE KEY", smallDER) }),
		"garbage in block": doc(func(m map[string]any) { m["private_key"] = pemOf("PRIVATE KEY", []byte{1, 2, 3}) }),
	} {
		_, err := parseFCMServiceAccount(raw)
		if err == nil {
			t.Fatalf("%s: accepted", name)
		}
		if strings.Contains(err.Error(), "BEGIN") || strings.Contains(err.Error(), keyPEM[40:80]) {
			t.Fatalf("%s: error echoes key material: %v", name, err)
		}
	}

	// The token endpoint and the FCM host must be https; the host takes no path.
	for _, c := range []struct{ tokenURL, apiBase string }{
		{"http://oauth2.googleapis.com/token", fcmDefaultAPIBase},
		{fcmDefaultTokenURL, "http://fcm.googleapis.com"},
		{fcmDefaultTokenURL, "https://fcm.googleapis.com/v1"},
		{fcmDefaultTokenURL + "?x=1", fcmDefaultAPIBase},
		{"https://user@oauth2.googleapis.com/token", fcmDefaultAPIBase},
	} {
		if _, err := newFCMSender(acct, c.tokenURL, c.apiBase, nil); err == nil {
			t.Fatalf("accepted %+v", c)
		}
	}
	if _, err := newFCMSender(&fcmAccount{projectID: testFCMProject}, fcmDefaultTokenURL, fcmDefaultAPIBase, nil); err == nil {
		t.Fatal("incomplete account accepted")
	}
	// The file's own token_uri is ignored: the endpoint is pinned by the caller.
	s, err := newFCMSender(acct, fcmDefaultTokenURL, fcmDefaultAPIBase, nil)
	if err != nil {
		t.Fatal(err)
	}
	if s.tokenURL != "https://oauth2.googleapis.com/token" || s.sendURL != "https://fcm.googleapis.com/v1/projects/"+testFCMProject+"/messages:send" {
		t.Fatalf("urls = %q %q", s.tokenURL, s.sendURL)
	}
}

func TestFCMBodyShape(t *testing.T) {
	got := string(newFCMBody("tok-1", androidTopic, "room-1", 42))
	want := `{"message":{"token":"tok-1","data":{"room":"room-1","seq":"42"},"android":{"priority":"HIGH","ttl":"86400s","restricted_package_name":"` + androidTopic + `"}}}`
	if got != want {
		t.Fatalf("body = %s, want %s", got, want)
	}
}

// A database created before #904 G3 has no platform column: opening it adds
// the column and every existing registration reads as apns.
func TestPushPlatformColumnMigration(t *testing.T) {
	dir := t.TempDir()
	db, err := openStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`ALTER TABLE push_devices DROP COLUMN platform`); err != nil {
		t.Fatalf("recreate the pre-G3 table: %v", err)
	}
	if _, err := db.Exec(`INSERT INTO push_devices (device, token, topic, updated_at) VALUES ('a1', x'aabb', ?, 1)`, iosTopic); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	r, _, _ := newTestRelayAt(t, testPolicy(), dir)
	if platform, token, topic, ok := pushRow(t, r, "a1"); !ok || platform != platformAPNs || hex.EncodeToString([]byte(token)) != "aabb" || topic != iosTopic {
		t.Fatalf("pre-G3 row after migration = %q %x %q %v", platform, token, topic, ok)
	}
	targets, err := r.pushTargets("r", "zz", "welcome", 1)
	if err != nil {
		t.Fatalf("pushTargets on a migrated table: %v", err)
	}
	_ = targets
}

// The actor-wide rules (#571 B) are platform-blind: the sender's own actor
// and an actor that already read are skipped on FCM exactly as on APNs, and
// each row goes only to its own platform's sender.
func TestFCMSkipsSameActorAndReadDevices(t *testing.T) {
	r, srv, st, _, first := newEnforcedRelay(t, testPolicy())
	seedActors(t, srv, st, first) // alice a1,a2 · bob b1 in r; a2 posted seq 2
	apns := newFakeAPNs(t)
	apnsSender, err := newAPNsSender(apns.srv.URL, "TEAM123456", "KEY1234567", testAPNsKey(t), apns.srv.Client())
	if err != nil {
		t.Fatal(err)
	}
	fake := newFakeFCM(t)
	r.push, r.fcm = apnsSender, fake.sender(t)
	a1Tok := []byte{0xa1, 0x01}
	fcmTokens := map[string]string{"a2": "fID-a2:APA91b", "b1": "fID-b1:APA91b"}
	if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", pushBody("a1", a1Tok, iosTopic)); st != http.StatusNoContent {
		t.Fatalf("register a1: %d %s", st, raw)
	}
	for dev, tok := range fcmTokens {
		if st, raw := doJSON(t, srv, "POST", "/v2/push/devices", fcmBody(dev, tok, androidTopic)); st != http.StatusNoContent {
			t.Fatalf("register %s: %d %s", dev, st, raw)
		}
	}
	woken := func() string {
		var out []string
		for _, c := range apns.taken() {
			if c.token == hex.EncodeToString(a1Tok) {
				out = append(out, "a1")
			} else {
				out = append(out, "apns:"+c.token)
			}
		}
		for _, c := range fake.taken() {
			dev := "fcm:" + c.token
			for d, tok := range fcmTokens {
				if c.token == tok {
					dev = d
				}
			}
			out = append(out, dev)
		}
		return strings.Join(sortStrings(out), ",")
	}
	post := func(device, client string) int64 {
		t.Helper()
		st, raw := doJSON(t, srv, "POST", "/v2/rooms/r/events", postEventBody(t, device, client, "application", 1, nil, nil, []byte(client)))
		if st != http.StatusCreated {
			t.Fatalf("post %s: %d %s", client, st, raw)
		}
		r.pushWG.Wait()
		return decodeEventResponse(t, raw).Seq
	}

	// alice writes from a1: bob's Android is woken, alice's own Android a2 is not.
	post("a1", "m2")
	if got := woken(); got != "b1" {
		t.Fatalf("a1's message woke %q, want b1", got)
	}
	// bob writes: alice's iPhone gets the APNs alert, her Android the FCM wake-up.
	seq := post("b1", "m3")
	if got := woken(); got != "a1,a2" {
		t.Fatalf("b1's message woke %q, want a1,a2", got)
	}
	// alice reads up to seq: no alice device is a target for that seq any more.
	if got := postRead(t, srv, "r", "a1", seq); got != seq {
		t.Fatalf("a1 read → %d, want %d", got, seq)
	}
	targets, err := r.pushTargets("r", "b1", "application", seq)
	if err != nil {
		t.Fatal(err)
	}
	if len(targets) != 0 {
		t.Fatalf("targets after alice read seq %d = %v, want none", seq, targets)
	}
	// The next message wakes both of alice's devices again, each on its own platform.
	post("b1", "m4")
	if got := woken(); got != "a1,a2" {
		t.Fatalf("b1's next message woke %q, want a1,a2", got)
	}
}
