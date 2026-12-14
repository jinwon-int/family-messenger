// Device policy v4 for the native E2EE track (#177 §3.1/§3.2). One file-based,
// signed-by-convention revision chain per relay data directory:
//
//	policy-%06d.json  — immutable record {revision, previous_sha256, policy_sha256, policy}
//	lock              — zero-size flock anchor, same conventions as the v1 auth policy
//
// v4 differs from the operational v1 device list in exactly the #177 §3.1 ways:
// the one-device-per-actor constraint is lifted (≤6 active per actor, ≤32 total,
// IDs and signing keys still globally unique) and an `approved_by` evidence object
// may be written once per device (at trusted-device enrollment, or at a
// device-signed revocation). Old binaries reject v4 structurally: the operational
// strict decoder does not allow `approved_by`/`trusted-device-fingerprint`, and its
// `config()` accepts versions 1–3 only (test in server/internal/access/policy_test.go).
//
// Storage conventions (0700 dir, 0600 single-link O_NOFOLLOW files, cross-process
// flock, fsync before rename, append-only sha256 chain over raw file bytes) mirror
// server/internal/access/policy.go. The native module deliberately does not import
// the operational module (decision E rule 1: the tracks stay separate).
package devicepolicy

import (
	"bytes"
	"crypto/ed25519"
	crand "crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	DevicePolicyVersion  = 4
	MaxDevicePolicyBytes = 64 * 1024
	// MaxDevicePolicyRevisions bounds the chain files from the replay base —
	// genesis, or the newest checkpoint once compacted (Compact, #421 plan A).
	// Raised 64 → 256 on 2026-11-24 (#421 plan B): rev 50 by then, and revoke also
	// needs a revision, so exhausting the space would block revoking a lost device.
	// One-way for a live chain: a binary built with a lower value refuses a
	// directory holding more revisions (ReadDir bounds below) — every relay host
	// that may serve or restore this chain must run this value before it passes 64.
	MaxDevicePolicyRevisions = 256
	// MaxActiveDevicesTotal bounds the active devices across all actors. Revoked
	// records (tombstones) do not count (#421): they must stay in the set so an id
	// or signing key is never reused and every approved_by still resolves, but
	// counting them froze enrollment once 11 revocations filled the old 32-record
	// cap (2026-11-06, rev 44). Raised 32 → 48 on 2026-12-14 (#1054): 24 of 32
	// were active and only one of them was idle, so retiring devices could not
	// make room. One-way for a live chain once it holds a 33rd active device: a
	// binary built with 32 rejects that chain on replay (validateDeviceSet runs on
	// every revision), so every relay host that may serve or restore it (standby
	// included) and native-devices must run this value first, and older relay
	// binaries kept for rollback stop being usable from then on.
	MaxActiveDevicesTotal = 48
	// MaxDeviceRecords bounds the whole set, tombstones included. 96 worst-case
	// records (every identifier at its maximum length, approved_by and roles
	// present) still encode under MaxDevicePolicyBytes — pinned by
	// TestMaxDeviceRecordsFitPolicyBytes. Revision compaction (#421) is what
	// eventually retires tombstones.
	MaxDeviceRecords = 96
	// MaxActivePerActor bounds one actor's active devices. #177 Q2 chose 4
	// (phone · tablet · PC · spare, owner 2026-09-21); raised 4 → 6 on 2026-12-04
	// when the owner's four slots were full (iPhone · web · two Android devices).
	// One-way for a live chain once any actor holds a 5th active device: a binary
	// built with 4 rejects that chain on replay, so every relay host that may serve
	// or restore it (standby included) and native-devices must run this value first,
	// and older relay binaries kept for rollback stop being usable from then on.
	MaxActivePerActor = 6
	// MaxPendingPolicyFiles bounds the leftover staging files (interrupted
	// writeDevicePolicyRevision writes) a read tolerates before the
	// directory itself counts as corrupt (G-M7).
	MaxPendingPolicyFiles = 16

	AcceptanceOutOfBand = "out-of-band-fingerprint"    // E1 enroll-first (owner CLI, out-of-band ceremony)
	AcceptanceTrusted   = "trusted-device-fingerprint" // E2 add-device (same-actor active trusted device)

	StatusActive  = "active"
	StatusRevoked = "revoked"

	ApprovalActionAdd    = "approve-device"
	ApprovalActionRevoke = "revoke-device"
	ApprovalActionRoles  = "set-roles" // E5 (#574): registrar grant / release, signed by a registrar
	approvalDomainPrefix = "family-mls-v2/"

	// RoleRegistrar marks a device the person designated to approve their own
	// new devices (#574 D2): once an actor has at least one active registrar,
	// only a registrar's E2 signature enrolls another device of that actor, and
	// only a registrar's E5 signature moves the role. An actor with no
	// registrar (every chain written before #574) keeps the pre-#574 rule —
	// any active device approves — and any of its active devices may
	// bootstrap the role onto itself or a sibling with one E5.
	RoleRegistrar = "registrar"
)

var (
	ErrDevicePolicyState    = errors.New("native device policy unavailable; preserve state for inspection")
	ErrDevicePolicyConflict = errors.New("native device policy revision conflict")
	ErrDevicePolicyConfig   = errors.New("invalid native device policy")
	ErrDevicePolicyApproval = errors.New("device approval evidence rejected")
)

// Limit names carried by LimitError (#421) — the relay logs them as
// `limit=<name> current=<n> max=<m>`.
const (
	LimitActiveDevices   = "active_devices"   // MaxActiveDevicesTotal
	LimitDeviceRecords   = "device_records"   // MaxDeviceRecords
	LimitActivePerActor  = "active_per_actor" // MaxActivePerActor
	LimitPolicyRevisions = "policy_revisions" // MaxDevicePolicyRevisions
)

// LimitError marks a rejection by one of the size limits above so a caller
// can log which limit and how far over it was (#421: the 2026-11-05 owner
// enroll failed as a bare bad_candidate and the cause was found by reading
// code). Current is what the rejected set or commit would have had, so
// Current > Max. It reads as — and unwraps to — its sentinel, so the wrapping
// message and every errors.Is mapping stay exactly as before. No ids.
type LimitError struct {
	Limit    string
	Current  int
	Max      int
	sentinel error
}

func (e *LimitError) Error() string { return e.sentinel.Error() }
func (e *LimitError) Unwrap() error { return e.sentinel }

func limitErr(limit string, current, max int, sentinel error) *LimitError {
	return &LimitError{Limit: limit, Current: current, Max: max, sentinel: sentinel}
}

// DeviceApproval is the durable authorizing evidence written at most once per
// device: approver device plus the exact policy revision the approval authorizes
// (the revision that enrolled or revoked the device). A management declaration,
// not cryptographic proof that a human compared fingerprints (server/DEVICES.md).
type DeviceApproval struct {
	DeviceID string `json:"device_id"`
	Revision uint64 `json:"revision"`
}

// DeviceV4 is one public device record. ID, actor, subject, key, fingerprint,
// acceptance and approved_by are immutable once written; the only state
// changes are active/1 → revoked/2 (never deleted, never reactivated, IDs
// never reused) and the roles set (E5, cleared by revocation). `roles` is
// omitted when empty so every record written before #574 keeps its exact
// bytes — and therefore its policy_sha256 and chain link.
type DeviceV4 struct {
	ID          string          `json:"device_id"`
	Actor       string          `json:"actor"`
	Subject     string          `json:"subject"`
	SigningKey  string          `json:"signing_key"`
	Fingerprint string          `json:"fingerprint"`
	Status      string          `json:"status"`
	Revision    uint64          `json:"device_revision"`
	Acceptance  string          `json:"acceptance"`
	ApprovedBy  *DeviceApproval `json:"approved_by,omitempty"`
	Roles       []string        `json:"roles,omitempty"`
}

// IsRegistrar reports whether d (active or not) carries the registrar role.
func IsRegistrar(d DeviceV4) bool {
	for _, r := range d.Roles {
		if r == RoleRegistrar {
			return true
		}
	}
	return false
}

// HasRegistrar reports whether the actor has at least one ACTIVE registrar —
// the switch between the pre-#574 "any active device approves" rule and the
// registrar-only rule.
func HasRegistrar(devices []DeviceV4, actor string) bool {
	for _, d := range devices {
		if d.Actor == actor && d.Status == StatusActive && IsRegistrar(d) {
			return true
		}
	}
	return false
}

// validRoles: each role known, no duplicates, in canonical (sorted) order so
// the set has exactly one encoding in the chain and in signed payloads.
func validRoles(roles []string) bool {
	for i, r := range roles {
		if r != RoleRegistrar {
			return false
		}
		if i > 0 && roles[i-1] >= r {
			return false
		}
	}
	return true
}

func rolesEqual(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

type PolicyWire4 struct {
	Version int        `json:"version"`
	Devices []DeviceV4 `json:"devices"`
}

type PolicyRecord4 struct {
	Revision     uint64      `json:"revision"`
	Previous     string      `json:"previous_sha256"`
	PolicySHA256 string      `json:"policy_sha256"`
	Policy       PolicyWire4 `json:"policy"`
	// Checkpoint (#421 plan A) marks a compaction record: it carries the device
	// set of the revision before it unchanged, and replay may start here once
	// the older revisions are moved to the archive. omitempty keeps every
	// ordinary record byte-identical to the pre-compaction encoding.
	Checkpoint bool `json:"checkpoint,omitempty"`
}

type DevicePolicyInfo struct {
	Revision uint64 `json:"revision"`
	SHA256   string `json:"sha256"`
}

// proposalWire is the canonical approval payload (fixed field order = canonical
// byte encoding; the Rust facade must produce identical bytes). ApprovalMessage
// binds it to the action and the policy revision it authorizes.
type ApprovalPayloadWire struct {
	Action       string `json:"action"`
	DeviceID     string `json:"device_id"`
	Actor        string `json:"actor"`
	Subject      string `json:"subject"`
	SigningKey   string `json:"signing_key"`
	Fingerprint  string `json:"fingerprint"`
	Acceptance   string `json:"acceptance"`
	BaseRevision uint64 `json:"base_revision"`
}

func canonicalApprovalPayload(p ApprovalPayloadWire) ([]byte, error) {
	b, err := json.Marshal(p)
	if err != nil {
		return nil, err
	}
	return b, nil
}

// ApprovalMessage = "family-mls-v2/<action>\0" ‖ sha256(canonical payload) — the
// B6 domain-separated signing input; the signer never signs arbitrary bytes.
func ApprovalMessage(p ApprovalPayloadWire) ([]byte, error) {
	if p.Action != ApprovalActionAdd && p.Action != ApprovalActionRevoke {
		return nil, ErrDevicePolicyApproval
	}
	canonical, err := canonicalApprovalPayload(p)
	if err != nil {
		return nil, err
	}
	digest := sha256.Sum256(canonical)
	msg := make([]byte, 0, len(approvalDomainPrefix)+len(p.Action)+1+len(digest))
	msg = append(msg, approvalDomainPrefix...)
	msg = append(msg, p.Action...)
	msg = append(msg, 0x00)
	msg = append(msg, digest[:]...)
	return msg, nil
}

// ---- strict JSON (K6): unknown, duplicated and null fields are errors ----

func devicePolicyAllowedKey(k string) bool {
	switch k {
	case "version", "devices", "device_id", "actor", "subject", "signing_key",
		"fingerprint", "status", "device_revision", "acceptance", "approved_by",
		"roles", "revision", "previous_sha256", "policy_sha256", "policy", "checkpoint":
		return true
	}
	return false
}

func strictDevicePolicy(data []byte, v any) error {
	if len(data) == 0 || len(data) > MaxDevicePolicyBytes {
		return ErrDevicePolicyConfig
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	var scan func(int) error
	scan = func(depth int) error {
		if depth > 8 {
			return ErrDevicePolicyConfig
		}
		tok, e := dec.Token()
		if e != nil || tok == nil {
			return ErrDevicePolicyConfig
		}
		if delim, ok := tok.(json.Delim); ok {
			switch delim {
			case '{':
				seen := map[string]bool{}
				for dec.More() {
					keyTok, e := dec.Token()
					if e != nil {
						return ErrDevicePolicyConfig
					}
					key, ok := keyTok.(string)
					if !ok || !devicePolicyAllowedKey(key) || seen[key] {
						return ErrDevicePolicyConfig
					}
					seen[key] = true
					if e = scan(depth + 1); e != nil {
						return e
					}
				}
				end, e := dec.Token()
				if e != nil || end != json.Delim('}') {
					return ErrDevicePolicyConfig
				}
			case '[':
				for dec.More() {
					if e := scan(depth + 1); e != nil {
						return e
					}
				}
				end, e := dec.Token()
				if e != nil || end != json.Delim(']') {
					return ErrDevicePolicyConfig
				}
			default:
				return ErrDevicePolicyConfig
			}
		}
		return nil
	}
	if e := scan(0); e != nil {
		return e
	}
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return ErrDevicePolicyConfig
	}
	for k, val := range raw {
		if string(val) == "null" {
			return fmt.Errorf("field %q is null: %w", k, ErrDevicePolicyConfig)
		}
	}
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return ErrDevicePolicyConfig
	}
	if _, err := dec.Token(); err != io.EOF {
		return ErrDevicePolicyConfig
	}
	return nil
}

func parseDevicePolicyRecord(data []byte) (PolicyRecord4, error) {
	var rec PolicyRecord4
	if err := strictDevicePolicy(data, &rec); err != nil {
		return PolicyRecord4{}, err
	}
	if rec.Policy.Version != DevicePolicyVersion {
		return PolicyRecord4{}, fmt.Errorf("unsupported policy version %d (want %d): %w", rec.Policy.Version, DevicePolicyVersion, ErrDevicePolicyConfig)
	}
	return rec, nil
}

// IsIdentifier reports whether s is a policy identifier: [A-Za-z0-9_-]{1,max}.
// The relay applies the same rule to device ids, Welcome targets and
// replicated member entries so no other spelling ever reaches the store.
func IsIdentifier(s string, max int) bool { return identifier(s, max) }

// IsSubject reports whether s is a valid caller-subject binding: the CF Access
// identity a device's requests must carry (DEVICES-V4 "subject"). Deliberately
// wider than IsIdentifier — a subject is only ever compared, never used as a
// name — it accepts the service-token `common_name` form (the Client-Id,
// `<id>.access`, carries a dot) and email-shaped `sub` values (`@`). The
// review-2 hygiene classes stay out: whitespace, `=`, control characters and
// other metacharacters are refused, and the length cap holds.
func IsSubject(s string, max int) bool {
	if len(s) < 1 || len(s) > max {
		return false
	}
	return strings.IndexFunc(s, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' ||
			r == '-' || r == '_' || r == '.' || r == '@')
	}) < 0
}

func identifier(s string, max int) bool {
	if len(s) < 1 || len(s) > max {
		return false
	}
	return strings.IndexFunc(s, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_')
	}) < 0
}

func DecodeSigningKey(hexKey string) ([]byte, error) {
	raw, err := hex.DecodeString(hexKey)
	if err != nil || len(raw) != ed25519.SeedSize || hex.EncodeToString(raw) != hexKey {
		return nil, ErrDevicePolicyConfig
	}
	return raw, nil
}

// validateDeviceSet enforces the v4 invariants on a full device set.
func validateDeviceSet(devices []DeviceV4) error {
	if len(devices) > MaxDeviceRecords {
		return fmt.Errorf("too many device records: %d > %d: %w", len(devices), MaxDeviceRecords,
			limitErr(LimitDeviceRecords, len(devices), MaxDeviceRecords, ErrDevicePolicyConfig))
	}
	ids, keys := map[string]bool{}, map[string]bool{}
	activePerActor := map[string]int{}
	active := 0
	for _, d := range devices {
		key, err := DecodeSigningKey(d.SigningKey)
		if err != nil {
			return fmt.Errorf("device %q signing key: %w", d.ID, err)
		}
		sum := sha256.Sum256(key)
		if d.Fingerprint != hex.EncodeToString(sum[:]) {
			return fmt.Errorf("device %q fingerprint does not match its key: %w", d.ID, ErrDevicePolicyConfig)
		}
		if !identifier(d.ID, 64) || !identifier(d.Actor, 64) || !IsSubject(d.Subject, 128) {
			return fmt.Errorf("device %q has an invalid identifier: %w", d.ID, ErrDevicePolicyConfig)
		}
		if ids[d.ID] || keys[d.SigningKey] {
			return fmt.Errorf("device %q reuses an id or signing key: %w", d.ID, ErrDevicePolicyConfig)
		}
		ids[d.ID], keys[d.SigningKey] = true, true
		if d.Acceptance != AcceptanceOutOfBand && d.Acceptance != AcceptanceTrusted {
			return fmt.Errorf("device %q has an unknown acceptance %q: %w", d.ID, d.Acceptance, ErrDevicePolicyConfig)
		}
		switch {
		case d.Status == StatusActive && d.Revision == 1:
		case d.Status == StatusRevoked && d.Revision == 2:
		default:
			return fmt.Errorf("device %q has an invalid status/revision pair: %w", d.ID, ErrDevicePolicyConfig)
		}
		if d.ApprovedBy != nil {
			if d.ApprovedBy.DeviceID == d.ID {
				return fmt.Errorf("device %q approves itself: %w", d.ID, ErrDevicePolicyConfig)
			}
			if d.ApprovedBy.Revision < 1 {
				return fmt.Errorf("device %q has an invalid approved_by revision: %w", d.ID, ErrDevicePolicyConfig)
			}
		}
		if d.Acceptance == AcceptanceTrusted && d.ApprovedBy == nil {
			return fmt.Errorf("device %q is trusted-device enrolled but has no approved_by: %w", d.ID, ErrDevicePolicyConfig)
		}
		if !validRoles(d.Roles) {
			return fmt.Errorf("device %q has an unknown or non-canonical roles list: %w", d.ID, ErrDevicePolicyConfig)
		}
		if d.Status == StatusRevoked && len(d.Roles) != 0 {
			return fmt.Errorf("revoked device %q still carries roles: %w", d.ID, ErrDevicePolicyConfig)
		}
		if d.Status == StatusActive {
			active++
			if active > MaxActiveDevicesTotal {
				return fmt.Errorf("too many active devices: %d > %d: %w", active, MaxActiveDevicesTotal,
					limitErr(LimitActiveDevices, active, MaxActiveDevicesTotal, ErrDevicePolicyConfig))
			}
			activePerActor[d.Actor]++
			if activePerActor[d.Actor] > MaxActivePerActor {
				return fmt.Errorf("actor %q exceeds %d active devices: %w", d.Actor, MaxActivePerActor,
					limitErr(LimitActivePerActor, activePerActor[d.Actor], MaxActivePerActor, ErrDevicePolicyConfig))
			}
		}
	}
	// Every approved_by must reference an existing device of the same actor.
	byID := map[string]DeviceV4{}
	for _, d := range devices {
		byID[d.ID] = d
	}
	for _, d := range devices {
		if d.ApprovedBy == nil {
			continue
		}
		approver, ok := byID[d.ApprovedBy.DeviceID]
		if !ok || approver.Actor != d.Actor {
			return fmt.Errorf("device %q approved_by references a missing or cross-actor device: %w", d.ID, ErrDevicePolicyConfig)
		}
	}
	return nil
}

func immutableDeviceFieldsDiffer(a, b DeviceV4) bool {
	return a.ID != b.ID || a.Actor != b.Actor || a.Subject != b.Subject ||
		a.SigningKey != b.SigningKey || a.Fingerprint != b.Fingerprint || a.Acceptance != b.Acceptance
}

// deviceTransitionV4 validates old → next. The only permitted changes are
// appending new active devices (E1/E2), active→revoked tombstones (E3/E4) and
// a roles change on a device that stays active (E5 — who may sign it is
// VerifyRoles' business at apply time, the chain only pins the shape);
// every other field, including approved_by once written, is immutable. Writing
// approved_by at revocation time is allowed only on that tombstone transition.
func deviceTransitionV4(old, next []DeviceV4, nextRevision uint64) error {
	prev := make(map[string]DeviceV4, len(old))
	for _, d := range old {
		prev[d.ID] = d
	}
	seen := map[string]bool{}
	for _, n := range next {
		if seen[n.ID] {
			return fmt.Errorf("device %q duplicated in transition: %w", n.ID, ErrDevicePolicyConfig)
		}
		seen[n.ID] = true
		o, existed := prev[n.ID]
		if !existed {
			if n.Status != StatusActive || n.Revision != 1 {
				return fmt.Errorf("new device %q must be active/1: %w", n.ID, ErrDevicePolicyConfig)
			}
			if n.Acceptance == AcceptanceOutOfBand {
				if n.ApprovedBy != nil {
					return fmt.Errorf("device %q is out-of-band enrolled and must not carry approved_by: %w", n.ID, ErrDevicePolicyConfig)
				}
				if countActive(old, n.Actor) != 0 {
					return fmt.Errorf("actor %q still has active devices; enroll-first applies only to the first device (use add-device): %w", n.Actor, ErrDevicePolicyConfig)
				}
			}
			// Trusted enrollment evidence is checked against the active set at
			// apply time (verifyAndApplyApproval) and bound to nextRevision here.
			if n.ApprovedBy != nil && n.ApprovedBy.Revision != nextRevision {
				return fmt.Errorf("device %q approved_by revision %d does not bind revision %d: %w", n.ID, n.ApprovedBy.Revision, nextRevision, ErrDevicePolicyConfig)
			}
			continue
		}
		if immutableDeviceFieldsDiffer(o, n) {
			return fmt.Errorf("device %q changed immutable fields: %w", n.ID, ErrDevicePolicyConfig)
		}
		if !approvalEqual(o.ApprovedBy, n.ApprovedBy) {
			// approved_by may be written exactly once, and only on the
			// active→revoked transition (device-signed revocation evidence).
			if !(o.Status == StatusActive && n.Status == StatusRevoked && o.ApprovedBy == nil && n.ApprovedBy != nil && n.ApprovedBy.Revision == nextRevision) {
				return fmt.Errorf("device %q changed approved_by outside a first-time device-signed revocation: %w", n.ID, ErrDevicePolicyConfig)
			}
		}
		if o.Status == n.Status && o.Revision == n.Revision {
			if !rolesEqual(o.Roles, n.Roles) && o.Status != StatusActive {
				return fmt.Errorf("device %q changed roles while not active: %w", n.ID, ErrDevicePolicyConfig)
			}
			continue
		}
		if !(o.Status == StatusActive && o.Revision == 1 && n.Status == StatusRevoked && n.Revision == 2) {
			return fmt.Errorf("device %q has an invalid transition %s/%d → %s/%d: %w", n.ID, o.Status, o.Revision, n.Status, n.Revision, ErrDevicePolicyConfig)
		}
	}
	for _, d := range old {
		if !seen[d.ID] {
			return fmt.Errorf("device %q deleted from the policy: %w", d.ID, ErrDevicePolicyConfig)
		}
	}
	return nil
}

func countActive(devices []DeviceV4, actor string) int {
	n := 0
	for _, d := range devices {
		if d.Actor == actor && d.Status == StatusActive {
			n++
		}
	}
	return n
}

func approvalEqual(a, b *DeviceApproval) bool {
	if a == nil || b == nil {
		return a == b
	}
	return *a == *b
}

// VerifyApproval checks device-signed E2/E3 evidence against the pre-transition
// state: the approver must be an existing ACTIVE device of the same actor with
// the given signing key, and the Ed25519 signature must verify over the
// domain-separated canonical payload bound to the revision being created.
func VerifyApproval(old []DeviceV4, action string, payload ApprovalPayloadWire, approverKeyHex, signatureHex string, baseRevision uint64) (string, error) {
	if action != ApprovalActionAdd && action != ApprovalActionRevoke {
		return "", ErrDevicePolicyApproval
	}
	if payload.Action != action || payload.BaseRevision != baseRevision || baseRevision < 1 {
		return "", ErrDevicePolicyApproval
	}
	key, err := DecodeSigningKey(approverKeyHex)
	if err != nil {
		return "", fmt.Errorf("approver key: %w", err)
	}
	var approver *DeviceV4
	for i := range old {
		if old[i].SigningKey == approverKeyHex {
			approver = &old[i]
			break
		}
	}
	if approver == nil || approver.Status != StatusActive {
		return "", fmt.Errorf("approver device is not active: %w", ErrDevicePolicyApproval)
	}
	if approver.Actor != payload.Actor || approver.ID == payload.DeviceID {
		return "", fmt.Errorf("approver must be a different device of the same actor: %w", ErrDevicePolicyApproval)
	}
	// #574 D2: once the person has a registrar, enrolling another device is the
	// registrar's call alone. Revocation evidence stays open to any active
	// device — a compromised registrar must not be the only one able to sign
	// its own removal.
	if action == ApprovalActionAdd && HasRegistrar(old, payload.Actor) && !IsRegistrar(*approver) {
		return "", fmt.Errorf("approver %q is not a registrar of %q: %w", approver.ID, payload.Actor, ErrDevicePolicyApproval)
	}
	sig, err := hex.DecodeString(signatureHex)
	if err != nil || len(sig) != ed25519.SignatureSize {
		return "", fmt.Errorf("approval signature: %w", ErrDevicePolicyApproval)
	}
	msg, err := ApprovalMessage(payload)
	if err != nil {
		return "", err
	}
	if !ed25519.Verify(key, msg, sig) {
		return "", ErrDevicePolicyApproval
	}
	return approver.ID, nil
}

// ---- storage: same file-safety kernel as the v1 auth policy ----

func devicePrivateDir(path string) (*os.File, error) {
	if !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return nil, ErrDevicePolicyState
	}
	for p := path; ; p = filepath.Dir(p) {
		st, e := os.Lstat(p)
		if e != nil || !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
			return nil, ErrDevicePolicyState
		}
		uid := st.Sys().(*syscall.Stat_t).Uid
		if (uid != 0 && uid != uint32(os.Geteuid())) || (st.Mode().Perm()&0022 != 0 && !(uid == 0 && st.Mode()&os.ModeSticky != 0)) {
			return nil, ErrDevicePolicyState
		}
		if p == path && (uid != uint32(os.Geteuid()) || st.Mode().Perm() != 0700) {
			return nil, ErrDevicePolicyState
		}
		if p == "/" {
			break
		}
	}
	fd, e := syscall.Open(path, syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
	if e != nil {
		return nil, ErrDevicePolicyState
	}
	return os.NewFile(uintptr(fd), "native device policy directory"), nil
}

func devicePrivateFile(dir *os.File, name string, create bool) (*os.File, error) {
	flags := syscall.O_RDONLY | syscall.O_NONBLOCK | syscall.O_NOFOLLOW | syscall.O_CLOEXEC
	if create {
		flags = syscall.O_RDWR | syscall.O_CREAT | syscall.O_EXCL | syscall.O_NONBLOCK | syscall.O_NOFOLLOW | syscall.O_CLOEXEC
	}
	fd, e := syscall.Openat(int(dir.Fd()), name, flags, 0600)
	if e != nil {
		return nil, e
	}
	f := os.NewFile(uintptr(fd), "native device policy file")
	if create {
		if e = f.Chmod(0600); e != nil {
			f.Close()
			return nil, e
		}
	}
	st, e := f.Stat()
	if e != nil {
		f.Close()
		return nil, ErrDevicePolicyState
	}
	raw := st.Sys().(*syscall.Stat_t)
	if !st.Mode().IsRegular() || st.Mode().Perm() != 0600 || raw.Uid != uint32(os.Geteuid()) || raw.Nlink != 1 {
		f.Close()
		return nil, ErrDevicePolicyState
	}
	return f, nil
}

func readDevicePolicyFile(dir *os.File, name string) ([]byte, error) {
	f, e := devicePrivateFile(dir, name, false)
	if e != nil {
		return nil, ErrDevicePolicyState
	}
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, MaxDevicePolicyBytes+1))
	if e != nil || len(b) > MaxDevicePolicyBytes {
		return nil, ErrDevicePolicyState
	}
	return b, nil
}

func devicePolicyRevisionName(n uint64) string { return fmt.Sprintf("policy-%06d.json", n) }

// DevicePolicyStore manages one revision chain directory.
type DevicePolicyStore struct {
	dir string
	mu  sync.Mutex
	// Read cache (#662), guarded by mu: the last successful whole-chain replay
	// and the directory fingerprint it was taken under. The relay calls Read on
	// nearly every request (GET events included); replaying ~40 revisions each
	// time — strict decode, re-marshal, sha256, set and transition checks — kept
	// one core busy at idle. A hit returns a deep copy; any change to the
	// directory or to any file in it (name, inode, size, mode, nlink, owner,
	// mtime, ctime) misses and replays exactly as before. Errors are never
	// cached, so a broken chain stays fail-closed on every call.
	cacheKey    string
	cacheInfo   DevicePolicyInfo
	cachePolicy PolicyWire4
	cacheValid  bool
}

// readReplayHook, when set by tests, runs before every uncached Read replay.
var readReplayHook func()

// devicePolicyDirKey fingerprints the chain directory from metadata only, via
// a second descriptor so the replay's own ReadDir offset is untouched. Callers
// hold the store flock, so cooperating writers (Init/Commit, the policy CLI)
// cannot change the directory while the key and the replay are taken; a
// non-locking writer racing the replay can only make the next key differ and
// force another replay. Writers rename a fresh file into place (new inode), and
// an in-place rewrite moves ctime, which no unprivileged caller can set.
// Entries are listed through the held descriptor and stat'ed by name with
// Lstat under the same path locked() just validated (no symlink is followed;
// the standard syscall package has no Fstatat). The key only decides whether
// to skip a replay — the replay itself stays descriptor-based and strict.
// ok=false (unreadable or oversized directory) disables the cache for the call.
func devicePolicyDirKey(d *os.File, dir string) (key string, ok bool) {
	var st syscall.Stat_t
	if syscall.Fstat(int(d.Fd()), &st) != nil {
		return "", false
	}
	fd, e := syscall.Openat(int(d.Fd()), ".", syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
	if e != nil {
		return "", false
	}
	list := os.NewFile(uintptr(fd), "native device policy directory (key)")
	defer list.Close()
	limit := MaxDevicePolicyRevisions + MaxPendingPolicyFiles + 2
	names, e := list.Readdirnames(limit + 1)
	if (e != nil && e != io.EOF) || len(names) > limit {
		return "", false
	}
	sort.Strings(names)
	var b strings.Builder
	fmt.Fprintf(&b, "dir %d %d %d.%d %d.%d\n", st.Dev, st.Ino, st.Mtim.Sec, st.Mtim.Nsec, st.Ctim.Sec, st.Ctim.Nsec)
	for _, name := range names {
		fi, e := os.Lstat(filepath.Join(dir, name))
		if e != nil {
			return "", false
		}
		fst, isStat := fi.Sys().(*syscall.Stat_t)
		if !isStat {
			return "", false
		}
		fmt.Fprintf(&b, "%q %d %d %o %d %d %d.%d %d.%d\n", name, fst.Ino, fst.Size, fst.Mode, fst.Nlink, fst.Uid,
			fst.Mtim.Sec, fst.Mtim.Nsec, fst.Ctim.Sec, fst.Ctim.Nsec)
	}
	return b.String(), true
}

// clonePolicy deep-copies a policy so a cached value can never be mutated
// through a returned slice or pointer.
func clonePolicy(p PolicyWire4) PolicyWire4 {
	out := PolicyWire4{Version: p.Version}
	if p.Devices != nil {
		out.Devices = make([]DeviceV4, len(p.Devices))
		for i, d := range p.Devices {
			if d.ApprovedBy != nil {
				a := *d.ApprovedBy
				d.ApprovedBy = &a
			}
			if d.Roles != nil {
				d.Roles = append([]string(nil), d.Roles...)
			}
			out.Devices[i] = d
		}
	}
	return out
}

func OpenDevicePolicyStore(dir string) (*DevicePolicyStore, error) {
	d, e := devicePrivateDir(dir)
	if e != nil {
		return nil, e
	}
	d.Close()
	return &DevicePolicyStore{dir: dir}, nil
}

// ReadCandidate mirrors the operational policy CLI's input convention: the
// candidate/evidence file must be a private (0600, single-link, symlink-free)
// regular file inside an equally safe directory, read whole. The caller owns
// the candidate schema and its strict decoding.
func ReadCandidate(path string) ([]byte, error) {
	if !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return nil, ErrDevicePolicyState
	}
	dir, e := devicePrivateDir(filepath.Dir(path))
	if e != nil {
		return nil, e
	}
	defer dir.Close()
	return readDevicePolicyFile(dir, filepath.Base(path))
}

func (s *DevicePolicyStore) locked(fn func(*os.File) error) error {
	// G-M7: acquire the cross-process flock WITHOUT holding the in-process
	// mutex — a manager commit that keeps the lock for a moment must not
	// serialize every other caller of this store behind one ≤2s poll loop;
	// the waiters poll concurrently and proceed together when it frees. The
	// mutex stays exactly where it matters: fn runs exclusive in-process,
	// and its caller releases the flock only after the mutex (the defers run
	// in reverse), so a flock holder never waits on the mutex.
	d, e := devicePrivateDir(s.dir)
	if e != nil {
		return e
	}
	defer d.Close()
	lock, e := devicePrivateFile(d, "lock", true)
	if errors.Is(e, syscall.EEXIST) {
		lock, e = devicePrivateFile(d, "lock", false)
	}
	if e != nil {
		return ErrDevicePolicyState
	}
	defer lock.Close()
	st, err := lock.Stat()
	if err != nil || st.Size() != 0 {
		return ErrDevicePolicyState
	}
	until := time.Now().Add(2 * time.Second)
	for {
		e = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if e == nil {
			break
		}
		if e != syscall.EWOULDBLOCK || time.Now().After(until) {
			return ErrDevicePolicyState
		}
		time.Sleep(10 * time.Millisecond)
	}
	defer syscall.Flock(int(lock.Fd()), syscall.LOCK_UN)
	s.mu.Lock()
	defer s.mu.Unlock()
	return fn(d)
}

// records replays the chain, strictest first failure wins. A malformed chain
// reports the observed (highest) revision so a live manager never silently
// accepts an older state after an error.
func devicePolicyRecords(d *os.File) (DevicePolicyInfo, PolicyWire4, error) {
	c, e := devicePolicyChain(d)
	return c.info, c.policy, e
}

// policyChain is a replayed chain: the head, its device set, the revision the
// replay started from (1, or the newest checkpoint — #421 plan A), whether the
// head itself is that checkpoint, and the revisions below base still in the
// directory (history not yet moved to the archive).
type policyChain struct {
	info       DevicePolicyInfo
	policy     PolicyWire4
	base       uint64
	headIsBase bool
	below      []string
}

// devicePolicyChain replays the chain directory. Without a checkpoint it is
// the whole chain 1..N, exactly as before compaction existed. With one, replay
// starts at the newest checkpoint C: C..N must be contiguous and link as usual,
// C must carry the device set of C-1 unchanged when C-1 is still present, and
// the revisions below C must be one contiguous run ending at C-1 whose last
// file hashes to C's previous_sha256 — the prefix an interrupted archive move
// leaves behind. Those are verified as a prefix but not replayed.
func devicePolicyChain(d *os.File) (policyChain, error) {
	var c policyChain
	var observed uint64
	defer func() {
		if observed > c.info.Revision {
			c.info.Revision = observed
		}
	}()
	// ReadDir continues from the descriptor's offset; rewind so a second replay
	// under the same lock (Compact re-checks after writing its checkpoint)
	// sees the whole directory.
	if _, e := d.Seek(0, io.SeekStart); e != nil {
		return c, ErrDevicePolicyState
	}
	entries, e := d.ReadDir(MaxDevicePolicyRevisions + MaxPendingPolicyFiles + 2)
	if e != nil && e != io.EOF {
		return c, ErrDevicePolicyState
	}
	if len(entries) > MaxDevicePolicyRevisions+MaxPendingPolicyFiles+1 {
		return c, ErrDevicePolicyState
	}
	names := []string{}
	pending := 0
	for _, ent := range entries {
		// "lock" is the flock anchor. A "pending-<hex>" file is a staging
		// artifact of an interrupted writeDevicePolicyRevision (crash between
		// its creation and the renameat into the chain): it is not a chain
		// link, so a leftover one must not fail the replay (G-M7 — it used to
		// turn every required-mode read, GET included, into a 500). The
		// committed revisions alone decide the state; the pending file is
		// retained for inspection, never retried automatically. An
		// established chain with revision 0 (interrupted very first write)
		// still fails closed below, and a flood of staging files stays a
		// fail-closed anomaly.
		if ent.Name() == "lock" {
			continue
		}
		if strings.HasPrefix(ent.Name(), "pending-") {
			pending++
			if pending > MaxPendingPolicyFiles {
				return c, ErrDevicePolicyState
			}
			continue
		}
		names = append(names, ent.Name())
	}
	if len(names) > MaxDevicePolicyRevisions+1 {
		return c, ErrDevicePolicyState
	}
	sort.Strings(names)
	revs := make([]uint64, len(names))
	for i, name := range names {
		n, ok := devicePolicyRevisionOf(name)
		if ok && n > observed {
			observed = n
		}
		if !ok {
			return c, ErrDevicePolicyState
		}
		revs[i] = n
	}
	raws := make([][]byte, len(names))
	recs := make([]PolicyRecord4, len(names))
	start := 0 // index replay starts from
	for i, name := range names {
		b, e := readDevicePolicyFile(d, name)
		if e != nil {
			return c, e
		}
		rec, e := parseDevicePolicyRecord(b)
		if e != nil || rec.Revision != revs[i] {
			return c, ErrDevicePolicyState
		}
		raws[i], recs[i] = b, rec
		if rec.Checkpoint {
			start = i
		}
	}
	if len(names) > 0 && !recs[start].Checkpoint && revs[0] != 1 {
		return c, ErrDevicePolicyState // no checkpoint: the chain must begin at genesis
	}
	// Every name is its own revision; revisions must be contiguous throughout
	// (a gap anywhere — in the replayed part or in the prefix — fails closed).
	for i := 1; i < len(revs); i++ {
		if revs[i] != revs[i-1]+1 {
			return c, ErrDevicePolicyState
		}
	}
	c.base = 1
	if len(names) > 0 && recs[start].Checkpoint {
		cp := recs[start]
		c.base = cp.Revision
		if !isHexSHA256(cp.Previous) {
			return c, ErrDevicePolicyState
		}
		if start > 0 {
			// The prefix still present must end in the revision the checkpoint
			// links to, and the checkpoint must not have changed its device set.
			h := sha256.Sum256(raws[start-1])
			if hex.EncodeToString(h[:]) != cp.Previous {
				return c, ErrDevicePolicyState
			}
			before, _ := json.Marshal(recs[start-1].Policy)
			after, _ := json.Marshal(cp.Policy)
			if !bytes.Equal(before, after) {
				return c, ErrDevicePolicyState
			}
			c.below = append(c.below, names[:start]...)
		}
	}
	for i := start; i < len(names); i++ {
		rec, rev := recs[i], revs[i]
		c.info.Revision = rev
		if i == start && rec.Checkpoint {
			// The checkpoint links to an archived (or prefix) revision; its own
			// hash chain starts here.
		} else if rec.Previous != c.info.SHA256 {
			return c, ErrDevicePolicyState
		}
		encoded, _ := json.Marshal(rec.Policy)
		sum := sha256.Sum256(encoded)
		if rec.PolicySHA256 != hex.EncodeToString(sum[:]) {
			return c, ErrDevicePolicyState
		}
		if e := validateDeviceSet(rec.Policy.Devices); e != nil {
			return c, ErrDevicePolicyState
		}
		if i > start {
			if e := deviceTransitionV4(c.policy.Devices, rec.Policy.Devices, rev); e != nil {
				return c, ErrDevicePolicyState
			}
		}
		c.policy = rec.Policy
		h := sha256.Sum256(raws[i])
		c.info.SHA256 = hex.EncodeToString(h[:])
	}
	c.headIsBase = len(names) > 0 && recs[len(names)-1].Checkpoint
	return c, nil
}

// devicePolicyRevisionOf parses a chain file name (policy-NNNNNN.json).
func devicePolicyRevisionOf(name string) (uint64, bool) {
	if len(name) != 18 || !strings.HasPrefix(name, "policy-") || !strings.HasSuffix(name, ".json") {
		return 0, false
	}
	// Six digits (<= 999999): parse with an explicit 32-bit bound so the value
	// is provably in range wherever a revision is later converted (CodeQL
	// go/incorrect-integer-conversion).
	n, e := strconv.ParseUint(name[7:13], 10, 32)
	if e != nil || n == 0 || name != devicePolicyRevisionName(n) {
		return 0, false
	}
	return n, true
}

func isHexSHA256(s string) bool {
	if len(s) != 64 {
		return false
	}
	_, e := hex.DecodeString(s)
	return e == nil && strings.ToLower(s) == s
}

// Read validates and returns the current chain state. An unchanged directory
// (see devicePolicyDirKey) returns the cached result of the last successful
// replay; anything else replays the whole chain (#662).
func (s *DevicePolicyStore) Read() (DevicePolicyInfo, PolicyWire4, error) {
	var info DevicePolicyInfo
	var policy PolicyWire4
	e := s.locked(func(d *os.File) error {
		key, cacheable := devicePolicyDirKey(d, s.dir)
		if cacheable && s.cacheValid && key == s.cacheKey {
			info, policy = s.cacheInfo, clonePolicy(s.cachePolicy)
			return nil
		}
		s.cacheValid = false
		if readReplayHook != nil {
			readReplayHook()
		}
		var e error
		info, policy, e = devicePolicyRecords(d)
		if e == nil && info.Revision == 0 {
			return ErrDevicePolicyState
		}
		if e == nil && cacheable {
			s.cacheKey, s.cacheInfo, s.cachePolicy, s.cacheValid = key, info, clonePolicy(policy), true
		}
		return e
	})
	return info, policy, e
}

// Init creates the genesis revision (empty device set) in an empty directory.
// Init creates the genesis revision (empty device set) in an empty directory.
// The flock anchor created by locked() is not directory content.
func (s *DevicePolicyStore) Init() (DevicePolicyInfo, error) {
	var out DevicePolicyInfo
	e := s.locked(func(d *os.File) error {
		s.cacheValid = false
		entries, e := d.ReadDir(MaxDevicePolicyRevisions + 2)
		if e != nil && e != io.EOF {
			return ErrDevicePolicyState
		}
		for _, ent := range entries {
			if ent.Name() != "lock" {
				return ErrDevicePolicyConflict
			}
		}
		genesis := PolicyWire4{Version: DevicePolicyVersion, Devices: []DeviceV4{}}
		return writeDevicePolicyRevision(d, 1, "", genesis, false, &out)
	})
	return out, e
}

// Commit appends one immutable revision with CAS. An exact byte-equal replay of
// the immediately preceding outcome returns the existing revision (K4); a
// different current revision is a conflict. Uncertain writes are never retried
// automatically — pending files and prior revisions are retained for inspection.
func (s *DevicePolicyStore) Commit(expected uint64, next PolicyWire4) (DevicePolicyInfo, error) {
	if next.Version != DevicePolicyVersion {
		return DevicePolicyInfo{}, ErrDevicePolicyConfig
	}
	if err := validateDeviceSet(next.Devices); err != nil {
		return DevicePolicyInfo{}, err
	}
	var out DevicePolicyInfo
	e := s.locked(func(d *os.File) error {
		s.cacheValid = false
		chain, e := devicePolicyChain(d)
		if e != nil {
			return e
		}
		old, previous := chain.info, chain.policy
		// A checkpoint head is never "the immediately preceding outcome" of a
		// caller's commit (it changes nothing) — do not answer a stale CAS with it.
		if old.Revision == expected+1 && !chain.headIsBase &&
			approvalEqualPolicy(previous, next) {
			out = old // exact replay of the immediately preceding outcome
			return nil
		}
		if old.Revision != expected {
			return fmt.Errorf("current revision %d != expected %d: %w", old.Revision, expected, ErrDevicePolicyConflict)
		}
		if e := deviceTransitionV4(previous.Devices, next.Devices, expected+1); e != nil {
			return e
		}
		// The space is counted from the replay base (genesis or the newest
		// checkpoint, #421 plan A): revision numbers keep growing across a
		// compaction, the number of chain files does not.
		if inChain := old.Revision - chain.base + 1; inChain >= MaxDevicePolicyRevisions {
			return fmt.Errorf("policy revision space exhausted at %d revisions since revision %d (compact with native-devices -compact): %w",
				MaxDevicePolicyRevisions, chain.base,
				limitErr(LimitPolicyRevisions, int(inChain)+1, MaxDevicePolicyRevisions, ErrDevicePolicyState))
		}
		return writeDevicePolicyRevision(d, expected+1, old.SHA256, next, false, &out)
	})
	return out, e
}

func approvalEqualPolicy(a, b PolicyWire4) bool {
	ab, err1 := json.Marshal(a)
	bb, err2 := json.Marshal(b)
	return err1 == nil && err2 == nil && bytes.Equal(ab, bb)
}

// randRead fills b with cryptographically random bytes (v1 policy uses the same
// source for pending-file nonces).
func randRead(b []byte) (int, error) {
	return crand.Read(b)
}

// writeDevicePolicyRevision mirrors the v1 write path: pending file → fsync →
// close → target must not exist → renameat → directory fsync. The chain link is
// the sha256 of the raw file bytes (including the trailing newline).
// CompactResult reports one Compact call (#421 plan A).
type CompactResult struct {
	Checkpoint DevicePolicyInfo // the replay base after this call
	Created    bool             // a new checkpoint revision was written
	Archived   []string         // chain files moved out of the chain directory
	ArchiveDir string           // where they went (empty when nothing moved)
}

// Compact (#421 plan A) writes checkpoint revision expected+1 carrying the
// current device set unchanged, then moves every revision below it into a new
// archiveRoot/revisions-<first>-<last> directory (archiveRoot: absolute, 0700,
// owned by this user, outside the chain directory). Numbering never restarts,
// so evidence signed against a base_revision can never match again, and
// approved_by revisions keep their meaning. Crash-safe: the checkpoint is one
// atomic rename, and until the move completes the older files are a verified
// prefix that replay skips (devicePolicyChain). With expected = an existing
// checkpoint head it only finishes an interrupted move. The device set is not
// pruned — tombstones stay, so ids and keys are never reused.
func (s *DevicePolicyStore) Compact(expected uint64, archiveRoot string) (CompactResult, error) {
	var out CompactResult
	if !filepath.IsAbs(archiveRoot) || filepath.Clean(archiveRoot) != archiveRoot ||
		archiveRoot == s.dir || strings.HasPrefix(archiveRoot+string(filepath.Separator), s.dir+string(filepath.Separator)) {
		return out, fmt.Errorf("archive directory must be absolute, clean and outside the chain directory: %w", ErrDevicePolicyConfig)
	}
	e := s.locked(func(d *os.File) error {
		s.cacheValid = false
		chain, e := devicePolicyChain(d)
		if e != nil {
			return e
		}
		if chain.info.Revision == 0 {
			return ErrDevicePolicyState
		}
		if chain.info.Revision != expected {
			return fmt.Errorf("current revision %d != expected %d: %w", chain.info.Revision, expected, ErrDevicePolicyConflict)
		}
		out.Checkpoint = chain.info
		if !chain.headIsBase {
			var info DevicePolicyInfo
			if e := writeDevicePolicyRevision(d, expected+1, chain.info.SHA256, chain.policy, true, &info); e != nil {
				return e
			}
			out.Checkpoint, out.Created = info, true
			// Re-replay: proves the new head is a valid base and lists the prefix to move.
			if chain, e = devicePolicyChain(d); e != nil {
				return e
			}
		}
		if len(chain.below) == 0 {
			return nil
		}
		if e := os.MkdirAll(archiveRoot, 0o700); e != nil {
			return ErrDevicePolicyState
		}
		root, e := devicePrivateDir(archiveRoot)
		if e != nil {
			return e
		}
		defer root.Close()
		first, _ := devicePolicyRevisionOf(chain.below[0])
		last, _ := devicePolicyRevisionOf(chain.below[len(chain.below)-1])
		sub := fmt.Sprintf("revisions-%06d-%06d", first, last)
		if e := syscall.Mkdirat(int(root.Fd()), sub, 0o700); e != nil {
			return ErrDevicePolicyState
		}
		fd, e := syscall.Openat(int(root.Fd()), sub, syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
		if e != nil {
			return ErrDevicePolicyState
		}
		target := os.NewFile(uintptr(fd), "device policy archive")
		defer target.Close()
		out.ArchiveDir = filepath.Join(archiveRoot, sub)
		// Lowest first: whatever an interruption leaves behind is still one
		// contiguous run ending at the checkpoint's predecessor.
		for _, name := range chain.below {
			if e := syscall.Renameat(int(d.Fd()), name, int(target.Fd()), name); e != nil {
				return ErrDevicePolicyState
			}
			out.Archived = append(out.Archived, name)
		}
		if target.Sync() != nil || d.Sync() != nil || root.Sync() != nil {
			return ErrDevicePolicyState
		}
		return nil
	})
	return out, e
}

func writeDevicePolicyRevision(d *os.File, revision uint64, previousSHA string, policy PolicyWire4, checkpoint bool, out *DevicePolicyInfo) error {
	encodedPolicy, _ := json.Marshal(policy)
	sum := sha256.Sum256(encodedPolicy)
	data, e := json.Marshal(PolicyRecord4{
		Revision:     revision,
		Previous:     previousSHA,
		PolicySHA256: hex.EncodeToString(sum[:]),
		Policy:       policy,
		Checkpoint:   checkpoint,
	})
	if e != nil || len(data)+1 > MaxDevicePolicyBytes {
		return ErrDevicePolicyConfig
	}
	data = append(data, '\n')
	var nonce [16]byte
	if _, e := randRead(nonce[:]); e != nil {
		return e
	}
	pending := "pending-" + hex.EncodeToString(nonce[:])
	f, e := devicePrivateFile(d, pending, true)
	if e != nil {
		return ErrDevicePolicyState
	}
	defer f.Close()
	if _, e = f.Write(data); e != nil {
		return ErrDevicePolicyState
	}
	if e = f.Sync(); e != nil {
		return ErrDevicePolicyState
	}
	if e = f.Close(); e != nil {
		return ErrDevicePolicyState
	}
	target := devicePolicyRevisionName(revision)
	if existing, e := devicePrivateFile(d, target, false); e == nil {
		existing.Close()
		return ErrDevicePolicyState
	} else if !errors.Is(e, syscall.ENOENT) {
		return ErrDevicePolicyState
	}
	if e = syscall.Renameat(int(d.Fd()), pending, int(d.Fd()), target); e != nil {
		return ErrDevicePolicyState
	}
	if e = d.Sync(); e != nil {
		return ErrDevicePolicyState
	}
	h := sha256.Sum256(data)
	*out = DevicePolicyInfo{Revision: revision, SHA256: hex.EncodeToString(h[:])}
	return nil
}
