package main

import (
	"errors"
	"flag"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func parseTestFlags(t *testing.T, args ...string) (config, *flag.FlagSet) {
	t.Helper()
	fs := flag.NewFlagSet("relay", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	c, err := parseFlags(fs, args)
	if err != nil {
		t.Fatalf("parse %q: %v", args, err)
	}
	return c, fs
}

func TestParseFlagsDefaults(t *testing.T) {
	c, _ := parseTestFlags(t)
	want := config{addr: "127.0.0.1:18921", accessMode: "required", apnsHost: "https://api.push.apple.com", fileV1RetireAt: "2026-12-03T00:00:00+09:00"}
	if c != want {
		t.Fatalf("defaults\n got %+v\nwant %+v", c, want)
	}
}

// Every flag gets a value of its own, so one stored in another flag's field,
// or a flag added without a line here, fails.
func TestParseFlagsFillsEveryField(t *testing.T) {
	c, fs := parseTestFlags(t,
		"-addr", "a:1", "-data-dir", "data", "-device-state", "state", "-access-mode", "mode",
		"-access-issuer", "iss", "-access-audience", "aud", "-access-jwks", "jwks", "-access-max-lifetime-seconds", "101",
		"-room-bytes-cap", "102", "-rooms-max-per-device", "103", "-device-bytes-cap", "104",
		"-key-packages-max", "105", "-key-package-ttl-seconds", "106",
		"-lobby-key-packages-max", "107", "-lobby-key-package-ttl-seconds", "108",
		"-commit-welcome-keep-epochs", "109", "-commit-welcome-hard-max-epochs", "110",
		"-app-event-ttl-seconds", "111", "-removed-cursor-grace-seconds", "112",
		"-reset-room", "room", "-yes", "-static-dir", "static",
		"-hande-host", "host", "-hande-frame-src", "frame", "-hande-dir", "hande",
		"-apns-key", "p8", "-apns-team-id", "team", "-apns-key-id", "kid", "-apns-host", "apns", "-apns-topics", "topics",
		"-fcm-service-account", "fcm",
		"-well-known-public-url", "url", "-well-known-name", "name", "-well-known-min-ios", "ios", "-well-known-min-android", "android",
		"-actor-owners", "owners", "-link-preview", "-link-preview-open", "-file-v1-retire-at", "retire")
	want := config{
		addr: "a:1", dataDir: "data", deviceState: "state", accessMode: "mode",
		accessIssuer: "iss", accessAudience: "aud", accessJWKS: "jwks", accessMaxLifetimeSeconds: 101,
		roomBytesCap: 102, roomsMax: 103, deviceBytesCap: 104,
		keyPackagesMax: 105, keyPackageTTL: 106,
		lobbyKeyPackagesMax: 107, lobbyKeyPackageTTL: 108,
		keepEpochs: 109, hardMaxEpochs: 110,
		appEventTTL: 111, removedGrace: 112,
		resetRoomName: "room", resetYes: true, staticDir: "static",
		handeHost: "host", handeFrameSrc: "frame", handeDir: "hande",
		apnsKey: "p8", apnsTeamID: "team", apnsKeyID: "kid", apnsHost: "apns", apnsTopics: "topics",
		fcmServiceAccount: "fcm",
		wellKnownURL:      "url", wellKnownName: "name", wellKnownMinIOS: "ios", wellKnownMinAndroid: "android",
		actorOwnersFile: "owners", linkPreview: true, linkPreviewOpen: true, fileV1RetireAt: "retire",
	}
	if c != want {
		t.Fatalf("fields\n got %+v\nwant %+v", c, want)
	}
	fs.VisitAll(func(f *flag.Flag) {
		if f.Value.String() == f.DefValue {
			t.Errorf("-%s is not covered by this test", f.Name)
		}
	})
}

func TestConfigValidation(t *testing.T) {
	access := []string{"-data-dir", "d", "-access-issuer", "i", "-access-audience", "a", "-access-jwks", "j"}
	required := append(access[:len(access):len(access)], "-device-state", "s")
	local := []string{"-data-dir", "d", "-access-mode", "disabled"}
	const needsAccess = "-access-mode required needs -access-issuer, -access-audience and -access-jwks (use -access-mode disabled only for local dev)"
	const needsState = "-access-mode required needs -device-state: callers are bound to device-policy subjects"
	const lan = `-access-mode disabled is local development only: -addr must be a loopback address, got "0.0.0.0:1"`
	const ownersNeed = "-actor-owners needs caller authentication and -device-state (the owner is the caller device's chain actor)"
	const handePair = "-hande-host and -hande-dir must be given together"
	validate, hande := config.validate, config.validateHande
	topics := func(c config) error { _, err := parsePushTopics(c.apnsTopics); return err }
	for _, tc := range []struct {
		name  string
		check func(config) error
		base  []string
		args  string
		want  string // "" = accepted
	}{
		{"nothing given", validate, nil, "", "-data-dir is required"},
		{"data dir is checked first", validate, nil, "-access-mode disabled -addr 0.0.0.0:1", "-data-dir is required"},
		{"required", validate, required, "", ""},
		{"required on every interface", validate, required, "-addr 0.0.0.0:1", ""},
		{"no issuer", validate, required, "-access-issuer=", needsAccess},
		{"no audience", validate, required, "-access-audience=", needsAccess},
		{"no jwks", validate, required, "-access-jwks=", needsAccess},
		{"no device state", validate, access, "", needsState},
		{"local", validate, local, "", ""},
		{"local on every interface", validate, local, "-addr 0.0.0.0:1", lan},
		{"unknown mode", validate, required, "-access-mode off", `-access-mode must be "required" or "disabled"`},
		{"reset room needs no access flags", validate, nil, "-data-dir d -reset-room r", ""},
		{"reset room still checks the listener", validate, local, "-reset-room r -addr 0.0.0.0:1", lan},

		{"any topic", topics, nil, "", ""},
		{"topics", topics, nil, "-apns-topics com.example.app,com.example.two", ""},
		{"empty topic", topics, nil, "-apns-topics com.example.app,", `-apns-topics: bad topic ""`},

		{"no push", config.validateAPNs, nil, "", ""},
		{"push", config.validateAPNs, nil, "-apns-key k -apns-team-id t -apns-key-id i", ""},
		{"team without key", config.validateAPNs, nil, "-apns-team-id t", "-apns-team-id/-apns-key-id given without -apns-key"},
		{"key id without key", config.validateAPNs, nil, "-apns-key-id i", "-apns-team-id/-apns-key-id given without -apns-key"},

		{"no web app", hande, nil, "", ""},
		{"web app", hande, nil, "-hande-host h.example -hande-dir w -hande-frame-src https://f.example", ""},
		{"host without dir", hande, nil, "-hande-host h.example", handePair},
		{"dir without host", hande, nil, "-hande-dir w", handePair},
		{"frames without host", hande, nil, "-hande-frame-src https://f.example", "-hande-frame-src needs -hande-host"},
		{"host is only a port", hande, nil, "-hande-host :443 -hande-dir w", `-hande-host ":443": empty host name`},

		{"no owners", config.validateActorOwners, local, "", ""},
		{"owners", config.validateActorOwners, required, "-actor-owners f", ""},
		{"owners without authentication", config.validateActorOwners, local, "-device-state s -actor-owners f", ownersNeed},
		{"owners without device state", config.validateActorOwners, access, "-actor-owners f", ownersNeed},

		{"no preview", config.validateLinkPreview, nil, "", ""},
		{"preview", config.validateLinkPreview, nil, "-link-preview", ""},
		{"open preview", config.validateLinkPreview, nil, "-link-preview -link-preview-open", ""},
		{"open without preview", config.validateLinkPreview, nil, "-link-preview-open", "-link-preview-open needs -link-preview"},
	} {
		c, _ := parseTestFlags(t, append(tc.base[:len(tc.base):len(tc.base)], strings.Fields(tc.args)...)...)
		got := ""
		if err := tc.check(c); err != nil {
			got = err.Error()
		}
		if got != tc.want {
			t.Errorf("%s: got %q, want %q", tc.name, got, tc.want)
		}
	}
}

func TestParsePushTopics(t *testing.T) {
	if got, err := parsePushTopics(""); got != nil || err != nil {
		t.Fatalf("empty list: %v %v, want nil (any topic)", got, err)
	}
	got, err := parsePushTopics(" com.example.app , com.example.two")
	if want := map[string]bool{"com.example.app": true, "com.example.two": true}; err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v %v, want %v", got, err, want)
	}
}

func TestPolicyOverrides(t *testing.T) {
	for name, set := range map[string]func(*policy){
		"room-bytes-cap":                 func(p *policy) { p.RoomBytesCap = 5 },
		"rooms-max-per-device":           func(p *policy) { p.RoomsMaxPerDevice = 5 },
		"device-bytes-cap":               func(p *policy) { p.DeviceBytesCap = 5 },
		"key-packages-max":               func(p *policy) { p.KeyPackagesMaxPerDevice = 5 },
		"key-package-ttl-seconds":        func(p *policy) { p.KeyPackageTTLSeconds = 5 },
		"lobby-key-packages-max":         func(p *policy) { p.LobbyKeyPackagesMaxPerDevice = 5 },
		"lobby-key-package-ttl-seconds":  func(p *policy) { p.LobbyKeyPackageTTLSeconds = 5 },
		"commit-welcome-keep-epochs":     func(p *policy) { p.CommitWelcomeKeepEpochs = 5 },
		"commit-welcome-hard-max-epochs": func(p *policy) { p.CommitWelcomeHardMaxEpochs = 5 },
		"app-event-ttl-seconds":          func(p *policy) { p.AppEventTTLSeconds = 5 },
		"removed-cursor-grace-seconds":   func(p *policy) { p.RemovedCursorGraceSeconds = 5 },
	} {
		for _, v := range []string{"5", "0", "-1"} {
			want := defaultPolicy()
			if v == "5" {
				set(&want)
			}
			if c, _ := parseTestFlags(t, "-"+name, v); c.policy() != want {
				t.Errorf("-%s %s: got %+v, want %+v", name, v, c.policy(), want)
			}
		}
	}
}

// main must call each check: this test binary re-runs itself as the relay.
func TestMainStopsOnBadConfig(t *testing.T) {
	if args := os.Getenv("RELAY_TEST_MAIN_ARGS"); args != "" {
		os.Args = append([]string{"relay"}, strings.Split(args, "\n")...)
		main()
		return
	}
	for _, tc := range []struct{ args, want string }{
		{"-access-mode off", `-access-mode must be "required" or "disabled"`},
		{"-access-mode disabled -apns-topics ,", `-apns-topics: bad topic ""`},
		{"-access-mode disabled -apns-team-id t", "-apns-team-id/-apns-key-id given without -apns-key"},
		{"-access-mode disabled -hande-dir w", "-hande-host and -hande-dir must be given together"},
		{"-access-mode disabled -actor-owners f", "-actor-owners needs caller authentication"},
		{"-access-mode disabled -link-preview-open", "-link-preview-open needs -link-preview"},
	} {
		dir := filepath.Join(t.TempDir(), "data")
		// No such port: if a check is missing the relay still cannot start.
		args := append([]string{"-data-dir", dir, "-addr", "127.0.0.1:99999"}, strings.Fields(tc.args)...)
		cmd := exec.Command(os.Args[0], "-test.run=^TestMainStopsOnBadConfig$")
		cmd.Env = append(os.Environ(), "RELAY_TEST_MAIN_ARGS="+strings.Join(args, "\n"))
		out, err := cmd.CombinedOutput()
		var exit *exec.ExitError
		if !errors.As(err, &exit) || exit.ExitCode() != 1 || !strings.Contains(string(out), tc.want) {
			t.Errorf("%s: %v, output %q; want exit 1 and %q", tc.args, err, out, tc.want)
		}
	}
}
