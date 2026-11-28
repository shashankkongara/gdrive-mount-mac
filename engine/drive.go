package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"golang.org/x/oauth2"
)

// Node is a file or folder in the Drive tree.
type Node struct {
	ID    string
	Name  string
	IsDir bool
	Size  int64
	MTime time.Time
}

// Drive talks to the Google Drive v3 REST API.
type Drive struct {
	client  *http.Client
	apiBase string
	driveID string // shared drive ID ("" for My Drive / folder)
	rootID  string
}

var (
	errRateLimit = errors.New("drive: rate limited")
	errNotFound  = errors.New("not found")
)

type httpError struct {
	code int
	body string
}

func (e *httpError) Error() string { return fmt.Sprintf("drive: HTTP %d: %s", e.code, e.body) }

// fatal errors are not worth retrying.
func isFatal(err error) bool {
	var he *httpError
	if errors.As(err, &he) {
		return he.code == 401 || he.code == 404 || he.code == 416 ||
			(he.code == 403 && !strings.Contains(he.body, "rateLimit"))
	}
	return false
}

func classify(code int, body []byte) error {
	b := string(body)
	if code == 429 || (code == 403 && (strings.Contains(b, "rateLimitExceeded") || strings.Contains(b, "userRateLimitExceeded"))) {
		return errRateLimit
	}
	if len(b) > 300 {
		b = b[:300]
	}
	return &httpError{code: code, body: strings.TrimSpace(b)}
}

// newTransport returns an HTTP/1.1 transport. HTTP/2 multiplexes every request
// onto ONE connection, so a single slow Google front-end would throttle all
// parallel downloads; with HTTP/1.1 each worker gets its own connection.
func newTransport() *http.Transport {
	return &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		DialContext:           (&net.Dialer{Timeout: 10 * time.Second, KeepAlive: 30 * time.Second}).DialContext,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 30 * time.Second,
		MaxIdleConns:          64,
		MaxIdleConnsPerHost:   32,
		IdleConnTimeout:       90 * time.Second,
		ForceAttemptHTTP2:     false,
		TLSNextProto:          map[string]func(string, *tls.Conn) http.RoundTripper{},
	}
}

// ---- rclone.conf reading --------------------------------------------------

type remoteConf map[string]string

func readRcloneConf(path, remote string) (remoteConf, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	conf := remoteConf{}
	in := false
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 1<<20), 1<<20)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			in = line[1:len(line)-1] == remote
			continue
		}
		if !in || line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if k, v, ok := strings.Cut(line, "="); ok {
			conf[strings.TrimSpace(k)] = strings.TrimSpace(v)
		}
	}
	if len(conf) == 0 {
		return nil, fmt.Errorf("remote [%s] not found in %s", remote, path)
	}
	return conf, sc.Err()
}

func newDriveFromConf(c remoteConf) (*Drive, error) {
	var tok struct {
		AccessToken  string    `json:"access_token"`
		TokenType    string    `json:"token_type"`
		RefreshToken string    `json:"refresh_token"`
		Expiry       time.Time `json:"expiry"`
	}
	if err := json.Unmarshal([]byte(c["token"]), &tok); err != nil {
		return nil, fmt.Errorf("bad token in config: %w", err)
	}
	if c["client_id"] == "" {
		return nil, errors.New("config has no client_id (run set-client-id.sh)")
	}
	oc := &oauth2.Config{
		ClientID:     c["client_id"],
		ClientSecret: c["client_secret"],
		Endpoint: oauth2.Endpoint{
			AuthURL:   "https://accounts.google.com/o/oauth2/auth",
			TokenURL:  "https://oauth2.googleapis.com/token",
			AuthStyle: oauth2.AuthStyleInParams,
		},
		Scopes: []string{"https://www.googleapis.com/auth/drive.readonly"},
	}
	base := &http.Client{Transport: newTransport()}
	ctx := context.WithValue(context.Background(), oauth2.HTTPClient, base)
	ts := oc.TokenSource(ctx, &oauth2.Token{
		AccessToken: tok.AccessToken, TokenType: tok.TokenType,
		RefreshToken: tok.RefreshToken, Expiry: tok.Expiry,
	})
	d := &Drive{
		client:  oauth2.NewClient(ctx, ts),
		apiBase: "https://www.googleapis.com",
		driveID: c["team_drive"],
		rootID:  c["root_folder_id"],
	}
	if d.rootID == "" {
		if d.driveID != "" {
			d.rootID = d.driveID
		} else {
			d.rootID = "root"
		}
	}
	return d, nil
}

// ---- API calls ------------------------------------------------------------

func (d *Drive) getJSON(ctx context.Context, u string, out any) error {
	var last error
	for attempt := 0; attempt < 6; attempt++ {
		if attempt > 0 {
			backoff(attempt, last)
		}
		req, _ := http.NewRequestWithContext(ctx, "GET", u, nil)
		resp, err := d.client.Do(req)
		if err != nil {
			last = err
			continue
		}
		body, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		if err != nil {
			last = err
			continue
		}
		if resp.StatusCode != 200 {
			last = classify(resp.StatusCode, body)
			if isFatal(last) {
				return last
			}
			continue
		}
		return json.Unmarshal(body, out)
	}
	return last
}

func backoff(attempt int, err error) {
	base := 200 * time.Millisecond
	if errors.Is(err, errRateLimit) {
		base = time.Second
	}
	d := base * time.Duration(1<<min(attempt-1, 5))
	time.Sleep(d + time.Duration(rand.Int63n(int64(d/2)+1)))
}

type apiFile struct {
	ID              string    `json:"id"`
	Name            string    `json:"name"`
	MimeType        string    `json:"mimeType"`
	Size            string    `json:"size"`
	ModifiedTime    time.Time `json:"modifiedTime"`
	ShortcutDetails *struct {
		TargetID       string `json:"targetId"`
		TargetMimeType string `json:"targetMimeType"`
	} `json:"shortcutDetails"`
}

const folderMime = "application/vnd.google-apps.folder"

func toNode(f apiFile) *Node {
	n := &Node{ID: f.ID, Name: strings.ReplaceAll(f.Name, "/", "／"), MTime: f.ModifiedTime}
	switch {
	case f.MimeType == folderMime:
		n.IsDir = true
	case f.MimeType == "application/vnd.google-apps.shortcut":
		if f.ShortcutDetails == nil || f.ShortcutDetails.TargetMimeType != folderMime {
			return nil // file shortcuts: skipped (size unknown without an extra call)
		}
		n.ID, n.IsDir = f.ShortcutDetails.TargetID, true
	case strings.HasPrefix(f.MimeType, "application/vnd.google-apps."):
		return nil // Google Docs/Sheets/etc. can't be streamed
	default:
		n.Size, _ = strconv.ParseInt(f.Size, 10, 64)
	}
	if n.Name == "" || n.Name == "." || n.Name == ".." {
		return nil
	}
	return n
}

// List returns the children of a folder.
func (d *Drive) List(ctx context.Context, folderID string) ([]*Node, error) {
	var out []*Node
	token := ""
	for {
		v := url.Values{}
		v.Set("q", fmt.Sprintf("'%s' in parents and trashed=false", folderID))
		v.Set("fields", "nextPageToken,files(id,name,mimeType,size,modifiedTime,shortcutDetails)")
		v.Set("pageSize", "1000")
		v.Set("supportsAllDrives", "true")
		v.Set("includeItemsFromAllDrives", "true")
		if d.driveID != "" {
			v.Set("corpora", "drive")
			v.Set("driveId", d.driveID)
		}
		if token != "" {
			v.Set("pageToken", token)
		}
		var res struct {
			NextPageToken string    `json:"nextPageToken"`
			Files         []apiFile `json:"files"`
		}
		if err := d.getJSON(ctx, d.apiBase+"/drive/v3/files?"+v.Encode(), &res); err != nil {
			return nil, err
		}
		for _, f := range res.Files {
			if n := toNode(f); n != nil {
				out = append(out, n)
			}
		}
		if res.NextPageToken == "" {
			break
		}
		token = res.NextPageToken
	}
	// Drive allows duplicate names; a filesystem doesn't.
	seen := map[string]int{}
	for _, n := range out {
		seen[n.Name]++
		if c := seen[n.Name]; c > 1 {
			ext := ""
			if i := strings.LastIndex(n.Name, "."); i > 0 && !n.IsDir {
				ext = n.Name[i:]
				n.Name = n.Name[:i]
			}
			n.Name = fmt.Sprintf("%s (%d)%s", n.Name, c, ext)
		}
	}
	return out, nil
}

// Range starts a download of bytes [off, off+n) of a file.
func (d *Drive) Range(ctx context.Context, id string, off, n int64) (*http.Response, error) {
	u := d.apiBase + "/drive/v3/files/" + url.PathEscape(id) + "?alt=media&supportsAllDrives=true"
	req, _ := http.NewRequestWithContext(ctx, "GET", u, nil)
	req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", off, off+n-1))
	resp, err := d.client.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode == 206 || (resp.StatusCode == 200 && off == 0) {
		return resp, nil
	}
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	resp.Body.Close()
	return nil, classify(resp.StatusCode, body)
}
