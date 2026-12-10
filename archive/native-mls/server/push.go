package main

import (
	"context"
	"database/sql"
	"log"
	"net/http"
	"strings"
	"time"
)

// Push registration and delivery (#275 L2 ②, CONTRACTS §2.3).
//
//   - POST   /v2/push/devices {device, apns_token(base64), topic} → 204, idempotent;
//     a new token for the same device replaces the old one (token rotation).
//     An Android device sends {device, fcm_token(string), topic} instead (#904
//     G3): exactly one of the two tokens, topic = the application id. The row
//     remembers its platform; a body without fcm_token is handled exactly as
//     before.
//   - DELETE /v2/push/devices?device= → 204 (also when nothing was registered).
//   - After an application or welcome event commits, member devices whose cursor
//     is behind the new seq (sender excluded) get one APNs alert, sent outside
//     the events transaction and outside s.mu. An application event also skips
//     the sender's other devices (same actor) and devices whose actor already
//     read past it (mls_read, #571 B) or muted the room (mls_mute, mute.go);
//     a welcome does not — it is how a new
//     device of the same person gets invited. Failures are logged only; a token
//     Apple reports as gone (410, BadDeviceToken) is deleted if still current.
//
// Commit events do not push: an alert push must show a notification, and a
// roster change is not a new message. The payload carries no plaintext,
// ciphertext or sender — the device fetches the event itself.
//
// Delivery is per platform: an apns row goes to the APNs sender (-apns-key),
// an fcm row to the FCM sender (-fcm-service-account, fcm.go). A platform
// whose sender is not configured is stored but never sent, and never handed
// to the other platform's sender.

const (
	maxAPNsTokenBytes = 100 // Apple device tokens are 32 bytes today; leave headroom, refuse junk
	// FCM registration tokens are opaque strings with no documented fixed
	// length (a few hundred characters today); leave headroom, refuse junk.
	maxFCMTokenLen = 4096
	maxTopicLen    = 155

	platformAPNs = "apns"
	platformFCM  = "fcm"
)

type pushRegistration struct {
	Device    string `json:"device"`
	APNsToken []byte `json:"apns_token"` // standard base64 on the wire (encoding/json)
	FCMToken  string `json:"fcm_token"`  // #904 G3: FCM registration token, as issued
	Topic     string `json:"topic"`
}

// platform: fcm when the body carried fcm_token, otherwise apns (the only
// shape before #904 G3).
func (r pushRegistration) platform() string {
	if r.FCMToken != "" {
		return platformFCM
	}
	return platformAPNs
}

// token is the stored form: APNs bytes as sent, or the FCM token's bytes.
func (r pushRegistration) token() []byte {
	if r.FCMToken != "" {
		return []byte(r.FCMToken)
	}
	return r.APNsToken
}

// validTopic: an iOS bundle id (reverse DNS) — letters, digits, '-' and '.',
// no empty labels. Bundle ids are not identifiers (validIdentifier refuses '.').
func validTopic(s string) bool { return validDottedTopic(s, '-') }

// validPackageTopic: an Android application id — letters, digits, '_' and
// '.', no empty labels ('-' is not legal in a package name, '_' is).
func validPackageTopic(s string) bool { return validDottedTopic(s, '_') }

func validDottedTopic(s string, extra rune) bool {
	if s == "" || len(s) > maxTopicLen || strings.HasPrefix(s, ".") || strings.HasSuffix(s, ".") || strings.Contains(s, "..") {
		return false
	}
	for _, r := range s {
		if (r < 'a' || r > 'z') && (r < 'A' || r > 'Z') && (r < '0' || r > '9') && r != extra && r != '.' {
			return false
		}
	}
	return true
}

// validFCMToken: non-empty, bounded, visible ASCII only. Google documents no
// alphabet or length for registration tokens ("do not truncate the token or
// add additional characters"), so this refuses only what can never be one:
// whitespace, control bytes and non-ASCII.
func validFCMToken(s string) bool {
	if s == "" || len(s) > maxFCMTokenLen {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < 0x21 || s[i] > 0x7e {
			return false
		}
	}
	return true
}

func (s *relay) handleRegisterPush(w http.ResponseWriter, req *http.Request) {
	c, ok := s.authenticate(w, req)
	if !ok {
		return
	}
	body, ok := s.readBody(w, req)
	if !ok {
		return
	}
	var reg pushRegistration
	if err := strictJSON(body, &reg); err != nil {
		s.failJSON(w, err)
		return
	}
	switch {
	case !validIdentifier(reg.Device):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_identifier", Detail: "device"})
		return
	case reg.FCMToken != "" && len(reg.APNsToken) != 0:
		s.fail(w, http.StatusBadRequest, apiError{Error: "push_token_conflict", Detail: "apns_token and fcm_token"})
		return
	case reg.FCMToken != "" && !validFCMToken(reg.FCMToken):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_fcm_token"})
		return
	case reg.FCMToken == "" && (len(reg.APNsToken) == 0 || len(reg.APNsToken) > maxAPNsTokenBytes):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_apns_token"})
		return
	case reg.FCMToken == "" && !validTopic(reg.Topic), reg.FCMToken != "" && !validPackageTopic(reg.Topic):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_topic"})
		return
	case len(s.pushTopics) > 0 && !s.pushTopics[reg.Topic]:
		s.fail(w, http.StatusBadRequest, apiError{Error: "topic_not_allowed"})
		return
	}
	if !s.bindDevice(w, c, reg.Device) {
		return
	}
	if err := s.savePushDevice(reg, time.Now().Unix()); err != nil {
		log.Printf("push register device=%s: %v", reg.Device, err)
		s.fail(w, http.StatusInternalServerError, apiError{Error: "internal"})
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *relay) handleUnregisterPush(w http.ResponseWriter, req *http.Request) {
	c, ok := s.authenticate(w, req)
	if !ok {
		return
	}
	device := req.URL.Query().Get("device")
	if device == "" {
		s.fail(w, http.StatusBadRequest, apiError{Error: "device_required"})
		return
	}
	if !validIdentifier(device) {
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_identifier", Detail: "device"})
		return
	}
	if !s.bindDevice(w, c, device) {
		return
	}
	if err := s.deletePushDevice(device, nil); err != nil {
		log.Printf("push unregister device=%s: %v", device, err)
		s.fail(w, http.StatusInternalServerError, apiError{Error: "internal"})
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *relay) savePushDevice(reg pushRegistration, now int64) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, err := s.db.Exec(`INSERT INTO push_devices (device, token, topic, updated_at, platform) VALUES (?, ?, ?, ?, ?)
ON CONFLICT(device) DO UPDATE SET token = excluded.token, topic = excluded.topic, updated_at = excluded.updated_at,
	platform = excluded.platform`,
		reg.Device, reg.token(), reg.Topic, now, reg.platform())
	return err
}

// deletePushDevice removes the registration; with onlyToken set it removes it
// only while that token is still current, so a token Apple or FCM rejected
// cannot erase a rotation that landed in between.
func (s *relay) deletePushDevice(device string, onlyToken []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	var err error
	if onlyToken == nil {
		_, err = s.db.Exec(`DELETE FROM push_devices WHERE device = ?`, device)
	} else {
		_, err = s.db.Exec(`DELETE FROM push_devices WHERE device = ? AND token = ?`, device, onlyToken)
	}
	return err
}

type pushTarget struct {
	device   string
	token    []byte
	topic    string
	platform string
}

// pushTargets: registered devices of the room, sender excluded, that are a
// tracked member or hold a cursor not removed by a commit, and whose cursor
// is behind seq (no cursor row counts as 0). For an application event the
// selection is actor-wide (#571 B): a device of the sender's own actor is
// skipped (a message typed on the PC must not ring the same person's phone),
// and so is a device whose actor's read position (mls_read) is already at or
// past seq, or whose actor muted the room (mls_mute, mute.go). All three need
// the room's member rows; a room seeded before membership
// tracking has none and stays device-scoped. A welcome keeps the device-scoped
// rule: the target may well be the same actor's new device.
func (s *relay) pushTargets(room, sender, kind string, seq int64) ([]pushTarget, error) {
	actorScoped := 0
	if kind == "application" {
		actorScoped = 1
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	rows, err := s.db.Query(`
SELECT p.device, p.token, p.topic, p.platform FROM push_devices p
WHERE p.device <> ?2
  AND (EXISTS (SELECT 1 FROM mls_members m WHERE m.room = ?1 AND m.device = p.device)
       OR EXISTS (SELECT 1 FROM mls_cursors c WHERE c.room = ?1 AND c.device = p.device AND c.removed_at IS NULL))
  AND COALESCE((SELECT c.seq FROM mls_cursors c WHERE c.room = ?1 AND c.device = p.device), 0) < ?3
  AND (?4 = 0 OR NOT EXISTS (SELECT 1 FROM mls_members tm JOIN mls_members sm ON sm.room = tm.room AND sm.actor = tm.actor
                             WHERE tm.room = ?1 AND tm.device = p.device AND sm.device = ?2))
  AND (?4 = 0 OR COALESCE((SELECT r.seq FROM mls_read r JOIN mls_members tm ON tm.room = r.room AND tm.actor = r.actor
                           WHERE r.room = ?1 AND tm.device = p.device), 0) < ?3)
  AND (?4 = 0 OR NOT EXISTS (SELECT 1 FROM mls_mute u JOIN mls_members tm ON tm.room = u.room AND tm.actor = u.actor
                             WHERE u.room = ?1 AND tm.device = p.device))
ORDER BY p.device`, room, sender, seq, actorScoped)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []pushTarget
	for rows.Next() {
		var t pushTarget
		if err := rows.Scan(&t.device, &t.token, &t.topic, &t.platform); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// notifyEvent runs after a new (non-duplicate) event committed. It never
// blocks the POST: the caller starts it in a goroutine tracked by pushWG.
// A status-v1 event (`status-<uuid>` client_id, status.go) is stored but not
// pushed — it is a transient progress line replaced every few seconds (#560).
func (s *relay) notifyEvent(room, sender, kind, clientID string, seq int64) {
	if (s.push == nil && s.fcm == nil) || (kind != "application" && kind != "welcome") {
		return
	}
	if kind == "application" && isStatusClientID(clientID) {
		return
	}
	s.pushWG.Add(1)
	go func() {
		defer s.pushWG.Done()
		targets, err := s.pushTargets(room, sender, kind, seq)
		if err != nil {
			log.Printf("push room=%s seq=%d: targets: %v", room, seq, err)
			return
		}
		var payload []byte
		if s.push != nil {
			payload = newPushPayload(room, seq)
		}
		for _, t := range targets {
			switch t.platform {
			case platformAPNs:
				s.sendAPNs(room, seq, t, payload)
			case platformFCM:
				s.sendFCM(room, seq, t)
			default:
				log.Printf("push room=%s seq=%d device=%s: unknown platform %q; not sent", room, seq, t.device, t.platform)
			}
		}
	}()
}

// sendAPNs delivers one alert; without -apns-key the row is left alone.
func (s *relay) sendAPNs(room string, seq int64, t pushTarget, payload []byte) {
	if s.push == nil {
		return
	}
	res := s.push.send(context.Background(), t.token, t.topic, payload)
	switch {
	case res.err != nil:
		log.Printf("apns room=%s seq=%d device=%s: %v", room, seq, t.device, res.err)
	case res.status == http.StatusOK:
	case res.gone():
		log.Printf("apns room=%s seq=%d device=%s: status=%d reason=%s; dropping token", room, seq, t.device, res.status, res.reason)
		if err := s.deletePushDevice(t.device, t.token); err != nil && err != sql.ErrNoRows {
			log.Printf("apns device=%s: drop token: %v", t.device, err)
		}
	default:
		log.Printf("apns room=%s seq=%d device=%s: status=%d reason=%s", room, seq, t.device, res.status, res.reason)
	}
}

// sendFCM delivers one data-only wake-up; without -fcm-service-account the
// row is left alone (stored, never sent, never dropped).
func (s *relay) sendFCM(room string, seq int64, t pushTarget) {
	if s.fcm == nil {
		return
	}
	res := s.fcm.send(context.Background(), string(t.token), t.topic, room, seq)
	switch {
	case res.err != nil:
		log.Printf("fcm room=%s seq=%d device=%s: %v", room, seq, t.device, res.err)
	case res.status == http.StatusOK:
	case res.gone():
		log.Printf("fcm room=%s seq=%d device=%s: status=%d code=%s; dropping token", room, seq, t.device, res.status, res.code)
		if err := s.deletePushDevice(t.device, t.token); err != nil && err != sql.ErrNoRows {
			log.Printf("fcm device=%s: drop token: %v", t.device, err)
		}
	default:
		log.Printf("fcm room=%s seq=%d device=%s: status=%d code=%s", room, seq, t.device, res.status, res.code)
	}
}
