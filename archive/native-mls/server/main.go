// native-mls v2 relay entrypoint (#177 §3.4). One process owns one SQLite
// file under -data-dir; the operational server's schema 12 database is never
// touched. Flags only allow positive overrides on top of the §3.4 retention
// defaults (see policy/defaultPolicy).
//
// Caller authentication (C1) is on by default: -access-mode required needs
// -access-issuer, -access-audience and -access-jwks (file path or https URL)
// plus -device-state, because every request is bound to the device-policy
// subject of the device it acts as. -access-mode disabled is local dev only
// and is announced loudly at startup.
package main

import (
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/jinwon-int/family-messenger/archive/native-mls/server/internal/devicepolicy"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:18921", "IPv4 loopback listen address (the operational dev server owns 18920)")
	dataDir := flag.String("data-dir", "", "directory that holds native-mls-v2.db (required)")
	deviceState := flag.String("device-state", "", "native device policy chain directory (managed by cmd/native-devices); enables M3b membership enforcement — revoked or unknown devices get 403 on every POST. Required with -access-mode required")
	accessMode := flag.String("access-mode", accessModeRequired, "required: verify a CF Access JWT on every contract route and bind it to the device subject; disabled: local dev only, no caller authentication")
	accessIssuer := flag.String("access-issuer", "", "expected JWT iss (the CF Access team domain, e.g. https://<team>.cloudflareaccess.com)")
	accessAudience := flag.String("access-audience", "", "expected JWT aud (the CF Access application AUD tag)")
	accessJWKS := flag.String("access-jwks", "", "JWKS source: a local file path or an https URL (CF Access: <issuer>/cdn-cgi/access/certs)")
	roomBytesCap := flag.Int64("room-bytes-cap", 0, "override per-room event byte cap (bytes)")
	roomsMax := flag.Int("rooms-max-per-device", 0, "override how many rooms one device may create")
	deviceBytesCap := flag.Int64("device-bytes-cap", 0, "override per-device event byte cap across rooms (bytes)")
	keyPackagesMax := flag.Int("key-packages-max", 0, "override live key packages per device")
	keyPackageTTL := flag.Int64("key-package-ttl-seconds", 0, "override key package TTL (seconds)")
	lobbyKeyPackagesMax := flag.Int("lobby-key-packages-max", 0, "override live lobby (room-independent) key packages per device (#380)")
	lobbyKeyPackageTTL := flag.Int64("lobby-key-package-ttl-seconds", 0, "override lobby key package TTL (seconds)")
	keepEpochs := flag.Int64("commit-welcome-keep-epochs", 0, "override commit/welcome epoch retention")
	appEventTTL := flag.Int64("app-event-ttl-seconds", 0, "override application event TTL (seconds)")
	resetRoomName := flag.String("reset-room", "", "OFFLINE operator recovery (review H3: squatted or mistaken room bootstrap): delete every relay row of this room from -data-dir and exit. Refuses while a relay holds the data dir; dry run unless -yes")
	resetYes := flag.Bool("yes", false, "with -reset-room: actually delete (default prints what would be deleted)")
	removedGrace := flag.Int64("removed-cursor-grace-seconds", 0, "override how long a member removed by commit keeps gating pruning before it reads its removal")
	hardMaxEpochs := flag.Int64("commit-welcome-hard-max-epochs", 0, "override the unconditional commit/welcome retention backstop (epochs); inside it but past -commit-welcome-keep-epochs they wait for every reader cursor")
	staticDir := flag.String("static-dir", "", "serve the human acceptance client (web/relay-app.html + pkg/ bundle) under /app/ from this directory; assets are unauthenticated, /v2/* stays behind the JWT (#243)")
	handeHost := flag.String("hande-host", "", "serve the hande web app at the site root for requests whose Host header is this name (e.g. hande.example.test; case-insensitive, :port ignored); /v2/* stays the API on every host. Requires -hande-dir (#431)")
	handeFrameSrc := flag.String("hande-frame-src", "", "comma-separated https origins the hande web app may embed in an <iframe> (CSP frame-src; e.g. the family filebox for web/hande/filebox.js). Empty = no frames. Only with -hande-host")
	handeDir := flag.String("hande-dir", "", "directory holding the built hande web app (index.html required), served only on -hande-host; assets are unauthenticated, /v2/* stays behind the JWT (#431)")
	apnsKey := flag.String("apns-key", "", "Apple .p8 key file (outside the repository, mode 0600) for APNs token auth; enables push alerts after new application/welcome events (#275). Without it, push registrations are stored but nothing is sent")
	apnsTeamID := flag.String("apns-team-id", "", "Apple Developer Team ID (10 chars), the provider-token issuer; required with -apns-key")
	apnsKeyID := flag.String("apns-key-id", "", "APNs auth key ID (10 chars), the provider-token kid; required with -apns-key")
	apnsHost := flag.String("apns-host", apnsDefaultHost, "APNs endpoint (https://api.sandbox.push.apple.com for development builds)")
	apnsTopics := flag.String("apns-topics", "", "comma-separated allowed registration topics (iOS bundle ids and Android application ids); empty = any well-formed topic")
	fcmServiceAccount := flag.String("fcm-service-account", "", "Firebase service account JSON file (outside the repository, mode 0600) for FCM HTTP v1; enables the Android data-only wake-up after new application/welcome events (#904 G3). Without it, fcm registrations are stored and never sent.")
	wellKnownURL := flag.String("well-known-public-url", "", "this relay's PUBLIC base URL (https://relay.example); enables GET /.well-known/hande so a client that only knows the domain finds the relay (#584). Empty = route off")
	wellKnownName := flag.String("well-known-name", "", "human-readable server name shown by clients at server selection (≤64 chars); needs -well-known-public-url")
	wellKnownMinIOS := flag.String("well-known-min-ios", "", "minimum iOS app version this relay accepts (e.g. 0.1.0), advertised in /.well-known/hande")
	wellKnownMinAndroid := flag.String("well-known-min-android", "", "minimum Android app version this relay accepts, advertised in /.well-known/hande")
	actorOwnersFile := flag.String("actor-owners", "", "operator file {\"version\":1,\"owners\":{<bot actor>:<owner actor>}} (#1077 v1.1): enables PUT /v2/actors/{actor}/nickname for the owner, refuses a bot's own PUT /v2/me/nickname and adds \"owners\" to GET /v2/nicknames. Re-read when its size or mtime changes (replace it by rename). Needs caller authentication and -device-state")
	linkPreview := flag.Bool("link-preview", false, "enable the link preview proxy GET /v2/preview/sites, /v2/preview and /v2/preview/image (#683, #690 v2): the relay fetches og: tags only from the canonical pages of the registry's preview sites (X, YouTube, Naver News, Wikipedia ko/en, GitHub, BBC) and images only from their image hosts, behind caller authentication. Off = routes absent (404). The relay then sees which pages are previewed (never logged)")
	linkPreviewOpen := flag.Bool("link-preview-open", false, "with -link-preview, also preview links outside the site registry (#1162): any https link with no userinfo, no port but 443 and a plain DNS host name; every redirect and image must be such a URL and non-public addresses are never dialed. The sites list then says \"open\": true so clients make every https link tappable and ask for a card for the first one. The relay then sees every previewed link (never logged; open fetches log no host either)")
	fileV1RetireAtFlag := flag.String("file-v1-retire-at", fileV1RetireAt.Format(time.RFC3339), "from this RFC 3339 instant, new kind=application events whose client_id starts with file-v1- are refused 410 file_v1_retired (#499 decision 6); stored v1 rows stay readable. \"off\" = never (legacy relay-app acceptance smoke only)")
	accessMaxLifetimeSeconds := flag.Int64("access-max-lifetime-seconds", 0, "override (tighten) the maximum accepted JWT lifetime in seconds (exp-now and exp-iat; default 31 days = the longest CF Access session; the account's apps use 730h)")
	flag.Parse()

	if *dataDir == "" {
		log.Fatal("-data-dir is required")
	}
	if err := validateListen(*accessMode, *addr); err != nil {
		log.Fatal(err)
	}
	if *resetRoomName != "" {
		// Offline tool: no listener, no access configuration needed.
		os.Exit(runResetRoom(os.Stdout, *dataDir, *resetRoomName, *resetYes))
	}

	// C1: fail closed on the authentication configuration before touching
	// any state. Every flag of the required mode must be present.
	var access *accessVerifier
	switch *accessMode {
	case accessModeRequired:
		if *accessIssuer == "" || *accessAudience == "" || *accessJWKS == "" {
			log.Fatal("-access-mode required needs -access-issuer, -access-audience and -access-jwks (use -access-mode disabled only for local dev)")
		}
		if *deviceState == "" {
			log.Fatal("-access-mode required needs -device-state: callers are bound to device-policy subjects")
		}
		v, err := newAccessVerifier(*accessIssuer, *accessAudience, *accessJWKS)
		if err != nil {
			log.Fatalf("access verifier: %v", err)
		}
		if *accessMaxLifetimeSeconds > 0 {
			v.maxLifetime = time.Duration(*accessMaxLifetimeSeconds) * time.Second
		}
		access = v
	case accessModeDisabled:
		log.Printf("WARNING: -access-mode disabled: NO caller authentication, any client may act as any device. Local development only.")
	default:
		log.Fatalf("-access-mode must be %q or %q", accessModeRequired, accessModeDisabled)
	}

	// #499: a bad -file-v1-retire-at stops the relay before any state.
	fileV1RetireAtUnix, err := parseFileV1RetireAt(*fileV1RetireAtFlag)
	if err != nil {
		log.Fatal(err)
	}

	db, err := openStore(*dataDir)
	if err != nil {
		log.Fatalf("open store: %v", err)
	}
	defer db.Close()

	// M3b: fail closed at startup — a -device-state that cannot be replayed
	// must stop the relay, not silently run unenforced.
	var devices *devicepolicy.DevicePolicyStore
	if *deviceState != "" {
		st, err := devicepolicy.OpenDevicePolicyStore(*deviceState)
		if err != nil {
			log.Fatalf("open device policy: %v", err)
		}
		info, wire, err := st.Read()
		if err != nil {
			log.Fatalf("device policy chain unreadable (run cmd/native-devices -init first): %v", err)
		}
		log.Printf("device policy enforcement on (revision %d)", info.Revision)
		logPolicyHeadroom(info.Revision, wire.Devices)
		devices = st
	} else {
		log.Printf("WARNING: -device-state not set: membership enforcement is OFF, any device may POST")
	}

	pol := defaultPolicy()
	if *roomBytesCap > 0 {
		pol.RoomBytesCap = *roomBytesCap
	}
	if *roomsMax > 0 {
		pol.RoomsMaxPerDevice = *roomsMax
	}
	if *deviceBytesCap > 0 {
		pol.DeviceBytesCap = *deviceBytesCap
	}
	if *keyPackagesMax > 0 {
		pol.KeyPackagesMaxPerDevice = *keyPackagesMax
	}
	if *keyPackageTTL > 0 {
		pol.KeyPackageTTLSeconds = *keyPackageTTL
	}
	if *lobbyKeyPackagesMax > 0 {
		pol.LobbyKeyPackagesMaxPerDevice = *lobbyKeyPackagesMax
	}
	if *lobbyKeyPackageTTL > 0 {
		pol.LobbyKeyPackageTTLSeconds = *lobbyKeyPackageTTL
	}
	if *keepEpochs > 0 {
		pol.CommitWelcomeKeepEpochs = *keepEpochs
	}
	if *appEventTTL > 0 {
		pol.AppEventTTLSeconds = *appEventTTL
	}
	if *removedGrace > 0 {
		pol.RemovedCursorGraceSeconds = *removedGrace
	}
	if *hardMaxEpochs > 0 {
		pol.CommitWelcomeHardMaxEpochs = *hardMaxEpochs
	}
	pol.FileV1RetireAtUnix = fileV1RetireAtUnix
	if pol.FileV1RetireAtUnix == 0 {
		log.Printf("WARNING: -file-v1-retire-at off: new file-v1 attachment posts are still accepted (#499)")
	} else {
		log.Printf("file-v1 posts refused (410 file_v1_retired) from %s", time.Unix(pol.FileV1RetireAtUnix, 0).UTC().Format(time.RFC3339))
	}

	relay := &relay{db: db, policy: pol, devices: devices, access: access}
	// #499: blob expiry backstop + orphan/temp file sweep, now and periodically.
	go relay.runBlobSweeper()
	if *apnsTopics != "" {
		relay.pushTopics = map[string]bool{}
		for _, t := range strings.Split(*apnsTopics, ",") {
			if t = strings.TrimSpace(t); !validTopic(t) && !validPackageTopic(t) {
				log.Fatalf("-apns-topics: bad topic %q", t)
			} else {
				relay.pushTopics[t] = true
			}
		}
	}
	if *apnsKey != "" {
		key, err := loadAPNsKey(*apnsKey)
		if err != nil {
			log.Fatal(err)
		}
		sender, err := newAPNsSender(*apnsHost, *apnsTeamID, *apnsKeyID, key, nil)
		if err != nil {
			log.Fatal(err)
		}
		relay.push = sender
		log.Printf("apns push on (host %s)", *apnsHost)
	} else if *apnsTeamID != "" || *apnsKeyID != "" {
		log.Fatal("-apns-team-id/-apns-key-id given without -apns-key")
	}
	if *fcmServiceAccount != "" {
		acct, err := loadFCMServiceAccount(*fcmServiceAccount)
		if err != nil {
			log.Fatal(err)
		}
		sender, err := newFCMSender(acct, fcmDefaultTokenURL, fcmDefaultAPIBase, nil)
		if err != nil {
			log.Fatal(err)
		}
		relay.fcm = sender
		log.Printf("fcm push on (project %s)", acct.projectID)
	}
	if *staticDir != "" {
		root, err := openStaticRoot(*staticDir)
		if err != nil {
			log.Fatal(err)
		}
		defer root.Close()
		relay.staticRoot = root
	}
	if (*handeHost == "") != (*handeDir == "") {
		log.Fatal("-hande-host and -hande-dir must be given together")
	}
	if *handeHost == "" && strings.TrimSpace(*handeFrameSrc) != "" {
		log.Fatal("-hande-frame-src needs -hande-host")
	}
	if *handeHost != "" {
		host := canonicalHost(*handeHost)
		if host == "" {
			log.Fatalf("-hande-host %q: empty host name", *handeHost)
		}
		root, err := openHandeRoot(*handeDir)
		if err != nil {
			log.Fatal(err)
		}
		defer root.Close()
		relay.handeHost = host
		relay.handeRoot = root
		frameSrc, err := parseFrameSrc(*handeFrameSrc)
		if err != nil {
			log.Fatalf("-hande-frame-src: %v", err)
		}
		relay.handeFrameSrc = frameSrc
		if len(frameSrc) > 0 {
			log.Printf("hande web app may embed iframes from %s (CSP frame-src)", strings.Join(frameSrc, " "))
		}
		log.Printf("hande web app served at the root of host %s from %s (unauthenticated assets; /v2/* stays behind the JWT)", host, *handeDir)
	}
	wellKnown, err := newWellKnownDoc(*wellKnownURL, *wellKnownName, relay.handeHost, *wellKnownMinIOS, *wellKnownMinAndroid)
	if err != nil {
		log.Fatal(err)
	}
	if wellKnown != nil {
		relay.wellKnown = wellKnown
		log.Printf("server discovery on: GET %s advertises relay %s (name %q)", wellKnownPath, wellKnown.Relay.BaseURL, wellKnown.Name)
	}
	if *actorOwnersFile != "" {
		if access == nil || devices == nil {
			log.Fatal("-actor-owners needs caller authentication and -device-state (the owner is the caller device's chain actor)")
		}
		relay.owners = newActorOwners(*actorOwnersFile)
		if _, err := relay.owners.snapshot(); err != nil {
			log.Printf("WARNING: %v — the owner nickname route fails closed until the file is fixed", err)
		}
	}
	if *linkPreviewOpen && !*linkPreview {
		log.Fatalf("-link-preview-open needs -link-preview")
	}
	if *linkPreview {
		relay.preview = newLinkPreviewer(nil)
		relay.preview.open = *linkPreviewOpen
		log.Printf("link preview proxy on: GET %s, %s, %s (%d registry sites; no URL paths logged)", previewSitesPath, previewPath, previewImagePath, len(previewSites))
		if relay.preview.open {
			log.Printf("link preview open mode on (#1162): links outside the registry are previewed too (public https only; no host logged)")
		}
	}
	srv := &http.Server{
		Addr:              *addr,
		Handler:           relay.routes(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      60 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	if access != nil {
		log.Printf("caller authentication on (issuer %s, jwks %s)", *accessIssuer, *accessJWKS)
	}
	log.Printf("native-mls v2 relay listening on %s (data-dir %s)", *addr, *dataDir)
	log.Fatal(srv.ListenAndServe())
}

// validateListen refuses the one combination that is never local dev
// (review 2 L): -access-mode disabled — no caller authentication at all —
// on a listener that is not loopback. "" / 0.0.0.0 / :: / a LAN address all
// expose every device to the network; only 127.0.0.0/8, ::1 and
// "localhost" pass.
func validateListen(accessMode, addr string) error {
	if accessMode != accessModeDisabled {
		return nil
	}
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("-addr %q: %v", addr, err)
	}
	if host == "localhost" {
		return nil
	}
	ip := net.ParseIP(host)
	if ip == nil || !ip.IsLoopback() {
		return fmt.Errorf("-access-mode disabled is local development only: -addr must be a loopback address, got %q", addr)
	}
	return nil
}
