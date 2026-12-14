// Bot owners for nickname v1.1 (#1077, owner requirement 2026-12-15: "a
// bot's nickname is changed by the bot's owner").
//
// The device-policy chain cannot answer "who owns this bot": every bot device
// is enrolled out-of-band by the operator and carries no approved_by, and the
// bot's own --owner-actor is local bot configuration the relay never sees. So
// ownership is an operator file, the same trust path as enrolling the bot
// device after its fingerprint check (-actor-owners):
//
//	{"version": 1, "owners": {"<bot actor>": "<owner actor>", …}}
//
// Rules, all enforced when the file is read (a bad file is refused whole):
// actor ids on both sides, an actor never owns itself, and an owner is never
// itself owned (no chains). The relay re-reads the file whenever its size or
// modification time changes, so the operator edits it in place (write a temp
// file + rename) without a restart.
//
// With the file configured:
//
//   - PUT /v2/actors/{actor}/nickname {"device","nickname"} — only a device
//     whose chain actor is owners[actor] may write; anyone else (and every
//     actor that is not in the file) gets 403 not_owner. Same character rule
//     and answer shape as PUT /v2/me/nickname; "" clears.
//   - PUT /v2/me/nickname from a device of an owned actor is 403 owned_actor:
//     a bot never names itself.
//   - GET /v2/nicknames adds "owners" and lists an owned actor's nickname only
//     when its current owner wrote it (actor_nickname.set_by). A value the bot
//     wrote about itself before it was listed, or one a previous owner wrote,
//     stays stored but is not shown.
//
// Clients take a relay nickname as an agent's or service bot's name only for
// actors listed in "owners" — a v1 relay (no "owners") cannot tell who wrote a
// bot's value, so there they keep the fixed names.
//
// An unreadable or invalid file fails closed for the owner route (500
// actor_owners_unavailable, logged) and the GET then omits "owners" (clients
// fall back to their fixed bot names); people's own nicknames keep working.
// Without -actor-owners the owner route does not exist (404).
package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"sync"
	"time"
)

const (
	// actorNicknamePattern is the owner route; {actor} is the bot actor.
	actorNicknamePattern = "PUT /v2/actors/{actor}/nickname"
	// maxActorOwnersBytes bounds the operator file (a family relay lists a few
	// dozen bots).
	maxActorOwnersBytes = 64 << 10
	actorOwnersVersion  = 1
)

// actorOwnersWire is the operator file.
type actorOwnersWire struct {
	Version int               `json:"version"`
	Owners  map[string]string `json:"owners"`
}

// actorOwners is the -actor-owners file, cached by (size, mtime). It has its
// own mutex: it may be taken while s.mu is held, never the other way round.
type actorOwners struct {
	path string

	mu     sync.Mutex
	loaded bool
	size   int64
	mod    time.Time
	owners map[string]string
	err    error
}

func newActorOwners(path string) *actorOwners { return &actorOwners{path: path} }

// ownedActor: a device of an owned actor tried to name itself.
type ownedActor struct{ Actor string }

func (e ownedActor) Error() string {
	return fmt.Sprintf("actor %s has an owner; only the owner sets its nickname", e.Actor)
}

// notOwner: the caller's actor is not the owner of target.
type notOwner struct{ Actor, Target string }

func (e notOwner) Error() string {
	return fmt.Sprintf("actor %s is not the owner of %s", e.Actor, e.Target)
}

// ownersUnavailable: the operator file is configured but unreadable or invalid.
type ownersUnavailable struct{ err error }

func (e ownersUnavailable) Error() string { return "actor owners file: " + e.err.Error() }
func (e ownersUnavailable) Unwrap() error { return e.err }

// parseActorOwners validates the operator file. The returned map is never nil.
func parseActorOwners(raw []byte) (map[string]string, error) {
	if len(raw) > maxActorOwnersBytes {
		return nil, fmt.Errorf("larger than %d bytes", maxActorOwnersBytes)
	}
	var wire actorOwnersWire
	if err := strictJSON(bytes.TrimSpace(raw), &wire); err != nil {
		return nil, err
	}
	if wire.Version != actorOwnersVersion {
		return nil, fmt.Errorf("version %d, want %d", wire.Version, actorOwnersVersion)
	}
	if wire.Owners == nil {
		return nil, errors.New(`"owners" missing`)
	}
	owners := make(map[string]string, len(wire.Owners))
	for actor, owner := range wire.Owners {
		switch {
		case !validIdentifier(actor):
			return nil, fmt.Errorf("bad actor id %q", actor)
		case !validIdentifier(owner):
			return nil, fmt.Errorf("bad owner id %q for %s", owner, actor)
		case actor == owner:
			return nil, fmt.Errorf("%s owns itself", actor)
		}
		owners[actor] = owner
	}
	for actor, owner := range owners {
		if _, owned := owners[owner]; owned {
			return nil, fmt.Errorf("owner %s of %s is itself owned", owner, actor)
		}
	}
	return owners, nil
}

// snapshot answers the current owners map, re-reading the file when its size
// or modification time changed. Callers must not modify the map.
func (o *actorOwners) snapshot() (map[string]string, error) {
	o.mu.Lock()
	defer o.mu.Unlock()
	info, err := os.Stat(o.path)
	if err != nil {
		o.loaded, o.owners, o.err = false, nil, err
		return nil, ownersUnavailable{err}
	}
	if o.loaded && info.Size() == o.size && info.ModTime().Equal(o.mod) {
		if o.err != nil {
			return nil, ownersUnavailable{o.err}
		}
		return o.owners, nil
	}
	o.loaded, o.size, o.mod = true, info.Size(), info.ModTime()
	o.owners, o.err = nil, nil
	f, err := os.Open(o.path)
	if err == nil {
		var raw []byte
		raw, err = io.ReadAll(io.LimitReader(f, maxActorOwnersBytes+1))
		f.Close()
		if err == nil {
			o.owners, err = parseActorOwners(raw)
		}
	}
	if err != nil {
		o.err = err
		log.Printf("actor owners %s: %v (owner nickname route fails closed)", o.path, err)
		return nil, ownersUnavailable{err}
	}
	log.Printf("actor owners %s: %d owned actors", o.path, len(o.owners))
	return o.owners, nil
}

// handlePutActorNickname stores (or clears) an owned actor's nickname for its
// owner.
func (s *relay) handlePutActorNickname(w http.ResponseWriter, req *http.Request) {
	noStore(w)
	c, ok := s.authenticate(w, req)
	if !ok {
		return
	}
	target := req.PathValue("actor")
	if !validIdentifier(target) {
		s.fail(w, http.StatusBadRequest, apiError{Error: "bad_identifier", Detail: "actor"})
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
	entry, err := s.writeOwnedNickname(put.Device, target, *put.Nickname)
	if err != nil {
		s.failNicknameRow(w, "put-owned", put.Device, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

// writeOwnedNickname upserts target's row when the device's chain actor owns
// target; set_by records that owner.
func (s *relay) writeOwnedNickname(device, target, nickname string) (nicknameEntry, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	actor, err := s.policyActor(device)
	if err != nil {
		return nicknameEntry{}, err
	}
	owners, err := s.owners.snapshot()
	if err != nil {
		return nicknameEntry{}, err
	}
	if owners[target] != actor {
		return nicknameEntry{}, notOwner{Actor: actor, Target: target}
	}
	return s.upsertNickname(target, nickname, actor)
}

// failNicknameRow maps the owner errors, then the shared actor-row errors.
func (s *relay) failNicknameRow(w http.ResponseWriter, op, device string, err error) {
	var owned ownedActor
	var notOwn notOwner
	switch {
	case errors.As(err, &owned):
		s.fail(w, http.StatusForbidden, apiError{Error: "owned_actor", Detail: owned.Error()})
	case errors.As(err, &notOwn):
		s.fail(w, http.StatusForbidden, apiError{Error: "not_owner", Detail: notOwn.Error()})
	case errors.As(err, new(ownersUnavailable)):
		log.Printf("nickname %s device=%s: %v", op, device, err)
		s.fail(w, http.StatusInternalServerError, apiError{Error: "actor_owners_unavailable", Detail: "actor owners file unreadable; owner writes fail closed"})
	default:
		s.failActorRow(w, "nickname", op, device, err)
	}
}
