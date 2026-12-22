package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestNormalizeOpenURL(t *testing.T) {
	good := map[string]string{
		"https://example.com":                         "https://example.com/",
		"https://Example.CO.KR/a/b?x=1&y=%EA%B0%80#f": "https://example.co.kr/a/b?x=1&y=%EA%B0%80",
		"HTTPS://example.com:443/p":                   "https://example.com/p",
		"https://xn--3e0b707e.xn--3e0b707e/":          "https://xn--3e0b707e.xn--3e0b707e/",
		"https://a-b.c-d.example/%ED%95%9C":           "https://a-b.c-d.example/%ED%95%9C",
		"https://www.youtube.com/@channel":            "https://www.youtube.com/@channel",
	}
	for in, want := range good {
		got, ok := normalizeOpenURL(in)
		if !ok || got != want {
			t.Errorf("normalizeOpenURL(%q) = %q, %v; want %q", in, got, ok, want)
		}
	}
	for _, b := range []string{
		"", "http://example.com/", "ftp://example.com/", "https://u@example.com/", "https://u:p@example.com/",
		"https://example.com:8443/", "https://1.2.3.4/", "https://[::1]/", "https://localhost/", "https://intranet/",
		"https://a_b.com/", "https://-a.com/", "https://a-.com/", "https://example.123/", "https:///path",
		"https:example.com", "//example.com/", "https://" + strings.Repeat("a", 64) + ".com/",
		"https://example.com/" + strings.Repeat("a", previewURLMaxBytes),
	} {
		if got, ok := normalizeOpenURL(b); ok {
			t.Errorf("normalizeOpenURL(%q) accepted as %q", b, got)
		}
	}
}

func TestParseOpenMetaFallbacks(t *testing.T) {
	page := []byte(`<html><head><title>
	  Plain   title &amp; more </title>
<meta name="description" content="meta desc">
<meta name="twitter:image" content="/img/t.png">
</head></html>`)
	m := parseOpenMeta(page)
	if m.Title != "Plain title & more" || m.Description != "meta desc" || m.Image != "/img/t.png" || m.SiteName != "" {
		t.Fatalf("fallbacks: %+v", m)
	}
	page = []byte(`<meta property="og:title" content="OG"><meta name="twitter:title" content="TW"><title>T</title>
<meta property="og:site_name" content="Site">`)
	if m := parseOpenMeta(page); m.Title != "OG" || m.SiteName != "Site" {
		t.Fatalf("og first: %+v", m)
	}
}

// openSrv is newPreviewRelay with -link-preview-open set to open.
func openSrv(t *testing.T, upstream http.Handler, open bool) (string, *fakeUpstream) {
	t.Helper()
	r, srv, fake := newPreviewRelay(t, upstream)
	r.preview.open = open
	return srv.URL, fake
}

func openGet(t *testing.T, base, path string) (*http.Response, []byte) {
	t.Helper()
	resp, err := http.Get(base + path)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp, b
}

func TestPreviewOpenOffByDefault(t *testing.T) {
	base, fake := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, ogPage("t", "d", ""))
	}), false)
	if resp, body := openGet(t, base, previewQuery("https://example.com/a")); resp.StatusCode != 400 {
		t.Fatalf("open link with open off: %d %s", resp.StatusCode, body)
	}
	if resp, _ := openGet(t, base, previewImagePath+"?u="+url.QueryEscape("https://cdn.example.net/a.png")); resp.StatusCode != 400 {
		t.Fatalf("open image with open off: %d", resp.StatusCode)
	}
	_, body := openGet(t, base, previewSitesPath)
	if bytes.Contains(body, []byte(`"open"`)) {
		t.Fatalf("sites body with open off: %s", body)
	}
	if fake.count() != 0 {
		t.Fatalf("upstream reached: %d", fake.count())
	}
}

func TestPreviewOpenSitesBody(t *testing.T) {
	base, _ := openSrv(t, http.NotFoundHandler(), true)
	resp, body := openGet(t, base, previewSitesPath)
	var doc struct {
		Version int               `json:"version"`
		Open    bool              `json:"open"`
		Sites   []json.RawMessage `json:"sites"`
	}
	if resp.StatusCode != 200 || json.Unmarshal(body, &doc) != nil || doc.Version != 2 || !doc.Open || len(doc.Sites) != len(previewSites) {
		t.Fatalf("sites body: %d %s", resp.StatusCode, body)
	}
}

func TestPreviewOpenFetch(t *testing.T) {
	var logs bytes.Buffer
	captureLog(t, &logs)
	base, fake := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Host + r.URL.Path {
		case "www.example.com/news/1":
			io.WriteString(w, `<html><head><meta property="og:title" content="Hello &amp; welcome">`+
				`<meta property="og:description" content="Body">`+
				`<meta property="og:site_name" content="Example News">`+
				`<meta property="og:image" content="/img/a.png?w=1"></head></html>`)
		case "plain.example.org/":
			io.WriteString(w, `<html><head><title>Plain</title><meta name="twitter:image" content="//cdn.example.net/b.jpg"></head></html>`)
		case "cdn.example.net/b.jpg":
			w.Header().Set("Content-Type", "image/jpeg")
			w.Write([]byte("jpegbytes"))
		default:
			http.NotFound(w, r)
		}
	}), true)

	resp, body := openGet(t, base, previewQuery("https://WWW.example.com/news/1#frag"))
	var got previewResponse
	if resp.StatusCode != 200 || json.Unmarshal(body, &got) != nil {
		t.Fatalf("open page: %d %s", resp.StatusCode, body)
	}
	wantImg := previewImagePath + "?u=" + url.QueryEscape("https://www.example.com/img/a.png?w=1")
	if got.URL != "https://www.example.com/news/1" || got.Site != "Example News" || got.Title != "Hello & welcome" ||
		got.Description != "Body" || got.Image == nil || *got.Image != wantImg {
		t.Fatalf("open page body: %s", body)
	}
	req := fake.requests()[0]
	if req.scheme != "https" || req.header.Get("User-Agent") != previewUserAgent || req.header.Get("Cookie") != "" || req.header.Get("Authorization") != "" {
		t.Fatalf("upstream request: %+v", req)
	}

	// Fallbacks: <title>, site name = host without www., protocol-relative image.
	resp, body = openGet(t, base, previewQuery("https://plain.example.org"))
	if resp.StatusCode != 200 || !bytes.Contains(body, []byte(`"site":"plain.example.org"`)) || !bytes.Contains(body, []byte(`"title":"Plain"`)) ||
		!bytes.Contains(body, []byte(url.QueryEscape("https://cdn.example.net/b.jpg"))) {
		t.Fatalf("fallback page: %d %s", resp.StatusCode, body)
	}
	// The open image route serves that image.
	resp, img := openGet(t, base, previewImagePath+"?u="+url.QueryEscape("https://cdn.example.net/b.jpg"))
	if resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "image/jpeg" || string(img) != "jpegbytes" {
		t.Fatalf("open image: %d %q", resp.StatusCode, img)
	}
	// Cached: a second ask does not reach upstream.
	n := fake.count()
	openGet(t, base, previewQuery("https://www.example.com/news/1"))
	if fake.count() != n {
		t.Fatalf("open page not cached")
	}
	// Open fetches never log the host or path.
	for _, leak := range []string{"example.com", "example.org", "example.net", "/news/1"} {
		if strings.Contains(logs.String(), leak) {
			t.Fatalf("log leaks %q:\n%s", leak, logs.String())
		}
	}
	if !strings.Contains(logs.String(), "preview: page site=open upstream status=200") || !strings.Contains(logs.String(), "preview: image upstream host=open status=200") {
		t.Fatalf("expected open log lines:\n%s", logs.String())
	}
}

func TestPreviewOpenRefusals(t *testing.T) {
	base, _ := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/pdf":
			w.Header().Set("Content-Type", "application/pdf")
			io.WriteString(w, "%PDF")
		case "/unknown-charset-header":
			w.Header().Set("Content-Type", "text/html; charset=x-made-up")
			io.WriteString(w, ogPage("t", "d", ""))
		case "/unknown-charset-meta":
			w.Header().Set("Content-Type", "text/html")
			io.WriteString(w, `<html><head><meta http-equiv="Content-Type" content="text/html; charset=x-made-up">`+ogPage("t", "d", ""))
		case "/utf8-meta":
			w.Header().Set("Content-Type", "text/html")
			io.WriteString(w, `<meta charset="UTF-8">`+ogPage("t", "", ""))
		case "/empty":
			io.WriteString(w, "<html><head></head><body>nothing</body></html>")
		case "/forbidden":
			http.Error(w, "no bots", http.StatusForbidden)
		case "/broken":
			http.Error(w, "oops", http.StatusInternalServerError)
		case "/to-http":
			http.Redirect(w, r, "http://example.com/x", http.StatusFound)
		case "/to-port":
			http.Redirect(w, r, "https://example.com:8443/x", http.StatusFound)
		case "/to-ip":
			http.Redirect(w, r, "https://10.0.0.1/x", http.StatusFound)
		case "/to-other":
			http.Redirect(w, r, "https://other.example.net/landing", http.StatusFound)
		case "/landing":
			io.WriteString(w, ogPage("Landed", "", ""))
		case "/loop":
			http.Redirect(w, r, "/loop", http.StatusFound)
		case "/bad-image":
			io.WriteString(w, ogPage("t", "", "https://cdn.example.net:8443/a.png"))
		case "/not-image.png":
			w.Header().Set("Content-Type", "text/html")
			io.WriteString(w, "<html>")
		default:
			http.NotFound(w, r)
		}
	}), true)
	for path, want := range map[string]int{
		"/pdf": 404, "/unknown-charset-header": 404, "/unknown-charset-meta": 404, "/utf8-meta": 200, "/empty": 404,
		"/forbidden": 404, "/broken": 502, "/to-http": 502, "/to-port": 502, "/to-ip": 502, "/to-other": 200, "/loop": 502,
	} {
		resp, body := openGet(t, base, previewQuery("https://example.com"+path))
		if resp.StatusCode != want {
			t.Errorf("%s: %d %s (want %d)", path, resp.StatusCode, body, want)
		}
	}
	// An og:image that is not an open URL is dropped (card without image).
	if resp, body := openGet(t, base, previewQuery("https://example.com/bad-image")); resp.StatusCode != 200 || !bytes.Contains(body, []byte(`"image":null`)) {
		t.Errorf("bad image: %d %s", resp.StatusCode, body)
	}
	// Bad open links and images are refused before any fetch.
	for _, link := range []string{"http://example.com/", "https://1.2.3.4/", "https://localhost/", "https://example.com:8443/"} {
		if resp, _ := openGet(t, base, previewQuery(link)); resp.StatusCode != 400 {
			t.Errorf("%s: %d (want 400)", link, resp.StatusCode)
		}
		if resp, _ := openGet(t, base, previewImagePath+"?u="+url.QueryEscape(link)); resp.StatusCode != 400 {
			t.Errorf("image %s: %d (want 400)", link, resp.StatusCode)
		}
	}
	// A non-image response on the open image route is refused.
	if resp, _ := openGet(t, base, previewImagePath+"?u="+url.QueryEscape("https://example.com/not-image.png")); resp.StatusCode != 502 {
		t.Errorf("non-image: %d (want 502)", resp.StatusCode)
	}
}

// A page that declares another encoding is converted to UTF-8 before it is read
// (#1179). The bytes below come from Python's codecs, not from the Go encoder.
func TestPreviewOpenCharsets(t *testing.T) {
	const (
		court     = "\xb4\xeb\xb9\xfd\xbf\xf8"                          // 대법원 (EUC-KR)
		courtDesc = "\xb4\xeb\xc7\xd1\xb9\xce\xb1\xb9 \xb9\xfd\xbf\xf8" // 대한민국 법원 (EUC-KR)
		login     = "\xb7\xce\xb1\xd7\xc0\xce"                          // 로그인 (EUC-KR)
		cp949Only = "\x8c\x63\xb9\xe6\xb0\xa2\xc7\xcf"                  // 똠방각하 — 똠 is in code page 949 only
		kakaku    = "\x89\xbf\x8a\x69.com \x8d\xc5\x88\xc0\x92\x6c"     // 価格.com 最安値 (Shift_JIS)
	)
	cases := map[string]struct {
		ctype, page string
		title, desc string // want; no title = no card (404)
	}{
		"/header":      {"text/html; charset=euc-kr", ogPage(court, courtDesc, ""), "대법원", "대한민국 법원"},
		"/meta":        {"text/html", `<meta http-equiv="Content-Type" content="text/html; charset=EUC-KR">` + ogPage(court, courtDesc, ""), "대법원", "대한민국 법원"},
		"/title":       {"text/html; charset=ks_c_5601-1987", "<title>" + court + " &amp; " + court + "</title>", "대법원 & 대법원", ""},
		"/ms949":       {"text/html;charset=MS949", ogPage(cp949Only, "", ""), "똠방각하", ""},
		"/cp949":       {"text/html", `<meta charset="cp949">` + ogPage(cp949Only, "", ""), "똠방각하", ""},
		"/sjis":        {"text/html; charset=Shift_JIS", ogPage(kakaku, "", ""), "価格.com 最安値", ""},
		"/latin1":      {"text/html; charset=ISO-8859-1", ogPage("Caf\xe9", "", ""), "Café", ""},
		"/header-wins": {"text/html; charset=utf-8", `<meta charset="euc-kr">` + ogPage("가족", "", ""), "가족", ""},
		"/empty-label": {`text/html; charset=""`, `<meta charset="euc-kr">` + ogPage(court, "", ""), "대법원", ""},
		"/bom":         {"text/html", "\xef\xbb\xbf" + `<meta charset="euc-kr">` + ogPage("가족", "", ""), "가족", ""},
		// The page is cut at previewPageMaxBytes in the middle of a two-byte character.
		"/cut": {"text/html; charset=euc-kr", ogPage(court, "", "") + strings.Repeat(" ", 1-len(ogPage(court, "", ""))%2) + strings.Repeat("\xb0\xa1", previewPageMaxBytes/2), "대법원", ""},
		// The blocked-page rule reads the converted title.
		"/login": {"text/html; charset=euc-kr", ogPage(login, "", ""), "", ""},
	}
	var logs bytes.Buffer
	captureLog(t, &logs)
	base, _ := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c := cases[r.URL.Path]
		w.Header().Set("Content-Type", c.ctype)
		io.WriteString(w, c.page)
	}), true)
	for path, c := range cases {
		resp, body := openGet(t, base, previewQuery("https://example.com"+path))
		if c.title == "" {
			if resp.StatusCode != 404 {
				t.Errorf("%s: %d %s (want 404)", path, resp.StatusCode, body)
			}
			continue
		}
		var got previewResponse
		if resp.StatusCode != 200 || json.Unmarshal(body, &got) != nil || got.Title != c.title || got.Description != c.desc {
			t.Errorf("%s: %d %s (want title %q, description %q)", path, resp.StatusCode, body, c.title, c.desc)
		}
	}
	// The log says that a page was converted, not from what.
	if !strings.Contains(logs.String(), "preview: page site=open upstream status=200 charset converted dur=") {
		t.Errorf("no conversion line:\n%s", logs.String())
	}
	for _, leak := range []string{"euc-kr", "EUC-KR", "949", "example.com"} {
		if strings.Contains(logs.String(), leak) {
			t.Errorf("log leaks %q:\n%s", leak, logs.String())
		}
	}
}

// An image written with http:// is asked for over https at the same address;
// everything else about an open URL still holds (#1179).
func TestOpenImageURL(t *testing.T) {
	page, err := url.Parse("https://www.example.com/news/1")
	if err != nil {
		t.Fatal(err)
	}
	for in, want := range map[string]string{
		"http://cdn.example.net/a.png?w=1":    "https://cdn.example.net/a.png?w=1",
		"HTTP://CDN.example.net:80/a.png":     "https://cdn.example.net/a.png",
		"https://cdn.example.net/a.png":       "https://cdn.example.net/a.png",
		"//cdn.example.net/a.png":             "https://cdn.example.net/a.png",
		"/img/a.png":                          "https://www.example.com/img/a.png",
		"http://cdn.example.net:8080/a.png":   "",
		"http://cdn.example.net:443/a.png":    "",
		"http://10.0.0.1/a.png":               "",
		"http://[::1]/a.png":                  "",
		"http://localhost/a.png":              "",
		"http://user@cdn.example.net/a.png":   "",
		"ftp://cdn.example.net/a.png":         "",
		"data:image/png;base64,AAAA":          "",
		"http://cdn.example.net/%zz/bad.png":  "",
		"https://cdn.example.net:8443/a.png":  "",
		"http://cdn.example.net:80:80/a.png":  "",
		"javascript:alert(1)//http://a.b/c.d": "",
	} {
		if got, ok := openImageURL(page, in); got != want || ok != (want != "") {
			t.Errorf("openImageURL(%q) = %q, %v; want %q", in, got, ok, want)
		}
	}

	// End to end: the card names the https address and the relay asks for it over https.
	base, fake := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Host == "cdn.example.net" {
			w.Header().Set("Content-Type", "image/png")
			io.WriteString(w, "pngbytes")
			return
		}
		io.WriteString(w, ogPage("t", "", "http://cdn.example.net/a.png"))
	}), true)
	resp, body := openGet(t, base, previewQuery("https://www.example.com/news/1"))
	var card previewResponse
	if resp.StatusCode != 200 || json.Unmarshal(body, &card) != nil || card.Image == nil {
		t.Fatalf("card: %d %s", resp.StatusCode, body)
	}
	if resp, img := openGet(t, base, *card.Image); resp.StatusCode != 200 || string(img) != "pngbytes" {
		t.Fatalf("image: %d %q", resp.StatusCode, img)
	}
	for _, r := range fake.requests() {
		if r.scheme != "https" {
			t.Errorf("upstream asked over %s: %s%s", r.scheme, r.host, r.path)
		}
	}
}

// Registry links keep their site rule; off-rule and link-only registry links
// go open.
func TestPreviewOpenRegistryRouting(t *testing.T) {
	base, fake := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, ogPage("t "+r.URL.Host+r.URL.Path, "", ""))
	}), true)
	resp, body := openGet(t, base, previewQuery("https://twitter.com/jack/status/20?s=1"))
	if resp.StatusCode != 200 || !bytes.Contains(body, []byte(`"site":"X"`)) || !bytes.Contains(body, []byte(`"url":"https://x.com/jack/status/20"`)) {
		t.Fatalf("registry rule: %d %s", resp.StatusCode, body)
	}
	resp, body = openGet(t, base, previewQuery("https://www.youtube.com/@chan"))
	if resp.StatusCode != 200 || !bytes.Contains(body, []byte(`"site":"youtube.com"`)) || !bytes.Contains(body, []byte(`"url":"https://www.youtube.com/@chan"`)) {
		t.Fatalf("off-rule registry link: %d %s", resp.StatusCode, body)
	}
	resp, body = openGet(t, base, previewQuery("https://www.threads.net/@someone/post/abc"))
	if resp.StatusCode != 200 || !bytes.Contains(body, []byte(`"site":"threads.net"`)) {
		t.Fatalf("link-only registry site: %d %s", resp.StatusCode, body)
	}
	hosts := []string{}
	for _, r := range fake.requests() {
		hosts = append(hosts, r.host+r.path)
	}
	want := []string{"x.com/jack/status/20", "www.youtube.com/@chan", "www.threads.net/@someone/post/abc"}
	if strings.Join(hosts, ",") != strings.Join(want, ",") {
		t.Fatalf("upstream fetches %v, want %v", hosts, want)
	}
}

// Bot walls, access-denied, login and not-found pages answering 200 get no
// card; real titles that only start with such a word still do (#1162 follow-up).
func TestOpenBlockedTitles(t *testing.T) {
	for _, b := range []string{
		"Sorry! Access denied", "Access Denied", "403 Forbidden", "Forbidden", "Just a moment...", "Just a moment…",
		"Attention Required! | Cloudflare", "Are you a robot?", "Robot Check", "Security check", "Verify you are human",
		"Page Not Found", "404 Not Found - Example", "로그인 • Instagram", "로그인", "Login - Example", "Log in | Example",
		"Sign in to GitHub · GitHub", "Sign In", "접근이 거부되었습니다", "접근 거부", "접근 권한이 없습니다", "보안 확인",
		"비정상적인 접근", "페이지를 찾을 수 없습니다.",
	} {
		if !openBlockedTitleRe.MatchString(b) {
			t.Errorf("not blocked: %q", b)
		}
	}
	for _, g := range []string{
		"연합뉴스", "로그인 없이 쓰는 앱 추천", "Instagram에서 로그인하는 법", "How to sign in faster", "Login screen design ideas",
		"The New York Times - Breaking News", "Forbidden City tour", "Access denied: a novel", "Not found yet — a podcast",
		"티스토리", "네이버 공식블로그 : 네이버 블로그", "iPhone", "",
	} {
		if openBlockedTitleRe.MatchString(g) {
			t.Errorf("blocked a real title: %q", g)
		}
	}
}

func TestPreviewOpenBlockedPage(t *testing.T) {
	base, _ := openSrv(t, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/denied":
			io.WriteString(w, "<html><head><title>Sorry! Access denied</title></head></html>")
		case "/login":
			io.WriteString(w, ogPage("로그인 • Instagram", "Instagram에 로그인하세요", "https://cdn.example.net/a.png"))
		case "/ok":
			io.WriteString(w, ogPage("로그인 없이 쓰는 앱 추천", "", ""))
		}
	}), true)
	for path, want := range map[string]int{"/denied": 404, "/login": 404, "/ok": 200} {
		if resp, body := openGet(t, base, previewQuery("https://example.com"+path)); resp.StatusCode != want {
			t.Errorf("%s: %d %s (want %d)", path, resp.StatusCode, body, want)
		}
	}
}
