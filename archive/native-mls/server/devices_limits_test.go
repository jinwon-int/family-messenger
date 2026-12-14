// Device policy limit logging (#421): a size-limit rejection reaches the log
// as `limit=<name> current=<n> max=<m>` (no ids), its 400 bad_candidate body
// keeps the code and gains the same three fields (#1054), and loading or
// committing a chain near its revision or active-device limit logs a warning.
package main

import (
	"bytes"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/jinwon-int/family-messenger/archive/native-mls/server/internal/devicepolicy"
)

func TestPolicyLimitRejectionIsLogged(t *testing.T) {
	_, srv, st, iss := selfServiceRelay(t)
	ka := enrollFirstKeyed(t, st, "alice-iphone", "alice", "subject-alice", false) // revision 2, registrar
	alice := iss.mint("subject-alice", nil)
	var buf bytes.Buffer
	captureLog(t, &buf)
	approve := func(id string, base uint64) (int, []byte) {
		ev := signAddEvidence(t, ka, newRealKey(t), id, "alice", "subject-alice", base)
		return doAuth(t, srv, "POST", "/v2/devices/approvals", mustJSON(t, ev), alice)
	}
	base := uint64(2)
	for i := 1; i < devicepolicy.MaxActivePerActor; i++ {
		if code, raw := approve(fmt.Sprintf("alice-dev-%d", i), base); code != http.StatusCreated {
			t.Fatalf("approve %d: %d %s", i, code, raw)
		}
		base++
	}
	// A bad_candidate that is not a size limit (an id that already exists)
	// carries no limit fields (#1054).
	if code, raw := approve("alice-dev-1", base); code != http.StatusBadRequest || errField(t, raw) != "bad_candidate" {
		t.Fatalf("approve an existing id: %d %s", code, raw)
	} else if e := decodeAPIError(t, raw); e.Limit != "" || e.Current != 0 || e.Max != 0 {
		t.Fatalf("non-limit bad_candidate carries limit fields: %s", raw)
	}
	if strings.Contains(buf.String(), "rejected by policy limit") {
		t.Fatalf("limit line before any rejection:\n%s", buf.String())
	}
	code, raw := approve("alice-dev-over", base)
	if code != http.StatusBadRequest || errField(t, raw) != "bad_candidate" {
		t.Fatalf("active device over MaxActivePerActor: %d %s", code, raw)
	}
	// The body names the limit, the refused count and the bound, so an app can
	// say which limit was hit (#1054) — still no ids.
	if e := decodeAPIError(t, raw); e.Limit != devicepolicy.LimitActivePerActor ||
		e.Current != devicepolicy.MaxActivePerActor+1 || e.Max != devicepolicy.MaxActivePerActor {
		t.Fatalf("limit body = %s, want limit=%s current=%d max=%d", raw,
			devicepolicy.LimitActivePerActor, devicepolicy.MaxActivePerActor+1, devicepolicy.MaxActivePerActor)
	}
	want := fmt.Sprintf("devices: rejected by policy limit: limit=active_per_actor current=%d max=%d",
		devicepolicy.MaxActivePerActor+1, devicepolicy.MaxActivePerActor)
	var line string
	for _, l := range strings.Split(buf.String(), "\n") {
		if strings.Contains(l, "rejected by policy limit") {
			line = l
		}
	}
	if !strings.HasSuffix(line, want) {
		t.Fatalf("limit line = %q, want suffix %q\nlog:\n%s", line, want, buf.String())
	}
	if strings.Contains(line, "alice") || strings.Contains(line, "subject") {
		t.Fatalf("limit line names a device, actor or subject: %q", line)
	}
}

func TestPolicyHeadroomWarnings(t *testing.T) {
	var buf bytes.Buffer
	captureLog(t, &buf)
	set := func(active, revoked int) []devicepolicy.DeviceV4 {
		out := make([]devicepolicy.DeviceV4, 0, active+revoked)
		for i := 0; i < active; i++ {
			out = append(out, devicepolicy.DeviceV4{Status: devicepolicy.StatusActive})
		}
		for i := 0; i < revoked; i++ {
			out = append(out, devicepolicy.DeviceV4{Status: devicepolicy.StatusRevoked})
		}
		return out
	}
	// Below both thresholds — tombstones do not count as active.
	revWarn := uint64(policyRevisionWarnAt)
	if policyRevisionWarnAt != devicepolicy.MaxDevicePolicyRevisions*3/4 || activeDevicesWarnAt != devicepolicy.MaxActiveDevicesTotal*3/4 {
		t.Fatalf("warn thresholds %d/%d are not 3/4 of %d/%d", policyRevisionWarnAt, activeDevicesWarnAt,
			devicepolicy.MaxDevicePolicyRevisions, devicepolicy.MaxActiveDevicesTotal)
	}
	logPolicyHeadroom(revWarn-1, set(activeDevicesWarnAt-1, 40))
	if buf.Len() != 0 {
		t.Fatalf("below thresholds logged:\n%s", buf.String())
	}
	logPolicyHeadroom(revWarn, set(activeDevicesWarnAt-1, 0))
	if got := buf.String(); !strings.Contains(got, fmt.Sprintf("devices: WARNING policy near limit: limit=policy_revisions current=%d max=%d", revWarn, devicepolicy.MaxDevicePolicyRevisions)) ||
		strings.Contains(got, "limit=active_devices") {
		t.Fatalf("revision %d only:\n%s", revWarn, got)
	}
	buf.Reset()
	logPolicyHeadroom(revWarn-1, set(activeDevicesWarnAt, 11))
	if got := buf.String(); !strings.Contains(got, fmt.Sprintf("devices: WARNING policy near limit: limit=active_devices current=%d max=%d", activeDevicesWarnAt, devicepolicy.MaxActiveDevicesTotal)) ||
		strings.Contains(got, "limit=policy_revisions") {
		t.Fatalf("%d active only:\n%s", activeDevicesWarnAt, got)
	}
	// #1054: 48 with the warning at 36 — the pair the operations docs quote.
	if devicepolicy.MaxActiveDevicesTotal != 48 || activeDevicesWarnAt != 36 {
		t.Fatalf("active limit %d warn %d, want 48/36 (update DEVICES-V4.md and docs/NATIVE-RELAY-OPERATIONS.md with it)",
			devicepolicy.MaxActiveDevicesTotal, activeDevicesWarnAt)
	}
}
