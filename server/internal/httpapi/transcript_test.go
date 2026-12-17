package httpapi_test

import (
	"bytes"
	"compress/gzip"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"

	"blackholecast/server/internal/httpapi"
)

const maxRawTranscript = 5 << 20

func sha(b []byte) string { h := sha256.Sum256(b); return hex.EncodeToString(h[:]) }

// transcriptID is the id a client derives: the SHA-256 of the feed URL, a line feed and the GUID.
func transcriptID(feedURL, guid string) string { return sha([]byte(feedURL + "\n" + guid)) }

func gz(t *testing.T, raw []byte) []byte {
	t.Helper()
	var b bytes.Buffer
	w := gzip.NewWriter(&b)
	if _, err := w.Write(raw); err != nil {
		t.Fatal(err)
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

// vtt is a WebVTT text with a marker that must never reach the logs.
func vtt(marker string) []byte {
	return []byte("WEBVTT\n\n00:00.000 --> 00:02.000\n" + marker + " " + strings.Repeat("hello world ", 50) + "\n")
}

func (e *env) putTranscript(tok, id string, body []byte, hash string) *httptest.ResponseRecorder {
	e.t.Helper()
	req := httptest.NewRequest("PUT", "/v1/transcripts/"+id, bytes.NewReader(body))
	req.RemoteAddr = "192.0.2.10:5555"
	req.Header.Set("Content-Type", "application/octet-stream")
	if tok != "" {
		req.Header.Set("Authorization", "Bearer "+tok)
	}
	if hash != "" {
		req.Header.Set("X-Sha256", hash)
	}
	rec := httptest.NewRecorder()
	e.h.ServeHTTP(rec, req)
	return rec
}

// upload gzips raw and puts it under id with the right hash.
func (e *env) upload(tok, id string, raw []byte) *httptest.ResponseRecorder {
	e.t.Helper()
	return e.putTranscript(tok, id, gz(e.t, raw), sha(raw))
}

func (e *env) getTranscript(tok, id string) *httptest.ResponseRecorder {
	e.t.Helper()
	return e.call("GET", "/v1/transcripts/"+id, nil, bearer(tok))
}

func transcriptMeta(id, url, guid string, size int64, hash string, removed bool, at int64, dev string) syncItem {
	return syncItem{"id": id, "feed_url": url, "guid": guid, "language": "en", "model": "base.en", "size": size, "sha256": hash,
		"created_at": nowMS - 5000, "removed": removed, "updated_at": at, "device_id": dev}
}

var tid = transcriptID(feed, "ep1")

func TestTranscriptBlobRoundTrip(t *testing.T) {
	e := newEnv(t)
	phone := e.signIn("a@example.com", "phone").AccessToken
	tablet := e.signIn("a@example.com", "tablet").AccessToken
	raw := vtt("first")
	body := gz(t, raw)

	rec := e.putTranscript(phone, tid, body, sha(raw))
	if rec.Code != 201 || rec.Body.Len() != 0 {
		t.Fatalf("first PUT = %d %q, want 201 with no body", rec.Code, rec.Body)
	}
	e.syncOK(phone, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), false, nowMS, "phone"))))
	rec = e.getTranscript(tablet, tid) // another device of the same account
	if rec.Code != 200 || !bytes.Equal(rec.Body.Bytes(), body) {
		t.Fatalf("GET = %d, body equal %v", rec.Code, bytes.Equal(rec.Body.Bytes(), body))
	}
	h := rec.Header()
	if h.Get("X-Sha256") != sha(raw) || h.Get("Content-Type") != "application/octet-stream" || h.Get("Cache-Control") != "no-store" || h.Get("Content-Encoding") != "" {
		t.Errorf("headers = %v", h)
	}
	// Without live metadata nothing is served, and a second PUT is another version beside the first.
	size := int64(len(raw))
	e.syncOK(phone, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", size, sha(raw), false, nowMS, "phone"))))
	raw2 := vtt("second")
	if rec := e.upload(phone, tid, raw2); rec.Code != 201 || rec.Body.Len() != 0 {
		t.Fatalf("second version PUT = %d %q, want 201", rec.Code, rec.Body)
	}
	if rec := e.upload(phone, tid, raw2); rec.Code != 204 || rec.Body.Len() != 0 {
		t.Fatalf("repeated PUT = %d %q, want 204", rec.Code, rec.Body)
	}
	if rec := e.getTranscript(tablet, tid); !bytes.Equal(rec.Body.Bytes(), body) || rec.Header().Get("X-Sha256") != sha(raw) {
		t.Errorf("before its metadata the second version is served: %d %v", rec.Code, rec.Header())
	}
	e.syncOK(phone, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw2)), sha(raw2), false, nowMS+1, "phone"))))
	if rec := e.getTranscript(tablet, tid); !bytes.Equal(rec.Body.Bytes(), gz(t, raw2)) || rec.Header().Get("X-Sha256") != sha(raw2) {
		t.Errorf("after its metadata: %d %v", rec.Code, rec.Header())
	}
}

func TestTranscriptBlobIsPrivateToItsAccount(t *testing.T) {
	e := newEnv(t)
	a := e.signIn("a@example.com", "d").AccessToken
	b := e.signIn("b@example.com", "d").AccessToken
	e.upload(a, tid, vtt("mine"))
	e.wantError(e.getTranscript(b, tid), 404, "not_found")
}

func TestTranscriptRoutesNeedAuth(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := vtt("x")
	for name, hdr := range map[string]map[string]string{"no header": nil, "wrong token": bearer("nope"), "basic scheme": {"Authorization": "Basic " + tok}} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.call("GET", "/v1/transcripts/"+tid, nil, hdr), 401, "unauthorized")
			req := httptest.NewRequest("PUT", "/v1/transcripts/"+tid, bytes.NewReader(gz(t, raw)))
			req.Header.Set("X-Sha256", sha(raw))
			for k, v := range hdr {
				req.Header.Set(k, v)
			}
			rec := httptest.NewRecorder()
			e.h.ServeHTTP(rec, req)
			e.wantError(rec, 401, "unauthorized")
		})
	}
	if rec := e.getTranscript(tok, tid); rec.Code != 404 {
		t.Errorf("nothing was stored by the refused calls: GET = %d", rec.Code)
	}
}

func TestTranscriptRoutesNeedTheAppToken(t *testing.T) {
	e := newEnv(t, httpapi.WithAppToken("app-secret"))
	e.wantError(e.call("GET", "/v1/transcripts/"+tid, nil, nil), 401, "unauthorized")
}

func TestTranscriptRoutesAreUnavailableWithoutStorage(t *testing.T) {
	e := newEnv(t, httpapi.WithTranscripts(nil))
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.getTranscript(tok, tid), 503, "transcripts_unavailable")
	e.wantError(e.upload(tok, tid, vtt("x")), 503, "transcripts_unavailable")
	// The rest of sync keeps working.
	if rec := e.syncCall(tok, req(nil, nil)); rec.Code != 200 {
		t.Errorf("sync = %d", rec.Code)
	}
}

func TestTranscriptIDMustBeLowerCaseHexSHA256(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := vtt("x")
	for name, id := range map[string]string{
		"upper case": strings.ToUpper(tid), "short": tid[:63], "long": tid + "0", "not hex": strings.Repeat("g", 64),
		"a uuid": "5d1c0a7e-9b3f-4e21-8c64-7a2f1d9e0b35", "a path": "..%2f" + tid[:59],
	} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.upload(tok, id, raw), 400, "invalid_request")
			e.wantError(e.getTranscript(tok, id), 400, "invalid_request")
		})
	}
}

func TestTranscriptGetUnknownIs404(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	e.wantError(e.getTranscript(tok, tid), 404, "not_found")
}

func TestTranscriptPutNeedsAValidHashHeader(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := vtt("x")
	body := gz(t, raw)
	for name, hash := range map[string]string{
		"missing": "", "upper case": strings.ToUpper(sha(raw)), "short": sha(raw)[:63], "not hex": strings.Repeat("z", 64),
		"hash of the compressed bytes": sha(body), "another body": sha([]byte("other")),
	} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.putTranscript(tok, tid, body, hash), 400, "invalid_request")
			if rec := e.getTranscript(tok, tid); rec.Code != 404 {
				t.Errorf("a refused PUT stored the blob: GET = %d", rec.Code)
			}
		})
	}
}

func TestTranscriptPutNeedsGzip(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	raw := vtt("x")
	good := gz(t, raw)
	for name, body := range map[string][]byte{
		"plain text": raw, "empty": nil, "truncated gzip": good[:len(good)/2], "header only": good[:10],
		"trailing garbage": append(append([]byte(nil), good...), []byte("junk")...),
	} {
		t.Run(name, func(t *testing.T) {
			e.wantError(e.putTranscript(tok, tid, body, sha(raw)), 400, "invalid_request")
			if rec := e.getTranscript(tok, tid); rec.Code != 404 {
				t.Errorf("a refused PUT stored the blob: GET = %d", rec.Code)
			}
		})
	}
}

// A gzip bomb is a small body that inflates past the 5 MiB client cap: it is refused, not inflated.
func TestTranscriptPutRefusesAGzipBomb(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	over := bytes.Repeat([]byte{0}, maxRawTranscript+1)
	bomb := gz(t, over)
	if len(bomb) > 1<<20 {
		t.Fatalf("test setup: the bomb is %d bytes compressed", len(bomb))
	}
	e.wantError(e.putTranscript(tok, tid, bomb, sha(over)), 413, "payload_too_large")
	if rec := e.getTranscript(tok, tid); rec.Code != 404 {
		t.Errorf("the bomb was stored: GET = %d", rec.Code)
	}
	// Exactly the cap is accepted.
	atCap := over[:maxRawTranscript]
	if rec := e.putTranscript(tok, tid, gz(t, atCap), sha(atCap)); rec.Code != 201 {
		t.Errorf("5 MiB = %d %s, want 201", rec.Code, rec.Body)
	}
}

func TestTranscriptPutRefusesACompressedBodyOverTheLimit(t *testing.T) {
	e := newEnv(t, httpapi.WithTranscriptLimits(httpapi.TranscriptLimits{MaxBytes: 1000, QuotaBytes: 1 << 20, QuotaCount: 10}))
	tok := e.signIn("a@example.com", "d").AccessToken
	noise := make([]byte, 4000) // random bytes do not compress
	if _, err := rand.Read(noise); err != nil {
		t.Fatal(err)
	}
	body := gz(t, noise)
	if len(body) <= 1000 {
		t.Fatalf("test setup: %d bytes", len(body))
	}
	e.wantError(e.putTranscript(tok, tid, body, sha(noise)), 413, "payload_too_large")
	if rec := e.getTranscript(tok, tid); rec.Code != 404 {
		t.Errorf("stored: GET = %d", rec.Code)
	}
	small := vtt("fits")
	if len(gz(t, small)) > 1000 {
		t.Fatal("test setup")
	}
	if rec := e.upload(tok, tid, small); rec.Code != 201 {
		t.Errorf("a body within the limit = %d %s", rec.Code, rec.Body)
	}
}

func TestTranscriptQuota(t *testing.T) {
	e := newEnv(t, httpapi.WithTranscriptLimits(httpapi.TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 1 << 20, QuotaCount: 2}))
	tok := e.signIn("a@example.com", "d").AccessToken
	other := e.signIn("b@example.com", "d").AccessToken
	id := func(n int) string { return transcriptID(feed, fmt.Sprint("ep", n)) }
	for n := 1; n <= 2; n++ {
		if rec := e.upload(tok, id(n), vtt("x")); rec.Code != 201 {
			t.Fatalf("blob %d = %d", n, rec.Code)
		}
	}
	e.wantError(e.upload(tok, id(3), vtt("x")), 413, "quota_exceeded")
	if rec := e.getTranscript(tok, id(3)); rec.Code != 404 {
		t.Errorf("a refused blob was stored: GET = %d", rec.Code)
	}
	if rec := e.upload(tok, id(1), vtt("x")); rec.Code != 204 {
		t.Errorf("the same version again at the limit = %d", rec.Code)
	}
	if rec := e.upload(tok, id(1), vtt("another version")); rec.Code != 201 { // a regeneration is not a new transcript
		t.Errorf("a regeneration at the count limit = %d %s", rec.Code, rec.Body)
	}
	if rec := e.upload(other, id(1), vtt("x")); rec.Code != 201 {
		t.Errorf("another account is not affected = %d", rec.Code)
	}
	// Freeing a slot (a tombstone) lets a new blob in.
	e.syncOK(tok, req(nil, changes("generated_transcript", transcriptMeta(id(2), feed, "ep2", 1, strings.Repeat("0", 64), true, nowMS, "d"))))
	if rec := e.upload(tok, id(3), vtt("x")); rec.Code != 201 {
		t.Errorf("after a tombstone freed a slot = %d %s", rec.Code, rec.Body)
	}
}

func TestTranscriptByteQuota(t *testing.T) {
	raw := vtt("x")
	n := int64(len(gz(t, raw)))
	e := newEnv(t, httpapi.WithTranscriptLimits(httpapi.TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 2*n - 1, QuotaCount: 100}))
	tok := e.signIn("a@example.com", "d").AccessToken
	if rec := e.upload(tok, transcriptID(feed, "a"), raw); rec.Code != 201 {
		t.Fatalf("first = %d", rec.Code)
	}
	e.wantError(e.upload(tok, transcriptID(feed, "b"), raw), 413, "quota_exceeded")
}

func TestTranscriptMetadataRoundTripsAndOldClientsIgnoreIt(t *testing.T) {
	e := newEnv(t)
	mac := e.signIn("a@example.com", "mac").AccessToken
	phone := e.signIn("a@example.com", "phone").AccessToken
	raw := vtt("x")
	r := e.syncOK(mac, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), false, nowMS, "mac"))))
	if r.Cursor != "1" || len(r.Changes.GeneratedTranscript) != 1 {
		t.Fatalf("%+v", r)
	}
	rec := e.syncCall(phone, req(nil, nil))
	want := fmt.Sprintf(`"generated_transcript":[{"id":%q,"feed_url":%q,"guid":"ep1","language":"en","model":"base.en","size":%d,"sha256":%q,"created_at":%d,"removed":false,"updated_at":%d,"device_id":"mac","platform":null}],"episode_sort":[],"radio_favourite":[]}}`,
		tid, feed, len(raw), sha(raw), nowMS-5000, nowMS)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), want) {
		t.Errorf("pull = %d %s\nwant it to contain %s", rec.Code, rec.Body, want)
	}
	// An older app sends no generated_transcript and reads only the keys it knows: the other kinds are unchanged,
	// the item takes a sequence number it moves past, and it can still write.
	old := e.syncOK(phone, req("1", changes("bookmark", bookmark(bmID, feed, "ep1", 5, "n", nowMS, false, nowMS, "phone"))))
	if old.Cursor != "2" || len(old.Changes.Bookmark) != 1 || len(old.Changes.GeneratedTranscript) != 0 || len(old.Changes.Subscriptions) != 0 {
		t.Errorf("old client sync: %+v", old)
	}
}

func TestTranscriptMetadataLastWriterWins(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	h1, h2, h3 := sha([]byte("1")), sha([]byte("2")), sha([]byte("3"))
	e.syncOK(tok, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", 1, h1, false, nowMS, "b"))))
	for _, it := range []syncItem{
		transcriptMeta(tid, feed, "ep1", 2, h2, false, nowMS-1, "z"),
		transcriptMeta(tid, feed, "ep1", 2, h2, false, nowMS, "b"),
		transcriptMeta(tid, feed, "ep1", 2, h2, false, nowMS, "A"),
	} {
		r := e.syncOK(tok, req(nil, changes("generated_transcript", it)))
		if r.Cursor != "1" || len(r.Changes.GeneratedTranscript) != 1 || r.Changes.GeneratedTranscript[0]["sha256"] != h1 {
			t.Fatalf("loser %v: %+v", it, r)
		}
	}
	r := e.syncOK(tok, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", 3, h3, false, nowMS, "c"))))
	if r.Cursor != "2" || r.Changes.GeneratedTranscript[0]["sha256"] != h3 || r.Changes.GeneratedTranscript[0]["device_id"] != "c" || r.Changes.GeneratedTranscript[0]["size"] != float64(3) {
		t.Fatalf("greater device id: %+v", r)
	}
}

func TestTranscriptTombstoneDeletesTheBlob(t *testing.T) {
	e := newEnv(t)
	mac := e.signIn("a@example.com", "mac").AccessToken
	phone := e.signIn("a@example.com", "phone").AccessToken
	raw := vtt("x")
	size := int64(len(raw))
	e.upload(mac, tid, raw)
	e.syncOK(mac, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", size, sha(raw), false, nowMS, "mac"))))
	if rec := e.getTranscript(phone, tid); rec.Code != 200 {
		t.Fatalf("a live item keeps its blob: GET = %d", rec.Code)
	}
	// An older tombstone loses and the blob stays.
	e.syncOK(phone, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", size, sha(raw), true, nowMS-1, "phone"))))
	if rec := e.getTranscript(phone, tid); rec.Code != 200 {
		t.Fatalf("a losing tombstone deleted the blob: GET = %d", rec.Code)
	}
	r := e.syncOK(phone, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", size, sha(raw), true, nowMS+1, "phone"))))
	if len(r.Changes.GeneratedTranscript) != 1 || r.Changes.GeneratedTranscript[0]["removed"] != true {
		t.Fatalf("tombstone: %+v", r)
	}
	e.wantError(e.getTranscript(mac, tid), 404, "not_found")
}

func TestTranscriptNewerHashMakesTheOldBlobStale(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	old, regenerated := vtt("old"), vtt("new")
	e.upload(tok, tid, old)
	e.syncOK(tok, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(old)), sha(old), false, nowMS, "a"))))
	// Another device regenerates: it uploads first (replacing the bytes), then its metadata wins and keeps them.
	e.upload(tok, tid, regenerated)
	e.syncOK(tok, req("1", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(regenerated)), sha(regenerated), false, nowMS+1, "b"))))
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(regenerated) {
		t.Fatalf("the winner's blob must stay: %d %v", rec.Code, rec.Header())
	}
	// A winning item whose hash is not the stored blob's (the blob was uploaded for a loser) leaves no blob: it is stale.
	e.syncOK(tok, req("2", changes("generated_transcript", transcriptMeta(tid, feed, "ep1", 99, sha([]byte("elsewhere")), false, nowMS+2, "c"))))
	e.wantError(e.getTranscript(tok, tid), 404, "not_found")
}

func TestTranscriptMetadataRefusesInvalidItems(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	h := sha([]byte("x"))
	ok := func() syncItem { return transcriptMeta(tid, feed, "ep1", 10, h, false, nowMS, "d") }
	with := func(k string, v any) syncItem { it := ok(); it[k] = v; return it }
	without := func(k string) syncItem { it := ok(); delete(it, k); return it }
	long := func(n int) string { return strings.Repeat("a", n) }
	bigPair := with("guid", long(1024))
	bigPair["feed_url"] = "https://x.example/" + long(2048-len("https://x.example/")) // 2048 + 1024 > 2500
	cases := map[string]syncItem{
		"missing id": without("id"), "missing feed_url": without("feed_url"), "missing guid": without("guid"), "missing language": without("language"),
		"missing model": without("model"), "missing size": without("size"), "missing sha256": without("sha256"), "missing created_at": without("created_at"),
		"missing removed": without("removed"), "missing updated_at": without("updated_at"), "missing device_id": without("device_id"),
		"null language": with("language", nil), "null model": with("model", nil),
		"id upper case": with("id", strings.ToUpper(tid)), "id a uuid": with("id", bmID), "id 63 long": with("id", tid[:63]), "id not hex": with("id", strings.Repeat("g", 64)),
		"feed_url ftp": with("feed_url", "ftp://x.example/rss"), "feed_url credentials": with("feed_url", "https://u:p@x.example/rss"), "feed_url too long": with("feed_url", "https://x.example/"+long(2040)),
		"guid empty": with("guid", ""), "guid over 1024": with("guid", long(1025)), "guid NUL": with("guid", "a\x00b"),
		"pair over 2500":   bigPair,
		"language over 16": with("language", long(17)), "language control": with("language", "e\nn"),
		"model over 64": with("model", long(65)), "model control": with("model", "a\tb"),
		"size negative": with("size", -1), "size over 5 MiB": with("size", maxRawTranscript+1), "size fraction": with("size", 1.5), "size string": with("size", "10"),
		"sha256 upper case": with("sha256", strings.ToUpper(h)), "sha256 short": with("sha256", h[:63]), "sha256 not hex": with("sha256", strings.Repeat("z", 64)),
		"created_at negative": with("created_at", -1), "updated_at negative": with("updated_at", -1),
		"device_id empty": with("device_id", ""), "device_id over 64": with("device_id", long(65)),
	}
	for name, item := range cases {
		t.Run(name, func(t *testing.T) {
			rec := e.syncCall(tok, req(nil, changes("generated_transcript", item)))
			e.wantError(rec, 400, "invalid_request")
			// A wrong JSON type is refused while decoding, with the generic message of every kind.
			typeError := strings.HasPrefix(name, "size fraction") || strings.HasPrefix(name, "size string")
			if (!typeError && !strings.Contains(rec.Body.String(), "generated_transcript")) || strings.Contains(rec.Body.String(), feed) {
				t.Errorf("message = %s", rec.Body)
			}
		})
	}
	// Nothing of a refused request is applied, even the valid items in it.
	e.wantError(e.syncCall(tok, req(nil, changes("generated_transcript", ok(), with("size", -1)))), 400, "invalid_request")
	if r := e.syncOK(tok, req(nil, nil)); len(r.Changes.GeneratedTranscript) != 0 || r.Cursor != "0" {
		t.Errorf("applied: %+v", r)
	}
	// The limits themselves are valid: empty language and model, size 0 and 5 MiB, 16 and 64 characters, a 2500-byte pair.
	edge := ok()
	edge["language"], edge["model"], edge["size"] = strings.Repeat("é", 16), strings.Repeat("é", 64), maxRawTranscript
	edge0 := transcriptMeta(transcriptID(feed, "g0"), feed, "g0", 0, h, true, nowMS, "d")
	edge0["language"], edge0["model"] = "", ""
	pair := transcriptMeta(transcriptID("p", "p"), "https://x.example/"+long(2048-len("https://x.example/")), long(452), 1, h, false, nowMS, "d")
	if r := e.syncOK(tok, req(nil, changes("generated_transcript", edge, edge0, pair))); len(r.Changes.GeneratedTranscript) != 3 {
		t.Errorf("valid edge items: %+v", r.Changes.GeneratedTranscript)
	}
}

func TestTranscriptsCountTowardTheItemLimit(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "d").AccessToken
	items := make([]syncItem, 1001)
	for i := range items {
		g := fmt.Sprint("g", i)
		items[i] = transcriptMeta(transcriptID(feed, g), feed, g, 1, sha([]byte(g)), false, nowMS, "d")
	}
	e.wantError(e.syncCall(tok, req(nil, changes("generated_transcript", items...))), 400, "invalid_request")
	if rec := e.syncCall(tok, req(nil, changes("generated_transcript", items[:1000]...))); rec.Code != 200 {
		t.Errorf("1000 items = %d", rec.Code)
	}
}

func TestTranscriptLogsNeverCarryBodiesOrIdentifiers(t *testing.T) {
	e := newEnv(t, httpapi.WithTranscriptLimits(httpapi.TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 1 << 20, QuotaCount: 1}))
	tok := e.signIn("a@example.com", "d").AccessToken
	const marker = "SECRET-TRANSCRIPT-LINE"
	raw := vtt(marker)
	e.upload(tok, tid, raw)
	e.getTranscript(tok, tid)
	e.upload(tok, transcriptID(feed, "other"), raw) // quota refusal
	e.putTranscript(tok, tid, []byte("not gzip "+marker), sha(raw))
	e.syncOK(tok, req(nil, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), true, nowMS, "d"))))
	e.st.FailAfter(1, fmt.Errorf("boom %s", marker))
	if rec := e.upload(tok, tid, raw); rec.Code != 500 || strings.Contains(rec.Body.String(), marker) {
		t.Errorf("store failure = %d %s", rec.Code, rec.Body)
	}
	logs := e.logs.String()
	for _, secret := range []string{marker, "hello world", tid, feed, "ep1", sha(raw), string(gz(t, raw)[:12])} {
		if strings.Contains(logs, secret) {
			t.Errorf("logs contain %.20q:\n%s", secret, logs)
		}
	}
}
