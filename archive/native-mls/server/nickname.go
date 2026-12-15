// Person nicknames set from inside the app (nickname v1, #1077).
// Until now every client drew people from a fixed table (web peopleNames,
// iOS Strings.peopleNames, Android AgentActors) and anyone missing from it
// showed as the raw actor id. The relay now keeps one row per actor:
//
//   - PUT /v2/me/nickname {"device","nickname"}
//     200 {"actor","nickname","updated_at"}; "nickname":"" clears it (the
//     clients fall back to their built-in table, then the actor id).
//   - GET /v2/nicknames?device=<id>
//     200 {"nicknames":{<actor>:<nickname>…},"updated_at":<unix>}; cleared
//     and never-set actors are absent, updated_at is the latest change (0
//     when nothing was ever stored).
//
// Authentication and actor resolution follow room-order v1 (#715): the JWT is
// verified, the device identifier checked, bindDevice requires a policy-active
// device whose subject is the JWT subject, and the actor written is the
// device-policy chain record of that device (policyActor) — never the body or
// the device id prefix, so nobody can rename another person. The last write
// wins (one field, no revision). The list is family-wide: everyone on this
// relay already sees the others' actors in device ids, and a nickname stays
// after its actor's devices are revoked so old messages keep their name.
// v1 clients use it for people only; agent and service actors keep their
// fixed names even if one of their devices stores a value here. With
// -actor-owners (v1.1, actor_owners.go) an owned actor (a bot) cannot write
// its own nickname, its owner writes it through PUT
// /v2/actors/{actor}/nickname, and the GET lists "owners" so clients name
// those bots from the relay too. Every row records who wrote it (set_by).
// Relay metadata
// only — the sender of a message is still the MLS credential, a nickname only
// changes the label. An older relay answers 404 and clients keep the table.
package main

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	nicknamePath  = mePath + "/nickname"
	nicknamesPath = "/v2/nicknames"
	// maxNicknameRunes bounds a nickname in code points (#1077) — 20 is
	// enough for a name plus a few emoji (`쩡이🍎` is 3).
	maxNicknameRunes = 20
)

// nicknamePut is the PUT body. Nickname is a pointer so a body without it is
// refused instead of meaning "clear".
type nicknamePut struct {
	Device   string  `json:"device"`
	Nickname *string `json:"nickname"`
}

// nicknameEntry is the PUT answer.
type nicknameEntry struct {
	Actor     string `json:"actor"`
	Nickname  string `json:"nickname"`
	UpdatedAt int64  `json:"updated_at"`
}

// nicknameList is the GET answer; Nicknames is never null on the wire.
// Owners (v1.1, actor_owners.go) is present only with a readable
// -actor-owners file: bot actor -> owner actor.
type nicknameList struct {
	Nicknames map[string]string `json:"nicknames"`
	UpdatedAt int64             `json:"updated_at"`
	Owners    map[string]string `json:"owners,omitempty"`
}

// nicknameRuneForbidden is the character rule shared with the clients:
// C0/C1 controls, the bidirectional controls of the FILE-V2 saved-name rule,
// the line and paragraph separators, and invisible characters that would let
// two names look the same (zero width space, word joiner, BOM). ZWJ/ZWNJ and
// variation selectors stay allowed — emoji sequences need them.
func nicknameRuneForbidden(r rune) bool {
	switch {
	case r < 0x20, r >= 0x7f && r <= 0x9f:
		return true
	case r == 0x061c, r == 0x200e, r == 0x200f, r >= 0x202a && r <= 0x202e, r >= 0x2066 && r <= 0x2069:
		return true
	case r == 0x2028, r == 0x2029, r == 0x200b, r == 0x2060, r == 0xfeff:
		return true
	}
	return false
}

// nicknameProblem is "" for a valid non-empty nickname, otherwise the reason
// sent back as the 400 detail: trimmed (no leading or trailing Unicode white
// space), 1..maxNicknameRunes code points, no forbidden character, and at
// least one visible character (letter, number, symbol or punctuation — a name
// of only marks or variation selectors would show as nothing).
func nicknameProblem(name string) string {
	if !utf8.ValidString(name) {
		return "not valid UTF-8"
	}
	if strings.TrimSpace(name) != name {
		return "leading or trailing space"
	}
	count, visible := 0, false
	for _, r := range name {
		count++
		if nicknameRuneForbidden(r) {
			return fmt.Sprintf("forbidden character U+%04X", r)
		}
		if unicode.In(r, unicode.L, unicode.N, unicode.S, unicode.P) {
			visible = true
		}
	}
	switch {
	case count > maxNicknameRunes:
		return fmt.Sprintf("longer than %d characters", maxNicknameRunes)
	case !visible:
		return "no visible character"
	}
	return ""
}

// handlePutNickname stores (or clears) the caller actor's nickname.
func (s *relay) handlePutNickname(w http.ResponseWriter, req *http.Request) {
	noStore(w)
	c, ok := s.authenticate(w, req)
	if !ok {
		return
	}
	body, ok := s.readBody(w, req)
	if !ok {
		return
	}
	var put nicknamePut
	if err := strictJSON(body, &put); err != nil {
		s.failJSON(w, err)
		return
	}
	switch {
	case put.Device == "":
		s.fail(w, http.StatusBadRequest, apiError{Error: "device_required"})
		return
	case !validIdentifier(put.Device):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_identifier", Detail: "device"})
		return
	case put.Nickname == nil:
		s.fail(w, http.StatusBadRequest, apiError{Error: "nickname_required"})
		return
	}
	if *put.Nickname != "" {
		if problem := nicknameProblem(*put.Nickname); problem != "" {
			s.fail(w, http.StatusBadRequest, apiError{Error: "bad_nickname", Detail: problem})
			return
		}
	}
	if !s.bindDevice(w, c, put.Device) {
		return
	}
	entry, err := s.writeNickname(put.Device, *put.Nickname)
	if err != nil {
		s.failNicknameRow(w, "put", put.Device, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

// handleGetNicknames answers every stored nickname on this relay.
func (s *relay) handleGetNicknames(w http.ResponseWriter, req *http.Request) {
	noStore(w)
	c, ok := s.authenticate(w, req)
	if !ok {
		return
	}
	device := req.URL.Query().Get("device")
	switch {
	case device == "":
		s.fail(w, http.StatusBadRequest, apiError{Error: "device_required"})
		return
	case !validIdentifier(device):
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_identifier", Detail: "device"})
		return
	}
	if !s.bindDevice(w, c, device) {
		return
	}
	list, err := s.readNicknames(device)
	if err != nil {
		s.failActorRow(w, "nickname", "get", device, err)
		return
	}
	writeJSON(w, http.StatusOK, list)
}

// writeNickname upserts the caller actor's own row. With -actor-owners an
// owned actor is refused (owned_actor); an unreadable owners file does not
// block people — a bot value written meanwhile is stored with set_by = the
// bot and never listed once the file names its owner.
func (s *relay) writeNickname(device, nickname string) (nicknameEntry, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	actor, err := s.policyActor(device)
	if err != nil {
		return nicknameEntry{}, err
	}
	if s.owners != nil {
		if owners, err := s.owners.snapshot(); err == nil {
			if _, owned := owners[actor]; owned {
				return nicknameEntry{}, ownedActor{Actor: actor}
			}
		}
	}
	return s.upsertNickname(actor, nickname, actor)
}

// upsertNickname writes actor's row (caller holds s.mu). A clear keeps the
// row with an empty nickname so the list's updated_at still moves on.
func (s *relay) upsertNickname(actor, nickname, setBy string) (nicknameEntry, error) {
	entry := nicknameEntry{Actor: actor, Nickname: nickname, UpdatedAt: time.Now().Unix()}
	if _, err := s.db.Exec(`INSERT INTO actor_nickname (actor, nickname, updated_at, set_by) VALUES (?, ?, ?, ?)
		ON CONFLICT(actor) DO UPDATE SET nickname = excluded.nickname, updated_at = excluded.updated_at, set_by = excluded.set_by`,
		entry.Actor, entry.Nickname, entry.UpdatedAt, setBy); err != nil {
		return nicknameEntry{}, err
	}
	return entry, nil
}

// readNicknames lists the stored nicknames. The device's chain record is
// checked again under the lock (a revoke between bindDevice and here is
// device_not_allowed), like readRoomOrder.
func (s *relay) readNicknames(device string) (nicknameList, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.policyActor(device); err != nil {
		return nicknameList{}, err
	}
	// v1.1: an owned actor's nickname is listed only when its current owner
	// wrote it. An unreadable owners file (logged by snapshot) leaves
	// "owners" out, so clients keep their fixed bot names.
	var owners map[string]string
	if s.owners != nil {
		owners, _ = s.owners.snapshot()
	}
	rows, err := s.db.Query(`SELECT actor, nickname, updated_at, set_by FROM actor_nickname`)
	if err != nil {
		return nicknameList{}, err
	}
	defer rows.Close()
	list := nicknameList{Nicknames: map[string]string{}, Owners: owners}
	for rows.Next() {
		var actor, nickname, setBy string
		var updatedAt int64
		if err := rows.Scan(&actor, &nickname, &updatedAt, &setBy); err != nil {
			return nicknameList{}, err
		}
		if updatedAt > list.UpdatedAt {
			list.UpdatedAt = updatedAt
		}
		if owner, owned := owners[actor]; owned && setBy != owner {
			continue
		}
		if nickname != "" {
			list.Nicknames[actor] = nickname
		}
	}
	if err := rows.Err(); err != nil {
		return nicknameList{}, errors.Join(errors.New("read actor_nickname"), err)
	}
	return list, nil
}
