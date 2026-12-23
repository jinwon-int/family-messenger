package main

import (
	"errors"
	"flag"
	"fmt"
	"strings"
	"time"
)

// config is the relay's command line, one field per flag. The help texts in
// parseFlags are the documentation.
type config struct {
	addr                     string
	dataDir                  string
	deviceState              string
	accessMode               string
	accessIssuer             string
	accessAudience           string
	accessJWKS               string
	roomBytesCap             int64
	roomsMax                 int
	deviceBytesCap           int64
	keyPackagesMax           int
	keyPackageTTL            int64
	lobbyKeyPackagesMax      int
	lobbyKeyPackageTTL       int64
	keepEpochs               int64
	appEventTTL              int64
	resetRoomName            string
	resetYes                 bool
	removedGrace             int64
	hardMaxEpochs            int64
	staticDir                string
	handeHost                string
	handeFrameSrc            string
	handeDir                 string
	apnsKey                  string
	apnsTeamID               string
	apnsKeyID                string
	apnsHost                 string
	apnsTopics               string
	fcmServiceAccount        string
	wellKnownURL             string
	wellKnownName            string
	wellKnownMinIOS          string
	wellKnownMinAndroid      string
	actorOwnersFile          string
	linkPreview              bool
	linkPreviewOpen          bool
	fileV1RetireAt           string
	accessMaxLifetimeSeconds int64
}

// parseFlags registers every relay flag on fs and parses args.
func parseFlags(fs *flag.FlagSet, args []string) (config, error) {
	var c config
	fs.StringVar(&c.addr, "addr", "127.0.0.1:18921", "IPv4 loopback listen address (the operational dev server owns 18920)")
	fs.StringVar(&c.dataDir, "data-dir", "", "directory that holds native-mls-v2.db (required)")
	fs.StringVar(&c.deviceState, "device-state", "", "native device policy chain directory (managed by cmd/native-devices); enables M3b membership enforcement — revoked or unknown devices get 403 on every POST. Required with -access-mode required")
	fs.StringVar(&c.accessMode, "access-mode", accessModeRequired, "required: verify a CF Access JWT on every contract route and bind it to the device subject; disabled: local dev only, no caller authentication")
	fs.StringVar(&c.accessIssuer, "access-issuer", "", "expected JWT iss (the CF Access team domain, e.g. https://<team>.cloudflareaccess.com)")
	fs.StringVar(&c.accessAudience, "access-audience", "", "expected JWT aud (the CF Access application AUD tag)")
	fs.StringVar(&c.accessJWKS, "access-jwks", "", "JWKS source: a local file path or an https URL (CF Access: <issuer>/cdn-cgi/access/certs)")
	fs.Int64Var(&c.roomBytesCap, "room-bytes-cap", 0, "override per-room event byte cap (bytes)")
	fs.IntVar(&c.roomsMax, "rooms-max-per-device", 0, "override how many rooms one device may create")
	fs.Int64Var(&c.deviceBytesCap, "device-bytes-cap", 0, "override per-device event byte cap across rooms (bytes)")
	fs.IntVar(&c.keyPackagesMax, "key-packages-max", 0, "override live key packages per device")
	fs.Int64Var(&c.keyPackageTTL, "key-package-ttl-seconds", 0, "override key package TTL (seconds)")
	fs.IntVar(&c.lobbyKeyPackagesMax, "lobby-key-packages-max", 0, "override live lobby (room-independent) key packages per device (#380)")
	fs.Int64Var(&c.lobbyKeyPackageTTL, "lobby-key-package-ttl-seconds", 0, "override lobby key package TTL (seconds)")
	fs.Int64Var(&c.keepEpochs, "commit-welcome-keep-epochs", 0, "override commit/welcome epoch retention")
	fs.Int64Var(&c.appEventTTL, "app-event-ttl-seconds", 0, "override application event TTL (seconds)")
	fs.StringVar(&c.resetRoomName, "reset-room", "", "OFFLINE operator recovery (review H3: squatted or mistaken room bootstrap): delete every relay row of this room from -data-dir and exit. Refuses while a relay holds the data dir; dry run unless -yes")
	fs.BoolVar(&c.resetYes, "yes", false, "with -reset-room: actually delete (default prints what would be deleted)")
	fs.Int64Var(&c.removedGrace, "removed-cursor-grace-seconds", 0, "override how long a member removed by commit keeps gating pruning before it reads its removal")
	fs.Int64Var(&c.hardMaxEpochs, "commit-welcome-hard-max-epochs", 0, "override the unconditional commit/welcome retention backstop (epochs); inside it but past -commit-welcome-keep-epochs they wait for every reader cursor")
	fs.StringVar(&c.staticDir, "static-dir", "", "serve the human acceptance client (web/relay-app.html + pkg/ bundle) under /app/ from this directory; assets are unauthenticated, /v2/* stays behind the JWT (#243)")
	fs.StringVar(&c.handeHost, "hande-host", "", "serve the hande web app at the site root for requests whose Host header is this name (e.g. hande.example.test; case-insensitive, :port ignored); /v2/* stays the API on every host. Requires -hande-dir (#431)")
	fs.StringVar(&c.handeFrameSrc, "hande-frame-src", "", "comma-separated https origins the hande web app may embed in an <iframe> (CSP frame-src; e.g. the family filebox for web/hande/filebox.js). Empty = no frames. Only with -hande-host")
	fs.StringVar(&c.handeDir, "hande-dir", "", "directory holding the built hande web app (index.html required), served only on -hande-host; assets are unauthenticated, /v2/* stays behind the JWT (#431)")
	fs.StringVar(&c.apnsKey, "apns-key", "", "Apple .p8 key file (outside the repository, mode 0600) for APNs token auth; enables push alerts after new application/welcome events (#275). Without it, push registrations are stored but nothing is sent")
	fs.StringVar(&c.apnsTeamID, "apns-team-id", "", "Apple Developer Team ID (10 chars), the provider-token issuer; required with -apns-key")
	fs.StringVar(&c.apnsKeyID, "apns-key-id", "", "APNs auth key ID (10 chars), the provider-token kid; required with -apns-key")
	fs.StringVar(&c.apnsHost, "apns-host", apnsDefaultHost, "APNs endpoint (https://api.sandbox.push.apple.com for development builds)")
	fs.StringVar(&c.apnsTopics, "apns-topics", "", "comma-separated allowed registration topics (iOS bundle ids and Android application ids); empty = any well-formed topic")
	fs.StringVar(&c.fcmServiceAccount, "fcm-service-account", "", "Firebase service account JSON file (outside the repository, mode 0600) for FCM HTTP v1; enables the Android data-only wake-up after new application/welcome events (#904 G3). Without it, fcm registrations are stored and never sent.")
	fs.StringVar(&c.wellKnownURL, "well-known-public-url", "", "this relay's PUBLIC base URL (https://relay.example); enables GET /.well-known/hande so a client that only knows the domain finds the relay (#584). Empty = route off")
	fs.StringVar(&c.wellKnownName, "well-known-name", "", "human-readable server name shown by clients at server selection (≤64 chars); needs -well-known-public-url")
	fs.StringVar(&c.wellKnownMinIOS, "well-known-min-ios", "", "minimum iOS app version this relay accepts (e.g. 0.1.0), advertised in /.well-known/hande")
	fs.StringVar(&c.wellKnownMinAndroid, "well-known-min-android", "", "minimum Android app version this relay accepts, advertised in /.well-known/hande")
	fs.StringVar(&c.actorOwnersFile, "actor-owners", "", "operator file {\"version\":1,\"owners\":{<bot actor>:<owner actor>}} (#1077 v1.1): enables PUT /v2/actors/{actor}/nickname for the owner, refuses a bot's own PUT /v2/me/nickname and adds \"owners\" to GET /v2/nicknames. Re-read when its size or mtime changes (replace it by rename). Needs caller authentication and -device-state")
	fs.BoolVar(&c.linkPreview, "link-preview", false, "enable the link preview proxy GET /v2/preview/sites, /v2/preview and /v2/preview/image (#683, #690 v2): the relay fetches og: tags only from the canonical pages of the registry's preview sites (X, YouTube, Naver News, Wikipedia ko/en, GitHub, BBC) and images only from their image hosts, behind caller authentication. Off = routes absent (404). The relay then sees which pages are previewed (never logged)")
	fs.BoolVar(&c.linkPreviewOpen, "link-preview-open", false, "with -link-preview, also preview links outside the site registry (#1162): any https link with no userinfo, no port but 443 and a plain DNS host name; every redirect and image must be such a URL and non-public addresses are never dialed. The sites list then says \"open\": true so clients make every https link tappable and ask for a card for the first one. The relay then sees every previewed link (never logged; open fetches log no host either)")
	fs.StringVar(&c.fileV1RetireAt, "file-v1-retire-at", fileV1RetireAt.Format(time.RFC3339), "from this RFC 3339 instant, new kind=application events whose client_id starts with file-v1- are refused 410 file_v1_retired (#499 decision 6); stored v1 rows stay readable. \"off\" = never (legacy relay-app acceptance smoke only)")
	fs.Int64Var(&c.accessMaxLifetimeSeconds, "access-max-lifetime-seconds", 0, "override (tighten) the maximum accepted JWT lifetime in seconds (exp-now and exp-iat; default 31 days = the longest CF Access session; the account's apps use 730h)")
	return c, fs.Parse(args)
}

// validate checks what must hold before any state is touched. Checks that run
// after the store is open have their own function below, so main keeps
// reporting errors in the same order.
func (c config) validate() error {
	if c.dataDir == "" {
		return errors.New("-data-dir is required")
	}
	if err := validateListen(c.accessMode, c.addr); err != nil {
		return err
	}
	if c.resetRoomName != "" {
		// Offline tool: no listener, no access configuration needed.
		return nil
	}
	switch c.accessMode {
	case accessModeRequired:
		if c.accessIssuer == "" || c.accessAudience == "" || c.accessJWKS == "" {
			return errors.New("-access-mode required needs -access-issuer, -access-audience and -access-jwks (use -access-mode disabled only for local dev)")
		}
		if c.deviceState == "" {
			return errors.New("-access-mode required needs -device-state: callers are bound to device-policy subjects")
		}
	case accessModeDisabled:
	default:
		return fmt.Errorf("-access-mode must be %q or %q", accessModeRequired, accessModeDisabled)
	}
	return nil
}

// policy is the retention policy with the positive overrides applied;
// FileV1RetireAtUnix is main's to set.
func (c config) policy() policy {
	pol := defaultPolicy()
	if c.roomBytesCap > 0 {
		pol.RoomBytesCap = c.roomBytesCap
	}
	if c.roomsMax > 0 {
		pol.RoomsMaxPerDevice = c.roomsMax
	}
	if c.deviceBytesCap > 0 {
		pol.DeviceBytesCap = c.deviceBytesCap
	}
	if c.keyPackagesMax > 0 {
		pol.KeyPackagesMaxPerDevice = c.keyPackagesMax
	}
	if c.keyPackageTTL > 0 {
		pol.KeyPackageTTLSeconds = c.keyPackageTTL
	}
	if c.lobbyKeyPackagesMax > 0 {
		pol.LobbyKeyPackagesMaxPerDevice = c.lobbyKeyPackagesMax
	}
	if c.lobbyKeyPackageTTL > 0 {
		pol.LobbyKeyPackageTTLSeconds = c.lobbyKeyPackageTTL
	}
	if c.keepEpochs > 0 {
		pol.CommitWelcomeKeepEpochs = c.keepEpochs
	}
	if c.appEventTTL > 0 {
		pol.AppEventTTLSeconds = c.appEventTTL
	}
	if c.removedGrace > 0 {
		pol.RemovedCursorGraceSeconds = c.removedGrace
	}
	if c.hardMaxEpochs > 0 {
		pol.CommitWelcomeHardMaxEpochs = c.hardMaxEpochs
	}
	return pol
}

// parsePushTopics reads -apns-topics; nil means any well-formed topic.
func parsePushTopics(list string) (map[string]bool, error) {
	if list == "" {
		return nil, nil
	}
	topics := map[string]bool{}
	for _, t := range strings.Split(list, ",") {
		if t = strings.TrimSpace(t); !validTopic(t) && !validPackageTopic(t) {
			return nil, fmt.Errorf("-apns-topics: bad topic %q", t)
		}
		topics[t] = true
	}
	return topics, nil
}

func (c config) validateAPNs() error {
	if c.apnsKey == "" && (c.apnsTeamID != "" || c.apnsKeyID != "") {
		return errors.New("-apns-team-id/-apns-key-id given without -apns-key")
	}
	return nil
}

func (c config) validateHande() error {
	if (c.handeHost == "") != (c.handeDir == "") {
		return errors.New("-hande-host and -hande-dir must be given together")
	}
	if c.handeHost == "" && strings.TrimSpace(c.handeFrameSrc) != "" {
		return errors.New("-hande-frame-src needs -hande-host")
	}
	if c.handeHost != "" && canonicalHost(c.handeHost) == "" {
		return fmt.Errorf("-hande-host %q: empty host name", c.handeHost)
	}
	return nil
}

func (c config) validateActorOwners() error {
	if c.actorOwnersFile != "" && (c.accessMode != accessModeRequired || c.deviceState == "") {
		return errors.New("-actor-owners needs caller authentication and -device-state (the owner is the caller device's chain actor)")
	}
	return nil
}

func (c config) validateLinkPreview() error {
	if c.linkPreviewOpen && !c.linkPreview {
		return errors.New("-link-preview-open needs -link-preview")
	}
	return nil
}
