// Open link previews (#1162, contract v2 「open」 extension). With
// -link-preview-open the relay also previews links outside the site registry
// (and registry links whose path does not follow the site's rule): any https
// URL with no userinfo, no port other than 443 and a plain DNS host name.
// Every such fetch — the page, each redirect hop and the image — must again
// be such a URL, and the shared transport still refuses to dial non-public
// addresses (previewDialControl: loopback, private, link-local, CGNAT/tailnet,
// multicast, unspecified), so a name resolving inward is never followed.
// Only text/html (UTF-8 or ASCII) pages are read; fields fall back from og:
// to twitter: to <title> / meta description. A bot wall, access-denied, login
// or not-found page that answers 200 gets no card (openBlockedTitleRe). Open fetches log "site=open",
// status and duration only — not even the host, so the relay keeps no record
// of which sites the family shared.
package main

import (
	"context"
	"io"
	"log"
	"mime"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"
)

// previewOpenSite is the pseudo-site of open previews. It is never in the
// registry or the sites list; its id keeps open pages apart in the cache.
var previewOpenSite = &previewSite{id: "open", name: "open"}

var (
	openLabelRe = regexp.MustCompile(`^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$`)
	// openURLRe is the shape of a rebuilt open URL: https, a lower-case
	// dotted host, then an escaped path and optional query with no space,
	// control character, backslash or fragment.
	openURLRe = regexp.MustCompile(`^https://[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?/[^\s\x00-\x1f\x7f\\#]*$`)
	// titleTagRe matches the first <title>…</title>.
	titleTagRe = regexp.MustCompile(`(?is)<title\b[^>]*>(.*?)</title\s*>`)
	// openBlockedTitleRe matches the titles of pages that are not what the
	// link points to — bot walls, access-denied and login pages, "not found"
	// pages served with 200 (#1162 follow-up: 쿠팡 "Sorry! Access denied",
	// 인스타그램 "로그인 • Instagram"). The phrase must be the whole title or be
	// followed only by a separator (• | · - – —, not ":" — subtitles use it)
	// and the site name, so a real title that merely starts with such a word
	// ("로그인 없이 쓰는 …", "Access denied: a novel") still gets a card.
	openBlockedTitleRe = regexp.MustCompile(`(?i)^(?:sorry[!.,]?\s*)?(?:` +
		`access denied|403 forbidden|forbidden|just a moment(?:\.{3}|…)?|attention required!?|` +
		`are you a robot\??|robot check|captcha|security check|verify you are human|` +
		`page not found|404 not found|not found|` +
		`로그인|log ?in|sign ?in|(?:log ?in|sign ?in) to [^•|·–—-]+|` +
		`접근(?:이)? 거부(?:되었습니다|됨)?|접근 권한이 없습니다|보안 확인|비정상적인 접근|페이지를 찾을 수 없습니다\.?` +
		`)\s*[!.]*(?:\s*[•|·–—-].*)?$`)
	// metaCharsetRe finds <meta charset=…> or the charset in a
	// <meta http-equiv="Content-Type" content="…; charset=…">.
	metaCharsetRe = regexp.MustCompile(`(?is)<meta\b[^>]*?\bcharset\s*=\s*["']?\s*([A-Za-z0-9._:-]+)`)
)

// previewMetaCharsetScan bounds the charset scan to the start of the page.
const previewMetaCharsetScan = 64 << 10

// openHost reports a plain DNS host name: lower-case, 1–253 bytes, at least
// two labels of [a-z0-9-] (no leading or trailing '-', 1–63 bytes each) and a
// last label with a letter — so IP literals, "localhost" and other single
// labels are refused here, before any lookup.
func openHost(h string) bool {
	if h == "" || len(h) > 253 {
		return false
	}
	labels := strings.Split(h, ".")
	if len(labels) < 2 {
		return false
	}
	for _, l := range labels {
		if !openLabelRe.MatchString(l) {
			return false
		}
	}
	return strings.ContainsAny(labels[len(labels)-1], "abcdefghijklmnopqrstuvwxyz")
}

// normalizeOpenURL validates an open link (or image / redirect target) and
// returns it re-serialized: https, no userinfo, no port but 443, a plain DNS
// host (openHost), the escaped path ("/" when empty) and query, no fragment,
// at most previewURLMaxBytes.
func normalizeOpenURL(raw string) (string, bool) {
	if raw == "" || len(raw) > previewURLMaxBytes {
		return "", false
	}
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || u.User != nil || u.Opaque != "" {
		return "", false
	}
	if p := u.Port(); p != "" && p != "443" {
		return "", false
	}
	host := strings.ToLower(u.Hostname())
	if !openHost(host) {
		return "", false
	}
	path := u.EscapedPath()
	if path == "" {
		path = "/"
	}
	if !strings.HasPrefix(path, "/") {
		return "", false
	}
	out := "https://" + host + path
	if u.RawQuery != "" {
		out += "?" + u.RawQuery
	}
	// Whole-URL shape check on the rebuilt string (also the CodeQL
	// go/request-forgery barrier for open fetches; the dial check is what
	// keeps them off non-public addresses).
	if len(out) > previewURLMaxBytes || !openURLRe.MatchString(out) {
		return "", false
	}
	return out, true
}

// openPreviewClient: no cookie jar, overall timeout, at most
// previewMaxRedirects redirects and each one only to an open URL.
func openPreviewClient(rt http.RoundTripper) *http.Client {
	return &http.Client{
		Transport: rt,
		Timeout:   previewTimeout,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) > previewMaxRedirects || len(via) == 0 {
				return errPreviewRedirect
			}
			if _, ok := normalizeOpenURL(req.URL.String()); !ok {
				return errPreviewRedirect
			}
			req.Header.Del("Cookie")
			req.Header.Del("Authorization")
			return nil
		},
	}
}

// utf8Charset reports a charset label whose bytes are UTF-8 text as-is.
func utf8Charset(cs string) bool {
	switch strings.ToLower(strings.TrimSpace(cs)) {
	case "utf-8", "utf8", "us-ascii", "ascii":
		return true
	}
	return false
}

// openMeta is what an arbitrary page told us about itself.
type openMeta struct {
	Title, Description, Image, SiteName string
}

// parseOpenMeta reads the meta tags like parseOGMeta, with fallbacks:
// title og:title → twitter:title → <title>, description og:description →
// twitter:description → description, image og:image (…:url, …:secure_url) →
// twitter:image (…:src), site name og:site_name.
func parseOpenMeta(page []byte) openMeta {
	vals := map[string]string{}
	for _, tag := range metaTagRe.FindAllSubmatch(page, -1) {
		var key, content string
		haveContent := false
		for _, a := range metaAttrRe.FindAllSubmatch(tag[1], -1) {
			val := string(a[2]) + string(a[3]) + string(a[4])
			switch strings.ToLower(string(a[1])) {
			case "property", "name":
				if key == "" {
					key = strings.ToLower(strings.TrimSpace(val))
				}
			case "content":
				if !haveContent {
					content, haveContent = val, true
				}
			}
		}
		if !haveContent || key == "" || vals[key] != "" {
			continue
		}
		vals[key] = cleanOGValue(content)
	}
	pick := func(keys ...string) string {
		for _, k := range keys {
			if v := vals[k]; v != "" {
				return v
			}
		}
		return ""
	}
	m := openMeta{
		Title:       pick("og:title", "twitter:title"),
		Description: pick("og:description", "twitter:description", "description"),
		Image:       pick("og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"),
		SiteName:    pick("og:site_name"),
	}
	if m.Title == "" {
		if t := titleTagRe.FindSubmatch(page); t != nil {
			m.Title = cleanOGValue(strings.Join(strings.Fields(string(t[1])), " "))
		}
	}
	return m
}

// fetchOpenPage fetches an open page and extracts its fields. 404 when the
// page is not UTF-8 HTML with a title or description (or the site refused
// with a 4xx), 502 on transport failure or 5xx. The second result is false
// for local refusals (no upstream slot) that must not be cached.
func (p *linkPreviewer) fetchOpenPage(ctx context.Context, canonical string) (previewResult, bool) {
	if !p.acquire(ctx) {
		log.Printf("preview: page site=open busy (no upstream slot)")
		return previewResult{status: http.StatusBadGateway}, false
	}
	defer p.release()
	req, err := http.NewRequestWithContext(context.WithoutCancel(ctx), http.MethodGet, canonical, nil)
	if err != nil {
		return previewResult{status: http.StatusBadGateway}, true
	}
	req.Header.Set("User-Agent", previewUserAgent)
	req.Header.Set("Accept", "text/html,application/xhtml+xml;q=0.9,*/*;q=0.1")
	req.Header.Set("Accept-Language", "ko,en;q=0.8")
	start := time.Now()
	resp, err := p.openClient.Do(req)
	if err != nil {
		log.Printf("preview: page site=open upstream error=%s dur=%s", previewErrClass(err), time.Since(start).Round(time.Millisecond))
		return previewResult{status: http.StatusBadGateway}, true
	}
	defer resp.Body.Close()
	dur := time.Since(start).Round(time.Millisecond)
	if resp.StatusCode != http.StatusOK {
		log.Printf("preview: page site=open upstream status=%d dur=%s", resp.StatusCode, dur)
		if resp.StatusCode >= 400 && resp.StatusCode < 500 {
			return previewResult{status: http.StatusNotFound}, true
		}
		return previewResult{status: http.StatusBadGateway}, true
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, previewPageMaxBytes))
	if err != nil {
		log.Printf("preview: page site=open upstream read error=%s dur=%s", previewErrClass(err), dur)
		return previewResult{status: http.StatusBadGateway}, true
	}
	ct := resp.Header.Get("Content-Type")
	if ct == "" {
		ct = http.DetectContentType(body)
	}
	mt, params, err := mime.ParseMediaType(ct)
	if err != nil || (mt != "text/html" && mt != "application/xhtml+xml") {
		log.Printf("preview: page site=open upstream status=200 not html dur=%s", dur)
		return previewResult{status: http.StatusNotFound}, true
	}
	// The HTTP charset wins; otherwise the page's own <meta charset>. Text in
	// any other encoding would come out garbled, so there is no card.
	cs, declared := params["charset"]
	if !declared {
		head := body
		if len(head) > previewMetaCharsetScan {
			head = head[:previewMetaCharsetScan]
		}
		if m := metaCharsetRe.FindSubmatch(head); m != nil {
			cs, declared = string(m[1]), true
		}
	}
	if declared && !utf8Charset(cs) {
		log.Printf("preview: page site=open upstream status=200 charset refused dur=%s", dur)
		return previewResult{status: http.StatusNotFound}, true
	}
	log.Printf("preview: page site=open upstream status=200 dur=%s", dur)
	m := parseOpenMeta(body)
	if m.Title == "" && m.Description == "" {
		return previewResult{status: http.StatusNotFound}, true
	}
	if openBlockedTitleRe.MatchString(m.Title) {
		log.Printf("preview: page site=open upstream status=200 blocked page")
		return previewResult{status: http.StatusNotFound}, true
	}
	final := resp.Request.URL
	res := previewResult{status: http.StatusOK, title: m.Title, description: m.Description, siteName: m.SiteName}
	if res.siteName == "" {
		res.siteName = strings.TrimPrefix(strings.ToLower(final.Hostname()), "www.")
	}
	if m.Image != "" {
		if ref, err := url.Parse(m.Image); err == nil {
			if img, ok := normalizeOpenURL(final.ResolveReference(ref).String()); ok {
				res.image = previewImagePath + "?u=" + url.QueryEscape(img)
			}
		}
	}
	return res, true
}
