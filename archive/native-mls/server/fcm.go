package main

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

// FCM sender (#904 G3): Firebase Cloud Messaging HTTP v1 with a service
// account. Standard library only — no new module dependency.
//
//   - Auth: an RS256 JWT signed with the service account key is exchanged at
//     Google's token endpoint for an access token, cached in memory and
//     re-fetched before it expires or after FCM answers 401.
//   - Message: data-only {room, seq} — the same information as the APNs
//     payload, no plaintext, ciphertext or sender. The app wakes, fetches the
//     event itself and shows its own notification (#271 §7 rule).
//   - A token FCM reports as UNREGISTERED is deleted if still current, like
//     an APNs 410.
//
// The service account file lives outside the repository and must not be
// group/world readable (same rule as -apns-key). Only project_id,
// client_email, private_key_id and private_key are read from it; the token
// endpoint is pinned here, not taken from the file.

const (
	fcmDefaultTokenURL = "https://oauth2.googleapis.com/token"
	fcmDefaultAPIBase  = "https://fcm.googleapis.com"
	fcmScope           = "https://www.googleapis.com/auth/firebase.messaging"
	fcmGrantType       = "urn:ietf:params:oauth:grant-type:jwt-bearer"
	// Google refuses assertions that live longer than one hour.
	fcmAssertionLifetime = time.Hour
	// Access tokens last an hour; refresh a little early and never keep one
	// longer than 55 minutes whatever expires_in says.
	fcmAccessTokenMaxAge = 55 * time.Minute
	fcmAccessTokenSkew   = 5 * time.Minute
	fcmSendTimeout       = 10 * time.Second
	fcmMaxReplyBytes     = 16 << 10
	// A wake-up older than a day is worthless: the app syncs when opened.
	fcmTTL            = 24 * time.Hour
	fcmMinRSABits     = 2048
	fcmMaxProjectID   = 100
	fcmMaxAccountFile = 64 << 10
)

// fcmAccount is what the relay keeps from a service account JSON.
type fcmAccount struct {
	projectID   string
	clientEmail string
	keyID       string
	key         *rsa.PrivateKey
}

// loadFCMServiceAccount reads the JSON Google issues for a service account.
func loadFCMServiceAccount(path string) (*fcmAccount, error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("fcm service account: %w", err)
	}
	if !info.Mode().IsRegular() {
		return nil, errors.New("fcm service account: not a regular file")
	}
	if info.Mode().Perm()&0o077 != 0 {
		return nil, fmt.Errorf("fcm service account: mode %04o is group/world accessible; chmod 600", info.Mode().Perm())
	}
	if info.Size() > fcmMaxAccountFile {
		return nil, errors.New("fcm service account: file too large")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("fcm service account: %w", err)
	}
	return parseFCMServiceAccount(raw)
}

// parseFCMServiceAccount never echoes file content in an error.
func parseFCMServiceAccount(raw []byte) (*fcmAccount, error) {
	var doc struct {
		Type         string `json:"type"`
		ProjectID    string `json:"project_id"`
		PrivateKeyID string `json:"private_key_id"`
		PrivateKey   string `json:"private_key"`
		ClientEmail  string `json:"client_email"`
	}
	if json.Unmarshal(raw, &doc) != nil {
		return nil, errors.New("fcm service account: not a JSON object")
	}
	if doc.Type != "service_account" {
		return nil, errors.New(`fcm service account: "type" must be "service_account"`)
	}
	if !validFCMProjectID(doc.ProjectID) {
		return nil, errors.New("fcm service account: bad or missing project_id")
	}
	if !validFCMClientEmail(doc.ClientEmail) {
		return nil, errors.New("fcm service account: bad or missing client_email")
	}
	block, _ := pem.Decode([]byte(doc.PrivateKey))
	if block == nil || block.Type != "PRIVATE KEY" {
		return nil, errors.New("fcm service account: private_key must be a PEM PRIVATE KEY (PKCS#8)")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("fcm service account: private_key does not parse as PKCS#8")
	}
	key, ok := parsed.(*rsa.PrivateKey)
	if !ok || key.N.BitLen() < fcmMinRSABits {
		return nil, errors.New("fcm service account: expected an RSA key of at least 2048 bits")
	}
	return &fcmAccount{projectID: doc.ProjectID, clientEmail: doc.ClientEmail, keyID: doc.PrivateKeyID, key: key}, nil
}

// validFCMProjectID: lowercase letters, digits and '-', plus ':' and '.' for
// legacy domain-scoped ids. It goes into the request path.
func validFCMProjectID(s string) bool {
	if s == "" || len(s) > fcmMaxProjectID {
		return false
	}
	for _, r := range s {
		if (r < 'a' || r > 'z') && (r < '0' || r > '9') && r != '-' && r != ':' && r != '.' {
			return false
		}
	}
	return true
}

func validFCMClientEmail(s string) bool {
	if len(s) < 3 || len(s) > 320 || strings.Count(s, "@") != 1 || strings.HasPrefix(s, "@") || strings.HasSuffix(s, "@") {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < 0x21 || s[i] > 0x7e {
			return false
		}
	}
	return true
}

type fcmSender struct {
	client   *http.Client
	tokenURL string
	sendURL  string
	acct     *fcmAccount
	now      func() time.Time

	mu      sync.Mutex
	access  string
	expires time.Time
}

func validFCMURL(raw string, pathAllowed bool) error {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.RawQuery != "" || u.Fragment != "" || u.User != nil {
		return fmt.Errorf("fcm url %q: want https://host[:port]", raw)
	}
	if !pathAllowed && u.Path != "" && u.Path != "/" {
		return fmt.Errorf("fcm url %q: want https://host[:port] without a path", raw)
	}
	return nil
}

// newFCMSender: tokenURL is both where the assertion is posted and its "aud"
// claim; apiBase is the FCM host. Production passes the two defaults; tests
// pass a fake server.
func newFCMSender(acct *fcmAccount, tokenURL, apiBase string, client *http.Client) (*fcmSender, error) {
	if acct == nil || acct.key == nil || !validFCMProjectID(acct.projectID) || !validFCMClientEmail(acct.clientEmail) {
		return nil, errors.New("fcm: incomplete service account")
	}
	if err := validFCMURL(tokenURL, true); err != nil {
		return nil, err
	}
	if err := validFCMURL(apiBase, false); err != nil {
		return nil, err
	}
	if client == nil {
		client = &http.Client{
			Timeout: fcmSendTimeout,
			Transport: &http.Transport{
				ForceAttemptHTTP2:   true,
				TLSHandshakeTimeout: fcmSendTimeout,
				MaxIdleConns:        4,
				IdleConnTimeout:     5 * time.Minute,
			},
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		}
	}
	return &fcmSender{
		client:   client,
		tokenURL: tokenURL,
		sendURL:  strings.TrimSuffix(apiBase, "/") + "/v1/projects/" + url.PathEscape(acct.projectID) + "/messages:send",
		acct:     acct,
		now:      time.Now,
	}, nil
}

func fcmB64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }

// assertion mints the RS256 JWT Google exchanges for an access token.
func (f *fcmSender) assertion(now time.Time) (string, error) {
	head := map[string]string{"alg": "RS256", "typ": "JWT"}
	if f.acct.keyID != "" {
		head["kid"] = f.acct.keyID
	}
	header, _ := json.Marshal(head)
	claims, _ := json.Marshal(map[string]any{
		"iss":   f.acct.clientEmail,
		"scope": fcmScope,
		"aud":   f.tokenURL,
		"iat":   now.Unix(),
		"exp":   now.Add(fcmAssertionLifetime).Unix(),
	})
	signing := fcmB64(header) + "." + fcmB64(claims)
	digest := sha256.Sum256([]byte(signing))
	sig, err := rsa.SignPKCS1v15(rand.Reader, f.acct.key, crypto.SHA256, digest[:])
	if err != nil {
		return "", err
	}
	return signing + "." + fcmB64(sig), nil
}

// accessToken returns the cached OAuth access token, fetching a new one when
// there is none, it is about to expire, or a 401 invalidated it. The mutex is
// held across the exchange so concurrent sends share one request.
func (f *fcmSender) accessToken(ctx context.Context) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	now := f.now()
	if f.access != "" && now.Before(f.expires) {
		return f.access, nil
	}
	jwt, err := f.assertion(now)
	if err != nil {
		return "", err
	}
	form := url.Values{"grant_type": {fcmGrantType}, "assertion": {jwt}}
	ctx, cancel := context.WithTimeout(ctx, fcmSendTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.tokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("content-type", "application/x-www-form-urlencoded")
	resp, err := f.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("fcm oauth: %w", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, fcmMaxReplyBytes))
	var reply struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int64  `json:"expires_in"`
		Error       string `json:"error"`
	}
	_ = json.Unmarshal(body, &reply)
	if resp.StatusCode != http.StatusOK || reply.AccessToken == "" {
		// Only the short OAuth error code — never the reply body or the assertion.
		return "", fmt.Errorf("fcm oauth: status=%d error=%s", resp.StatusCode, fcmSafeCode(reply.Error))
	}
	life := fcmAccessTokenMaxAge
	if d := time.Duration(reply.ExpiresIn)*time.Second - fcmAccessTokenSkew; d < life {
		life = d
	}
	if life <= 0 {
		return "", fmt.Errorf("fcm oauth: unusable expires_in=%d", reply.ExpiresIn)
	}
	f.access, f.expires = reply.AccessToken, now.Add(life)
	return f.access, nil
}

// invalidate forgets the cached access token, but only if it is still the
// one that was refused — a parallel send may already have replaced it.
func (f *fcmSender) invalidate(refused string) {
	f.mu.Lock()
	if f.access == refused {
		f.access = ""
	}
	f.mu.Unlock()
}

// fcmSafeCode keeps a server-supplied code loggable: short, [A-Za-z0-9_] only.
func fcmSafeCode(s string) string {
	if s == "" {
		return "-"
	}
	if len(s) > 64 {
		s = s[:64]
	}
	for _, r := range s {
		if (r < 'a' || r > 'z') && (r < 'A' || r > 'Z') && (r < '0' || r > '9') && r != '_' {
			return "unprintable"
		}
	}
	return s
}

// fcmResult is one delivery attempt: HTTP status and FCM's error code — the
// FcmError errorCode when the reply carries one, else the google.rpc status
// (empty on 200). err is a transport or OAuth failure (no status).
type fcmResult struct {
	status int
	code   string
	err    error
}

// gone reports whether FCM says the token will never work again. Only the
// explicit UNREGISTERED error code counts: a bare 404 can also mean a wrong
// project id, and that must not erase every registration.
func (r fcmResult) gone() bool { return r.code == "UNREGISTERED" }

// fcmEnvelope is the HTTP v1 request body, keys in this exact order:
// {"message":{"token":"…","data":{"room":"<room>","seq":"N"},"android":{"priority":"HIGH","ttl":"86400s","restricted_package_name":"<application id>"}}}
type fcmEnvelope struct {
	Message fcmMessage `json:"message"`
}

type fcmMessage struct {
	Token   string     `json:"token"`
	Data    fcmData    `json:"data"`
	Android fcmAndroid `json:"android"`
}

// fcmData: FCM data values are strings, so seq travels as a decimal string.
type fcmData struct {
	Room string `json:"room"`
	Seq  string `json:"seq"`
}

type fcmAndroid struct {
	Priority              string `json:"priority"`
	TTL                   string `json:"ttl"`
	RestrictedPackageName string `json:"restricted_package_name"`
}

func newFCMBody(token, pkg, room string, seq int64) []byte {
	b, _ := json.Marshal(fcmEnvelope{Message: fcmMessage{
		Token:   token,
		Data:    fcmData{Room: room, Seq: strconv.FormatInt(seq, 10)},
		Android: fcmAndroid{Priority: "HIGH", TTL: strconv.FormatInt(int64(fcmTTL/time.Second), 10) + "s", RestrictedPackageName: pkg},
	}})
	return b
}

// send posts one data-only message. A 401 means the access token was refused:
// it is dropped and the send retried once with a fresh one.
func (f *fcmSender) send(ctx context.Context, token, pkg, room string, seq int64) fcmResult {
	body := newFCMBody(token, pkg, room, seq)
	var res fcmResult
	for attempt := 0; attempt < 2; attempt++ {
		access, err := f.accessToken(ctx)
		if err != nil {
			return fcmResult{err: err}
		}
		res = f.post(ctx, access, body)
		if res.err != nil || res.status != http.StatusUnauthorized || res.code == "THIRD_PARTY_AUTH_ERROR" {
			return res
		}
		f.invalidate(access)
	}
	return res
}

func (f *fcmSender) post(ctx context.Context, access string, body []byte) fcmResult {
	ctx, cancel := context.WithTimeout(ctx, fcmSendTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.sendURL, bytes.NewReader(body))
	if err != nil {
		return fcmResult{err: err}
	}
	req.Header.Set("authorization", "Bearer "+access)
	req.Header.Set("content-type", "application/json; charset=utf-8")
	resp, err := f.client.Do(req)
	if err != nil {
		return fcmResult{err: err}
	}
	defer resp.Body.Close()
	res := fcmResult{status: resp.StatusCode}
	if resp.StatusCode == http.StatusOK {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, fcmMaxReplyBytes))
		return res
	}
	var reply struct {
		Error struct {
			Status  string `json:"status"`
			Details []struct {
				Type      string `json:"@type"`
				ErrorCode string `json:"errorCode"`
			} `json:"details"`
		} `json:"error"`
	}
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, fcmMaxReplyBytes))
	if json.Unmarshal(raw, &reply) == nil {
		res.code = reply.Error.Status
		for _, d := range reply.Error.Details {
			if strings.HasSuffix(d.Type, "google.firebase.fcm.v1.FcmError") && d.ErrorCode != "" {
				res.code = d.ErrorCode
				break
			}
		}
	}
	res.code = fcmSafeCode(res.code)
	return res
}
