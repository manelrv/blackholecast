package httpapi_test

import (
	"bytes"
	"context"
	"testing"
	"time"

	"blackholecast/server/internal/httpapi"
	"blackholecast/server/internal/store"
)

func (e *env) usage(userID string) store.BlobUsage {
	e.t.Helper()
	u, err := e.st.Usage(context.Background(), userID)
	if err != nil {
		e.t.Fatal(err)
	}
	return u
}

func (e *env) transcriptSync(tok, cursor string, raw []byte, removed bool, at int64, dev string) {
	e.t.Helper()
	var c any
	if cursor != "" {
		c = cursor
	}
	e.syncOK(tok, req(c, changes("generated_transcript", transcriptMeta(tid, feed, "ep1", int64(len(raw)), sha(raw), removed, at, dev))))
}

// A device with an older edit uploads after a newer version already synced: the
// late bytes must not replace what sync advertises; the orphan purge removes them.
func TestTranscriptLateLosingUploadKeepsTheWinner(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	older, newer := vtt("older edit"), vtt("newer edit")
	e.upload(tok, tid, newer)
	e.transcriptSync(tok, "", newer, false, nowMS+1, "mac")

	if rec := e.upload(tok, tid, older); rec.Code != 201 { // a new version: nothing is replaced
		t.Fatalf("late PUT = %d, want 201", rec.Code)
	}
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(newer) || !bytes.Equal(rec.Body.Bytes(), gz(t, newer)) {
		t.Fatalf("after the late upload GET = %d %v, want the newer version", rec.Code, rec.Header())
	}
	if u := e.usage(uid); u.Count != 2 {
		t.Fatalf("both versions coexist until the purge: usage = %+v", u)
	}
	e.transcriptSync(tok, "1", older, false, nowMS, "phone") // loses
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(newer) {
		t.Fatalf("after the losing metadata GET = %d %v", rec.Code, rec.Header())
	}
	// A losing item stores nothing, so no cleanup runs for it: the orphan purge removes the loser's bytes after the grace.
	if n, err := e.st.PurgeOrphanBlobs(context.Background(), t0.Add(time.Hour)); err != nil || n != 1 {
		t.Fatalf("purge = %d, %v; want 1", n, err)
	}
	if u := e.usage(uid); u.Count != 1 {
		t.Errorf("the loser was not purged: usage = %+v", u)
	}
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(newer) {
		t.Fatalf("after the purge GET = %d %v", rec.Code, rec.Header())
	}
}

// Regenerate: upload Y while X is live; X keeps being served until Y's metadata wins, then Y is served and X is gone.
func TestTranscriptRegenerateServesTheLiveVersionAndCleansTheOld(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	x, y := vtt("x"), vtt("y")
	e.upload(tok, tid, x)
	e.transcriptSync(tok, "", x, false, nowMS, "mac")
	e.upload(tok, tid, y)
	if rec := e.getTranscript(tok, tid); rec.Header().Get("X-Sha256") != sha(x) {
		t.Fatalf("before Y's metadata GET serves %v, want X", rec.Header())
	}
	e.clock.advance(store.CleanupGrace + time.Minute) // X is now older than the cleanup grace
	e.transcriptSync(tok, "1", y, false, nowMS+1, "phone")
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(y) || !bytes.Equal(rec.Body.Bytes(), gz(t, y)) {
		t.Fatalf("after Y's metadata GET = %d %v, want Y", rec.Code, rec.Header())
	}
	if u := e.usage(uid); u.Count != 1 {
		t.Errorf("X was not cleaned: usage = %+v", u)
	}
}

func TestTranscriptGetIs404WithoutLiveMetadata(t *testing.T) {
	e := newEnv(t)
	tok := e.signIn("a@example.com", "mac").AccessToken
	raw := vtt("only bytes")
	e.upload(tok, tid, raw)
	e.wantError(e.getTranscript(tok, tid), 404, "not_found") // no metadata yet
	e.transcriptSync(tok, "", vtt("other"), false, nowMS, "mac")
	e.wantError(e.getTranscript(tok, tid), 404, "not_found") // metadata names a version that is not stored
}

func TestTranscriptCountQuotaCountsTranscriptsNotVersions(t *testing.T) {
	e := newEnv(t, httpapi.WithTranscriptLimits(httpapi.TranscriptLimits{MaxBytes: 1 << 20, QuotaBytes: 1 << 20, QuotaCount: 1}))
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	if rec := e.upload(tok, tid, vtt("1")); rec.Code != 201 {
		t.Fatalf("first = %d", rec.Code)
	}
	if rec := e.upload(tok, tid, vtt("2")); rec.Code != 201 { // a second version of the same transcript at the limit
		t.Fatalf("second version = %d", rec.Code)
	}
	if rec := e.upload(tok, tid, vtt("1")); rec.Code != 204 { // same version again: idempotent
		t.Fatalf("same version = %d, want 204", rec.Code)
	}
	e.wantError(e.upload(tok, transcriptID(feed, "another"), vtt("1")), 413, "quota_exceeded")
	if u := e.usage(uid); u.Count != 2 {
		t.Errorf("usage = %+v, want 2 versions", u)
	}
}

// Device Z uploads Y; device W's sync of X then runs its cleanup before Z's metadata arrives. Y is younger than
// the cleanup grace, so it stays and wins when its metadata comes.
func TestTranscriptCleanupSparesAYoungVersionUntilItsMetadataArrives(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	x, y := vtt("x"), vtt("y")
	e.upload(tok, tid, x)
	e.transcriptSync(tok, "", x, false, nowMS, "mac")
	e.upload(tok, tid, y)                                // device Z
	e.transcriptSync(tok, "1", x, false, nowMS+1, "mac") // device W syncs X again: its cleanup runs
	if u := e.usage(uid); u.Count != 2 {
		t.Fatalf("the young version was cleaned: usage = %+v", u)
	}
	e.transcriptSync(tok, "2", y, false, nowMS+2, "phone") // Z's metadata wins
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(y) || !bytes.Equal(rec.Body.Bytes(), gz(t, y)) {
		t.Fatalf("GET = %d %v, want Y", rec.Code, rec.Header())
	}
}

func TestTranscriptCleanupRemovesANonLiveVersionOlderThanTheGrace(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	x, y := vtt("x"), vtt("y")
	e.upload(tok, tid, x)
	e.transcriptSync(tok, "", x, false, nowMS, "mac")
	e.upload(tok, tid, y)
	e.clock.advance(store.CleanupGrace + time.Minute)
	e.transcriptSync(tok, "1", x, false, nowMS+1, "mac")
	if u := e.usage(uid); u.Count != 1 {
		t.Fatalf("the old non-live version survived: usage = %+v", u)
	}
	if rec := e.getTranscript(tok, tid); rec.Code != 200 || rec.Header().Get("X-Sha256") != sha(x) {
		t.Fatalf("GET = %d %v, want X", rec.Code, rec.Header())
	}
}

func TestTranscriptTombstoneDeletesEveryVersionRegardlessOfAge(t *testing.T) {
	e := newEnv(t)
	tr := e.signIn("a@example.com", "mac")
	tok, uid := tr.AccessToken, tr.User.ID
	x, y := vtt("x"), vtt("y")
	e.upload(tok, tid, x)
	e.transcriptSync(tok, "", x, false, nowMS, "mac")
	e.upload(tok, tid, y) // just uploaded: younger than the grace
	e.transcriptSync(tok, "1", x, true, nowMS+1, "mac")
	if u := e.usage(uid); u.Count != 0 {
		t.Fatalf("versions of a deleted transcript survived: usage = %+v", u)
	}
}
