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
	c, err := parseFlags(flag.CommandLine, os.Args[1:])
	if err != nil {
		log.Fatal(err)
	}

	// C1: fail closed on the configuration before touching any state.
	if err := c.validate(); err != nil {
		log.Fatal(err)
	}
	if c.resetRoomName != "" {
		// Offline tool: no listener, no access configuration needed.
		os.Exit(runResetRoom(os.Stdout, c.dataDir, c.resetRoomName, c.resetYes))
	}

	var access *accessVerifier
	if c.accessMode == accessModeRequired {
		v, err := newAccessVerifier(c.accessIssuer, c.accessAudience, c.accessJWKS)
		if err != nil {
			log.Fatalf("access verifier: %v", err)
		}
		if c.accessMaxLifetimeSeconds > 0 {
			v.maxLifetime = time.Duration(c.accessMaxLifetimeSeconds) * time.Second
		}
		access = v
	} else {
		log.Printf("WARNING: -access-mode disabled: NO caller authentication, any client may act as any device. Local development only.")
	}

	// #499: a bad -file-v1-retire-at stops the relay before any state.
	fileV1RetireAtUnix, err := parseFileV1RetireAt(c.fileV1RetireAt)
	if err != nil {
		log.Fatal(err)
	}

	db, err := openStore(c.dataDir)
	if err != nil {
		log.Fatalf("open store: %v", err)
	}
	defer db.Close()

	// M3b: fail closed at startup — a -device-state that cannot be replayed
	// must stop the relay, not silently run unenforced.
	var devices *devicepolicy.DevicePolicyStore
	if c.deviceState != "" {
		st, err := devicepolicy.OpenDevicePolicyStore(c.deviceState)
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

	pol := c.policy()
	pol.FileV1RetireAtUnix = fileV1RetireAtUnix
	if pol.FileV1RetireAtUnix == 0 {
		log.Printf("WARNING: -file-v1-retire-at off: new file-v1 attachment posts are still accepted (#499)")
	} else {
		log.Printf("file-v1 posts refused (410 file_v1_retired) from %s", time.Unix(pol.FileV1RetireAtUnix, 0).UTC().Format(time.RFC3339))
	}

	relay := &relay{db: db, policy: pol, devices: devices, access: access}
	// #499: blob expiry backstop + orphan/temp file sweep, now and periodically.
	go relay.runBlobSweeper()
	topics, err := parsePushTopics(c.apnsTopics)
	if err != nil {
		log.Fatal(err)
	}
	relay.pushTopics = topics
	if err := c.validateAPNs(); err != nil {
		log.Fatal(err)
	}
	if c.apnsKey != "" {
		key, err := loadAPNsKey(c.apnsKey)
		if err != nil {
			log.Fatal(err)
		}
		sender, err := newAPNsSender(c.apnsHost, c.apnsTeamID, c.apnsKeyID, key, nil)
		if err != nil {
			log.Fatal(err)
		}
		relay.push = sender
		log.Printf("apns push on (host %s)", c.apnsHost)
	}
	if c.fcmServiceAccount != "" {
		acct, err := loadFCMServiceAccount(c.fcmServiceAccount)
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
	if c.staticDir != "" {
		root, err := openStaticRoot(c.staticDir)
		if err != nil {
			log.Fatal(err)
		}
		defer root.Close()
		relay.staticRoot = root
	}
	if err := c.validateHande(); err != nil {
		log.Fatal(err)
	}
	if c.handeHost != "" {
		host := canonicalHost(c.handeHost)
		root, err := openHandeRoot(c.handeDir)
		if err != nil {
			log.Fatal(err)
		}
		defer root.Close()
		relay.handeHost = host
		relay.handeRoot = root
		frameSrc, err := parseFrameSrc(c.handeFrameSrc)
		if err != nil {
			log.Fatalf("-hande-frame-src: %v", err)
		}
		relay.handeFrameSrc = frameSrc
		if len(frameSrc) > 0 {
			log.Printf("hande web app may embed iframes from %s (CSP frame-src)", strings.Join(frameSrc, " "))
		}
		log.Printf("hande web app served at the root of host %s from %s (unauthenticated assets; /v2/* stays behind the JWT)", host, c.handeDir)
	}
	wellKnown, err := newWellKnownDoc(c.wellKnownURL, c.wellKnownName, relay.handeHost, c.wellKnownMinIOS, c.wellKnownMinAndroid)
	if err != nil {
		log.Fatal(err)
	}
	if wellKnown != nil {
		relay.wellKnown = wellKnown
		log.Printf("server discovery on: GET %s advertises relay %s (name %q)", wellKnownPath, wellKnown.Relay.BaseURL, wellKnown.Name)
	}
	if err := c.validateActorOwners(); err != nil {
		log.Fatal(err)
	}
	if c.actorOwnersFile != "" {
		relay.owners = newActorOwners(c.actorOwnersFile)
		if _, err := relay.owners.snapshot(); err != nil {
			log.Printf("WARNING: %v — the owner nickname route fails closed until the file is fixed", err)
		}
	}
	if err := c.validateLinkPreview(); err != nil {
		log.Fatal(err)
	}
	if c.linkPreview {
		relay.preview = newLinkPreviewer(nil)
		relay.preview.open = c.linkPreviewOpen
		log.Printf("link preview proxy on: GET %s, %s, %s (%d registry sites; no URL paths logged)", previewSitesPath, previewPath, previewImagePath, len(previewSites))
		if relay.preview.open {
			log.Printf("link preview open mode on (#1162): links outside the registry are previewed too (public https only; no host logged)")
		}
	}
	srv := &http.Server{
		Addr:              c.addr,
		Handler:           relay.routes(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      60 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	if access != nil {
		log.Printf("caller authentication on (issuer %s, jwks %s)", c.accessIssuer, c.accessJWKS)
	}
	log.Printf("native-mls v2 relay listening on %s (data-dir %s)", c.addr, c.dataDir)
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
