package store

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"math/rand"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var syncTables = []string{"sync_cursors", "sync_subscriptions", "sync_episode_states", "sync_queues", "sync_settings", "sync_podcast_settings", "sync_history", "sync_listening_stats", "sync_episode_archive", "sync_smart_lists", "sync_bookmarks", "sync_folders", "sync_podcast_folders", "sync_generated_transcripts", "sync_radio_favourites"}

func syncUser(t *testing.T, p *Postgres, email string) string {
	t.Helper()
	var id string
	if err := p.pool.QueryRow(context.Background(),
		"INSERT INTO users (email, created_at) VALUES ($1, now()) RETURNING id", email).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func countRows(t *testing.T, p *Postgres, table, user string) int {
	t.Helper()
	var n int
	if err := p.pool.QueryRow(context.Background(), "SELECT count(*) FROM "+table+" WHERE user_id = $1", user).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func fullSync(p *Postgres, user string) SyncParams {
	st := SyncStamp{UpdatedAt: 1, DeviceID: "d"}
	return SyncParams{UserID: user, Now: time.UnixMilli(1000), Limit: SyncPageSize, Changes: SyncChanges{
		Subscriptions: []SyncSubscription{{FeedURL: "https://f.example/rss", Title: "t", SyncStamp: st}},
		EpisodeStates: []SyncEpisodeState{{FeedURL: "https://f.example/rss", GUID: "g", SyncStamp: st}},
		Queue:         &SyncQueue{Items: []SyncQueueEntry{{FeedURL: "https://f.example/rss", GUID: "g"}}, SyncStamp: st},
		Settings:      []SyncSetting{{Key: "playback_speed", Value: []byte("1.5"), SyncStamp: st}},

		PodcastSettings: []SyncPodcastSettings{{FeedURL: "https://f.example/rss", SkipIntroSeconds: 5, SkipOutroSeconds: 10, SyncStamp: st}},
		History:         []SyncHistory{{FeedURL: "https://f.example/rss", GUID: "g", ListenedAt: 9, EnclosureURL: "https://c.example/e.mp3", SyncStamp: st}},
		ListeningStats:  []SyncListeningStat{{Day: "2026-11-24", FeedURL: "https://f.example/rss", ListenedMS: 5, SyncStamp: st}},
		EpisodeArchive:  []SyncEpisodeArchive{{FeedURL: "https://f.example/rss", GUID: "g", Archived: true, SyncStamp: st}},
		SmartList:       []SyncSmartList{{ID: "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10", Name: "n", Colour: "sky", Definition: []byte(`{"sort":"newest"}`), SyncStamp: st}},
		Bookmark:        []SyncBookmark{{ID: "5d1c0a7e-9b3f-4e21-8c64-7a2f1d9e0b35", FeedURL: "https://f.example/rss", GUID: "g", PositionMS: 7, Note: "n", CreatedAt: 3, SyncStamp: st}},
		Folder:          []SyncFolder{{ID: "8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64", Name: "n", Colour: "sky", Icon: "news", Position: 1, SyncStamp: st}},
		PodcastFolder:   []SyncPodcastFolder{{FeedURL: "https://f.example/rss", SyncStamp: st}},
		RadioFavourite:  []SyncRadioFavourite{{StationID: "curated:rac1", Name: "RAC1", StreamURL: "https://radio.example/live.mp3", Languages: []string{"ca"}, SyncStamp: st}},

		GeneratedTranscript: []SyncGeneratedTranscript{{ID: strings.Repeat("ab", 32), FeedURL: "https://f.example/rss", GUID: "g", Language: "en", Model: "base", Size: 9, SHA256: strings.Repeat("cd", 32), CreatedAt: 3, SyncStamp: st}},
	}}
}

func TestSyncRowsGoWithTheUser(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	a, b := syncUser(t, p, "a@example.com"), syncUser(t, p, "b@example.com")
	for _, id := range []string{a, b} {
		if _, err := p.Sync(ctx, fullSync(p, id)); err != nil {
			t.Fatal(err)
		}
	}
	for _, table := range syncTables {
		if countRows(t, p, table, a) != countRows(t, p, table, b) || countRows(t, p, table, a) != 1 {
			t.Fatalf("%s: rows a=%d b=%d, want 1 each", table, countRows(t, p, table, a), countRows(t, p, table, b))
		}
	}
	if err := p.DeleteUser(ctx, a); err != nil {
		t.Fatal(err)
	}
	for _, table := range syncTables {
		if n := countRows(t, p, table, a); n != 0 {
			t.Errorf("%s: %d rows of the deleted user remain", table, n)
		}
		if n := countRows(t, p, table, b); n != 1 {
			t.Errorf("%s: the other user has %d rows, want 1", table, n)
		}
	}
}

func TestSyncRefusedCursorLeavesNoRows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	in := fullSync(p, u)
	in.Cursor = 5
	if _, err := p.Sync(context.Background(), in); !errors.Is(err, ErrInvalidCursor) {
		t.Fatalf("err = %v, want ErrInvalidCursor", err)
	}
	for _, table := range syncTables {
		if n := countRows(t, p, table, u); n != 0 {
			t.Errorf("%s: %d rows after a refused request", table, n)
		}
	}
}

// The primary key of an episode state holds the feed URL and the GUID; the
// btree row limit is about 2.7 kB, so the API caps both together at 2500 bytes.
// Incompressible text of exactly that size must be storable.
func TestSyncStoresTheLargestKeyTheAPIAllows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	rnd := rand.New(rand.NewSource(1))
	text := func(n int) string {
		const alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
		var sb strings.Builder
		for i := 0; i < n; i++ {
			sb.WriteByte(alphabet[rnd.Intn(len(alphabet))])
		}
		return sb.String()
	}
	url := "https://" + text(2048-len("https://"))
	in := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 10, Changes: SyncChanges{
		EpisodeStates: []SyncEpisodeState{{FeedURL: url, GUID: text(2500 - len(url)), SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}},
		Subscriptions: []SyncSubscription{{FeedURL: url, Title: text(512), SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}},
	}}
	r, err := p.Sync(context.Background(), in)
	if err != nil || len(r.Changes) != 2 {
		t.Fatalf("Sync = %d changes, %v", len(r.Changes), err)
	}
}

// 0004 applies on top of a database that already holds accounts.
func TestMigration0004KeepsExistingAccounts(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range []string{"0001_accounts", "0002_login_code_reservation", "0003_refresh_grace"} {
		data, err := fs.ReadFile(migrationFiles, "migrations/"+name+".sql")
		if err != nil {
			t.Fatal(err)
		}
		old["migrations/"+name+".sql"] = &fstest.MapFile{Data: data}
	}
	if err := migrate(ctx, pool, old, "migrations"); err != nil {
		t.Fatal(err)
	}
	var id string
	if err := pool.QueryRow(ctx, "INSERT INTO users (email, created_at) VALUES ('old@example.com', now()) RETURNING id").Scan(&id); err != nil {
		t.Fatal(err)
	}
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0003: %v", err)
	}
	defer p.Close()
	got, err := p.GetUser(ctx, id)
	if err != nil || got.Email != "old@example.com" {
		t.Fatalf("existing user = %+v, %v", got, err)
	}
	if _, err := p.Sync(ctx, fullSync(p, id)); err != nil {
		t.Fatalf("Sync for an account that predates 0004: %v", err)
	}
}

// sync_podcast_settings has the shape migration 0005 documents: key
// (user_id, feed_url), a nullable speed, bytewise device ids, an index for the
// sequence reads.
func TestPodcastSettingsTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk, idx string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_podcast_settings'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, feed_url)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_podcast_settings'::regclass AND NOT indisprimary`).Scan(&idx); err != nil || !strings.HasSuffix(idx, "(user_id, seq)") {
		t.Errorf("index = %q, %v", idx, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_podcast_settings'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT column_name, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_podcast_settings' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var name, null, coll string
		if err := rows.Scan(&name, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+null+"/"+coll)
	}
	want := "[user_id/NO/ feed_url/NO/ speed/YES/ skip_intro_seconds/NO/ skip_outro_seconds/NO/ updated_at/NO/ device_id/NO/C seq/NO/ trim_level/YES/ voice_boost/YES/ skip_sponsor_chapters/YES/ auto_transcribe/YES/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// Speeds are stored exactly (tenths), never as a binary float.
func TestPodcastSettingsSpeedIsExact(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	var in []SyncPodcastSettings
	for i := 5; i <= 30; i++ {
		tenths := i
		in = append(in, SyncPodcastSettings{FeedURL: fmt.Sprintf("https://f%d.example/rss", i), SpeedTenths: &tenths, SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}})
	}
	in = append(in, SyncPodcastSettings{FeedURL: "https://none.example/rss", SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}})
	r, err := p.Sync(context.Background(), SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 100, Changes: SyncChanges{PodcastSettings: in}})
	if err != nil || len(r.Changes) != len(in) {
		t.Fatalf("Sync = %d changes, %v", len(r.Changes), err)
	}
	for i, c := range r.Changes[:26] {
		if c.PodcastSettings == nil || c.PodcastSettings.SpeedTenths == nil || *c.PodcastSettings.SpeedTenths != i+5 {
			t.Fatalf("change %d = %+v", i, c.PodcastSettings)
		}
	}
	if last := r.Changes[26].PodcastSettings; last == nil || last.SpeedTenths != nil {
		t.Errorf("no speed came back as %+v", last)
	}
}

// sync_history has the shape migration 0006 documents.
func TestHistoryTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_history'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, feed_url, guid)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_history'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_history'::regclass AND NOT indisprimary ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	var idx []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	rows.Close()
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("indexes = %v", idx)
	}
	crow, err := p.pool.Query(ctx, `SELECT column_name, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_history' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer crow.Close()
	var got []string
	for crow.Next() {
		var name, null, coll string
		if err := crow.Scan(&name, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+null+"/"+coll)
	}
	want := "[user_id/NO/ feed_url/NO/ guid/NO/ listened_at/NO/ episode_title/NO/ podcast_title/NO/ image_url/NO/ enclosure_url/NO/ duration_ms/NO/ published_at/YES/ removed/NO/ updated_at/NO/ device_id/NO/C seq/NO/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// The largest key the API allows (feed URL 2048 + GUID 1024 bytes is capped at
// 2500 together) fits the history primary key too.
func TestHistoryStoresTheLargestKeyTheAPIAllows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	feed := "https://f.example/" + strings.Repeat("a", 2048-len("https://f.example/"))
	guid := strings.Repeat("g", 2500-2048)
	in := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 10, Changes: SyncChanges{History: []SyncHistory{
		{FeedURL: feed, GUID: guid, ListenedAt: 1, EnclosureURL: "https://c.example/e.mp3", SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}}}}
	if r, err := p.Sync(context.Background(), in); err != nil || len(r.Changes) != 1 {
		t.Fatalf("Sync = %+v, %v", r, err)
	}
}

// sync_listening_stats has the shape migration 0007 documents.
func TestListeningStatsTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_listening_stats'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, day, feed_url, device_id)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_listening_stats'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_listening_stats'::regclass AND NOT indisprimary ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	var idx []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	rows.Close()
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("indexes = %v", idx)
	}
	crow, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_listening_stats' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer crow.Close()
	var got []string
	for crow.Next() {
		var name, typ, null, coll string
		if err := crow.Scan(&name, &typ, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+typ+"/"+null+"/"+coll)
	}
	want := "[user_id/uuid/NO/ day/text/NO/ feed_url/text/NO/ device_id/text/NO/C listened_ms/bigint/NO/ speed_saved_ms/bigint/NO/ skip_saved_ms/bigint/NO/ updated_at/bigint/NO/ seq/bigint/NO/ trim_saved_ms/bigint/NO/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// The largest key the API allows (a 2048 byte feed URL, a day and a device id
// of 64 characters of 4 bytes) fits the primary key.
func TestListeningStatsStoreTheLargestKeyTheAPIAllows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	feed := "https://f.example/" + strings.Repeat("a", 2048-len("https://f.example/"))
	dev := strings.Repeat("\U0001F600", 64)
	st := SyncStamp{UpdatedAt: 1, DeviceID: dev}
	in := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 10, Changes: SyncChanges{ListeningStats: []SyncListeningStat{
		{Day: "9999-12-31", FeedURL: feed, ListenedMS: 1<<53 - 1, SyncStamp: st}}}}
	if r, err := p.Sync(context.Background(), in); err != nil || len(r.Changes) != 1 || r.Changes[0].ListeningStat.DeviceID != dev {
		t.Fatalf("Sync = %+v, %v", r, err)
	}
}

// Migration 0011 dropped sync_episode_states.archived (added by 0008, unused
// since 0009) once no previous server binary could still select it.
func TestEpisodeStatesDroppedTheArchivedColumn(t *testing.T) {
	p := openSchema(t)
	var n int
	if err := p.pool.QueryRow(context.Background(), `SELECT count(*) FROM information_schema.columns
		WHERE table_name = 'sync_episode_states' AND column_name = 'archived' AND table_schema = current_schema()`).Scan(&n); err != nil || n != 0 {
		t.Errorf("archived column count = %d, %v, want 0", n, err)
	}
}

// sync_episode_archive has the shape migration 0009 documents.
func TestEpisodeArchiveTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_episode_archive'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, feed_url, guid)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_episode_archive'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_episode_archive'::regclass AND NOT indisprimary ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	var idx []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	rows.Close()
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("indexes = %v", idx)
	}
	crow, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_episode_archive' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer crow.Close()
	var got []string
	for crow.Next() {
		var name, typ, null, coll string
		if err := crow.Scan(&name, &typ, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+typ+"/"+null+"/"+coll)
	}
	want := "[user_id/uuid/NO/ feed_url/text/NO/ guid/text/NO/ archived/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// The largest key the API allows (feed URL plus guid of 2500 bytes) fits the
// primary key.
func TestEpisodeArchiveStoresTheLargestKeyTheAPIAllows(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	feed := "https://f.example/" + strings.Repeat("a", 2048-len("https://f.example/"))
	guid := strings.Repeat("g", 2500-len(feed))
	in := SyncParams{UserID: u, Now: time.UnixMilli(1000), Limit: 10, Changes: SyncChanges{EpisodeArchive: []SyncEpisodeArchive{
		{FeedURL: feed, GUID: guid, Archived: true, SyncStamp: SyncStamp{UpdatedAt: 1, DeviceID: "d"}}}}}
	if r, err := p.Sync(context.Background(), in); err != nil || len(r.Changes) != 1 || r.Changes[0].EpisodeArchive.GUID != guid {
		t.Fatalf("Sync = %+v, %v", r, err)
	}
}

// sync_smart_lists has the shape migration 0010 documents.
func TestSmartListsTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_smart_lists'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, id)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_smart_lists'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_smart_lists'::regclass AND NOT indisprimary ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	var idx []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	rows.Close()
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("indexes = %v", idx)
	}
	crow, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_smart_lists' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer crow.Close()
	var got []string
	for crow.Next() {
		var name, typ, null, coll string
		if err := crow.Scan(&name, &typ, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+typ+"/"+null+"/"+coll)
	}
	want := "[user_id/uuid/NO/ id/uuid/NO/ name/text/NO/ colour/text/NO/ definition/jsonb/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// The database refuses a stored smart list that is not a valid row (defence in depth: the API validates first).
func TestSmartListsTableConstraints(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	const ins = `INSERT INTO sync_smart_lists (user_id, id, name, colour, definition, removed, updated_at, device_id, seq)
		VALUES ($1, $2, $3, $4, $5::jsonb, false, 1, 'd', 1)`
	const id = "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"
	if _, err := p.pool.Exec(ctx, ins, u, id, "ok", "sky", `{}`); err != nil {
		t.Fatalf("valid row: %v", err)
	}
	for name, args := range map[string][]any{
		"unknown colour":    {u, "11111111-2222-4333-8444-555555555555", "ok", "amber", `{}`},
		"empty name":        {u, "11111111-2222-4333-8444-555555555555", "", "sky", `{}`},
		"name over 80":      {u, "11111111-2222-4333-8444-555555555555", strings.Repeat("a", 81), "sky", `{}`},
		"definition array":  {u, "11111111-2222-4333-8444-555555555555", "ok", "sky", `[]`},
		"definition scalar": {u, "11111111-2222-4333-8444-555555555555", "ok", "sky", `1`},
		"duplicate id":      {u, id, "ok", "sky", `{}`},
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
}

// sync_bookmarks has the shape migration 0012 documents.
func TestBookmarksTableShape(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_bookmarks'::regclass AND contype = 'p'`).Scan(&pk); err != nil || pk != "PRIMARY KEY (user_id, id)" {
		t.Errorf("primary key = %q, %v", pk, err)
	}
	var fk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint
		WHERE conrelid = 'sync_bookmarks'::regclass AND contype = 'f'`).Scan(&fk); err != nil || !strings.Contains(fk, "ON DELETE CASCADE") {
		t.Errorf("foreign key = %q, %v", fk, err)
	}
	rows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index
		WHERE indrelid = 'sync_bookmarks'::regclass AND NOT indisprimary ORDER BY 1`)
	if err != nil {
		t.Fatal(err)
	}
	var idx []string
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	rows.Close()
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("indexes = %v", idx)
	}
	crow, err := p.pool.Query(ctx, `SELECT column_name, data_type, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = 'sync_bookmarks' AND table_schema = current_schema() ORDER BY ordinal_position`)
	if err != nil {
		t.Fatal(err)
	}
	defer crow.Close()
	var got []string
	for crow.Next() {
		var name, typ, null, coll string
		if err := crow.Scan(&name, &typ, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+typ+"/"+null+"/"+coll)
	}
	want := "[user_id/uuid/NO/ id/uuid/NO/ feed_url/text/NO/ guid/text/NO/ position_ms/bigint/NO/ note/text/NO/ created_at/bigint/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if fmt.Sprint(got) != want {
		t.Errorf("columns = %v, want %s", got, want)
	}
}

// The database refuses a stored bookmark that is not a valid row (defence in depth: the API validates first).
func TestBookmarksTableConstraints(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	const ins = `INSERT INTO sync_bookmarks (user_id, id, feed_url, guid, position_ms, note, created_at, removed, updated_at, device_id, seq)
		VALUES ($1, $2, 'https://f.example/rss', 'g', $3, $4, 1, false, 1, 'd', 1)`
	const id = "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"
	const other = "11111111-2222-4333-8444-555555555555"
	if _, err := p.pool.Exec(ctx, ins, u, id, int64(0), ""); err != nil {
		t.Fatalf("valid row (empty note, position 0): %v", err)
	}
	if _, err := p.pool.Exec(ctx, ins, u, "22222222-2222-4333-8444-555555555555", int64(1)<<53, strings.Repeat("🎧", 1000)); err != nil {
		t.Fatalf("valid row (1000 characters, large position): %v", err)
	}
	for name, args := range map[string][]any{
		"negative position": {u, other, int64(-1), "ok"},
		"note over 1000":    {u, other, int64(1), strings.Repeat("é", 1001)},
		"duplicate id":      {u, id, int64(1), "ok"},
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
}

// Migrations 0013 and 0014 are additive: the old column lists still insert (a previous
// server binary keeps working), the new columns take their defaults, and the
// database refuses values the API never lets through (defence in depth).
func TestEffectsColumnsDefaultsAndConstraints(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	// The statements a binary from before 0013 runs.
	if _, err := p.pool.Exec(ctx, `INSERT INTO sync_listening_stats (user_id, day, feed_url, device_id, listened_ms, speed_saved_ms, skip_saved_ms, updated_at, seq)
		VALUES ($1, '2026-11-24', 'https://f.example/rss', 'd', 1, 2, 3, 1, 1)`, u); err != nil {
		t.Fatalf("old stats insert: %v", err)
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO sync_podcast_settings (user_id, feed_url, speed, skip_intro_seconds, skip_outro_seconds, updated_at, device_id, seq)
		VALUES ($1, 'https://f.example/rss', NULL, 0, 0, 1, 'd', 2)`, u); err != nil {
		t.Fatalf("old podcast settings insert: %v", err)
	}
	var trim int64
	var level *string
	var boost *bool
	if err := p.pool.QueryRow(ctx, `SELECT trim_saved_ms FROM sync_listening_stats WHERE user_id = $1`, u).Scan(&trim); err != nil || trim != 0 {
		t.Errorf("trim_saved_ms default = %d, %v", trim, err)
	}
	if err := p.pool.QueryRow(ctx, `SELECT trim_level, voice_boost FROM sync_podcast_settings WHERE user_id = $1`, u).Scan(&level, &boost); err != nil || level != nil || boost != nil {
		t.Errorf("defaults = %v %v, %v", level, boost, err)
	}
	var sponsor *bool
	if err := p.pool.QueryRow(ctx, `SELECT skip_sponsor_chapters FROM sync_podcast_settings WHERE user_id = $1`, u).Scan(&sponsor); err != nil || sponsor != nil {
		t.Errorf("skip_sponsor_chapters default = %v, %v", sponsor, err)
	}
	const insStat = `INSERT INTO sync_listening_stats (user_id, day, feed_url, device_id, listened_ms, speed_saved_ms, skip_saved_ms, trim_saved_ms, updated_at, seq)
		VALUES ($1, '2026-11-23', 'https://f.example/rss', 'd', 1, 2, 3, $2, 1, 3)`
	if _, err := p.pool.Exec(ctx, insStat, u, int64(1)<<53); err != nil {
		t.Fatalf("large trim_saved_ms: %v", err)
	}
	if _, err := p.pool.Exec(ctx, `DELETE FROM sync_listening_stats WHERE day = '2026-11-23'`); err != nil {
		t.Fatal(err)
	}
	if _, err := p.pool.Exec(ctx, insStat, u, int64(-1)); err == nil {
		t.Error("negative trim_saved_ms accepted")
	}
	const insPod = `INSERT INTO sync_podcast_settings (user_id, feed_url, speed, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, updated_at, device_id, seq)
		VALUES ($1, $2, NULL, 0, 0, $3, $4, 1, 'd', 5)`
	for i, lvl := range []any{"off", "light", "medium", "strong", nil} {
		if _, err := p.pool.Exec(ctx, insPod, u, fmt.Sprintf("https://ok%d.example/rss", i), lvl, true); err != nil {
			t.Errorf("trim_level %v: %v", lvl, err)
		}
	}
	for _, lvl := range []string{"", "Light", "heavy", "OFF", "none"} {
		if _, err := p.pool.Exec(ctx, insPod, u, "https://bad.example/rss", lvl, nil); err == nil {
			t.Errorf("trim_level %q accepted", lvl)
		}
	}
}

// tableShape returns "[name/type/nullable/collation ...]" of a table's columns.
func tableShape(t *testing.T, p *Postgres, table string) string {
	t.Helper()
	rows, err := p.pool.Query(context.Background(), `SELECT column_name, data_type, is_nullable, coalesce(collation_name, '') FROM information_schema.columns
		WHERE table_name = $1 AND table_schema = current_schema() ORDER BY ordinal_position`, table)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var name, typ, null, coll string
		if err := rows.Scan(&name, &typ, &null, &coll); err != nil {
			t.Fatal(err)
		}
		got = append(got, name+"/"+typ+"/"+null+"/"+coll)
	}
	return fmt.Sprint(got)
}

// keysAndIndexes checks the primary key, the cascading foreign key (the only one) and the seq index of a table.
func keysAndIndexes(t *testing.T, p *Postgres, table, wantPK string) {
	t.Helper()
	ctx := context.Background()
	var pk string
	if err := p.pool.QueryRow(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = $1::regclass AND contype = 'p'`, table).Scan(&pk); err != nil || pk != wantPK {
		t.Errorf("%s primary key = %q, %v", table, pk, err)
	}
	var fks []string
	rows, err := p.pool.Query(ctx, `SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = $1::regclass AND contype = 'f'`, table)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		fks = append(fks, d)
	}
	rows.Close()
	if len(fks) != 1 || !strings.Contains(fks[0], "REFERENCES users(id) ON DELETE CASCADE") {
		t.Errorf("%s foreign keys = %v, want only the cascade to users", table, fks)
	}
	irows, err := p.pool.Query(ctx, `SELECT pg_get_indexdef(indexrelid) FROM pg_index WHERE indrelid = $1::regclass AND NOT indisprimary ORDER BY 1`, table)
	if err != nil {
		t.Fatal(err)
	}
	defer irows.Close()
	var idx []string
	for irows.Next() {
		var d string
		if err := irows.Scan(&d); err != nil {
			t.Fatal(err)
		}
		idx = append(idx, d)
	}
	if len(idx) != 1 || !strings.HasSuffix(idx[0], "(user_id, seq)") {
		t.Errorf("%s indexes = %v", table, idx)
	}
}

// sync_folders has the shape migration 0015 documents.
func TestFoldersTableShape(t *testing.T) {
	p := openSchema(t)
	keysAndIndexes(t, p, "sync_folders", "PRIMARY KEY (user_id, id)")
	want := "[user_id/uuid/NO/ id/uuid/NO/ name/text/NO/ colour/text/NO/ icon/text/NO/ position/bigint/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if got := tableShape(t, p, "sync_folders"); got != want {
		t.Errorf("columns = %s, want %s", got, want)
	}
}

// sync_podcast_folders has the shape migration 0016 documents, and no foreign key to the folders.
func TestPodcastFoldersTableShape(t *testing.T) {
	p := openSchema(t)
	keysAndIndexes(t, p, "sync_podcast_folders", "PRIMARY KEY (user_id, feed_url)")
	want := "[user_id/uuid/NO/ feed_url/text/NO/ folder_id/uuid/YES/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if got := tableShape(t, p, "sync_podcast_folders"); got != want {
		t.Errorf("columns = %s, want %s", got, want)
	}
}

// The database refuses a stored folder that is not a valid row (defence in depth: the API validates first).
func TestFoldersTableConstraints(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	const ins = `INSERT INTO sync_folders (user_id, id, name, colour, icon, position, removed, updated_at, device_id, seq)
		VALUES ($1, $2, $3, $4, $5, $6, false, 1, 'd', 1)`
	const id = "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"
	const other = "11111111-2222-4333-8444-555555555555"
	if _, err := p.pool.Exec(ctx, ins, u, id, strings.Repeat("🎧", 40), "violet", "comedy", int64(0)); err != nil {
		t.Fatalf("valid row (40 characters, position 0): %v", err)
	}
	for i, icon := range []string{"folder", "star", "heart", "news", "tech", "sports", "music", "kids", "learn", "comedy"} {
		if _, err := p.pool.Exec(ctx, ins, u, fmt.Sprintf("00000000-0000-4000-8000-%012d", i+1), "n", "sky", icon, int64(1)<<53); err != nil {
			t.Errorf("icon %q: %v", icon, err)
		}
	}
	for name, args := range map[string][]any{
		"empty name":        {u, other, "", "sky", "news", int64(1)},
		"name over 40":      {u, other, strings.Repeat("é", 41), "sky", "news", int64(1)},
		"unknown colour":    {u, other, "n", "amber", "news", int64(1)},
		"unknown icon":      {u, other, "n", "sky", "Folder", int64(1)},
		"negative position": {u, other, "n", "sky", "news", int64(-1)},
		"duplicate id":      {u, id, "n", "sky", "news", int64(1)},
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
}

// Migration 0016 stores a membership that names no folder row, a deleted folder or nothing at all.
func TestPodcastFoldersStoreAnyFolderIDAndNull(t *testing.T) {
	p := openSchema(t)
	u := syncUser(t, p, "a@example.com")
	ctx := context.Background()
	const ins = `INSERT INTO sync_podcast_folders (user_id, feed_url, folder_id, updated_at, device_id, seq) VALUES ($1, $2, $3, 1, 'd', 1)`
	if _, err := p.pool.Exec(ctx, ins, u, "https://a.example/rss", "0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10"); err != nil {
		t.Errorf("unknown folder: %v", err)
	}
	if _, err := p.pool.Exec(ctx, ins, u, "https://b.example/rss", nil); err != nil {
		t.Errorf("no folder: %v", err)
	}
	if _, err := p.pool.Exec(ctx, ins, u, "https://b.example/rss", nil); err == nil {
		t.Error("duplicate feed url accepted")
	}
}

// Migrations 0015 and 0016 only add tables: the statements of a binary from before them still work and the
// kinds of the other tables are untouched.
func TestFolderMigrationsDoNotTouchExistingTables(t *testing.T) {
	p := openSchema(t)
	for table, want := range map[string]string{
		"sync_bookmarks":   "[user_id/uuid/NO/ id/uuid/NO/ feed_url/text/NO/ guid/text/NO/ position_ms/bigint/NO/ note/text/NO/ created_at/bigint/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]",
		"sync_smart_lists": "[user_id/uuid/NO/ id/uuid/NO/ name/text/NO/ colour/text/NO/ definition/jsonb/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]",
	} {
		if got := tableShape(t, p, table); got != want {
			t.Errorf("%s columns = %s, want %s", table, got, want)
		}
	}
}

// Migration 0020 (episode sorts) only adds a table: sync_podcast_settings rows
// that exist before it come out byte for byte the same, the statements of the
// previous binary (which do not know the table) still work, and the new table
// starts empty.
func TestMigration0020KeepsExistingPodcastSettings(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range wantVersions[:19] {
		data, err := fs.ReadFile(migrationFiles, "migrations/"+name+".sql")
		if err != nil {
			t.Fatal(err)
		}
		old["migrations/"+name+".sql"] = &fstest.MapFile{Data: data}
	}
	if err := migrate(ctx, pool, old, "migrations"); err != nil {
		t.Fatal(err)
	}
	var id string
	if err := pool.QueryRow(ctx, "INSERT INTO users (email, created_at) VALUES ('old@example.com', now()) RETURNING id").Scan(&id); err != nil {
		t.Fatal(err)
	}
	const ins = `INSERT INTO sync_podcast_settings (user_id, feed_url, speed, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters, auto_transcribe, updated_at, device_id, seq)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)`
	if _, err := pool.Exec(ctx, ins, id, "https://a.example/rss", 1.5, 30, 15, "medium", true, true, "always", 1000, "phone", 1); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, ins, id, "https://b.example/rss", nil, 0, 0, nil, nil, nil, nil, 2000, "tablet", 2); err != nil {
		t.Fatal(err)
	}
	const dump = `SELECT feed_url, speed::text, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters, auto_transcribe, updated_at, device_id, seq FROM sync_podcast_settings ORDER BY feed_url`
	snapshot := func(q interface {
		Query(context.Context, string, ...any) (pgx.Rows, error)
	}) string {
		rows, err := q.Query(ctx, dump)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			vals, err := rows.Values()
			if err != nil {
				t.Fatal(err)
			}
			out = append(out, fmt.Sprint(vals...))
		}
		return strings.Join(out, "\n")
	}
	before := snapshot(pool)
	cols := tableShape(t, &Postgres{pool: pool}, "sync_podcast_settings")
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0019: %v", err)
	}
	defer p.Close()
	if after := snapshot(p.pool); after != before || before == "" {
		t.Errorf("rows changed by 0020:\nbefore %s\nafter  %s", before, after)
	}
	if got := tableShape(t, p, "sync_podcast_settings"); got != cols {
		t.Errorf("sync_podcast_settings columns changed: %s, was %s", got, cols)
	}
	var n int
	if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM sync_episode_sorts").Scan(&n); err != nil || n != 0 {
		t.Errorf("sync_episode_sorts holds %d rows, %v", n, err)
	}
	// The previous binary's insert still works.
	if _, err := p.pool.Exec(ctx, ins, id, "https://c.example/rss", nil, 0, 0, nil, nil, nil, nil, 3000, "phone", 3); err != nil {
		t.Errorf("insert after the migration: %v", err)
	}
	const sortIns = `INSERT INTO sync_episode_sorts (user_id, feed_url, sort, updated_at, device_id, seq) VALUES ($1, $2, $3, 1, 'd', 4)`
	if _, err := p.pool.Exec(ctx, sortIns, id, "https://a.example/rss", "random"); err == nil {
		t.Error("sort accepted a value outside newest, oldest, longest, shortest")
	}
	if _, err := p.pool.Exec(ctx, sortIns, id, "https://a.example/rss", "oldest"); err != nil {
		t.Errorf("sort refused a valid value: %v", err)
	}
	if _, err := p.pool.Exec(ctx, "DELETE FROM users WHERE id = $1", id); err != nil {
		t.Fatal(err)
	}
	if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM sync_episode_sorts").Scan(&n); err != nil || n != 0 {
		t.Errorf("sorts survived their user: %d, %v", n, err)
	}
}

// sync_radio_favourites has the shape migration 0021 documents.
func TestRadioFavouritesTableShape(t *testing.T) {
	p := openSchema(t)
	keysAndIndexes(t, p, "sync_radio_favourites", "PRIMARY KEY (user_id, station_id)")
	want := "[user_id/uuid/NO/ station_id/text/NO/ name/text/NO/ stream_url/text/NO/ favicon/text/YES/ country_code/text/YES/ languages/ARRAY/NO/ hls/boolean/NO/ position/bigint/NO/ removed/boolean/NO/ updated_at/bigint/NO/ device_id/text/NO/C seq/bigint/NO/]"
	if got := tableShape(t, p, "sync_radio_favourites"); got != want {
		t.Errorf("columns = %s, want %s", got, want)
	}
}

// The database refuses a stored favourite that is not a valid row (defence in depth: the API validates first).
func TestRadioFavouritesTableConstraints(t *testing.T) {
	p := openSchema(t)
	ctx := context.Background()
	u := syncUser(t, p, "a@example.com")
	const ins = `INSERT INTO sync_radio_favourites (user_id, station_id, name, stream_url, favicon, country_code, languages, hls, position, removed, updated_at, device_id, seq)
		VALUES ($1, $2, $3, $4, $5, $6, $7, false, $8, false, 1, 'd', 1)`
	ok := []any{u, "curated:rac1", "RAC1", "https://r.example/live", nil, nil, []string{}, int64(0)}
	if _, err := p.pool.Exec(ctx, ins, ok...); err != nil {
		t.Fatalf("valid row with null favicon and country: %v", err)
	}
	with := func(i int, v any) []any {
		a := append([]any(nil), ok...)
		a[i] = v
		return a
	}
	for name, args := range map[string][]any{
		"empty station id":     with(1, ""),
		"station id of 129":    with(1, strings.Repeat("a", 129)),
		"empty name":           with(2, ""),
		"name over 200":        with(2, strings.Repeat("é", 201)),
		"empty stream url":     with(3, ""),
		"lower-case country":   with(5, "es"),
		"three-letter country": with(5, "ESP"),
		"negative position":    with(7, int64(-1)),
		"duplicate id":         ok,
	} {
		if _, err := p.pool.Exec(ctx, ins, args...); err == nil {
			t.Errorf("%s: row accepted", name)
		}
	}
	if _, err := p.pool.Exec(ctx, ins, with(1, strings.Repeat("a", 128))...); err != nil {
		t.Errorf("station id of 128: %v", err)
	}
}

// Migration 0021 (radio favourites) only adds a table: rows of the existing
// sync tables that exist before it come out byte for byte the same, their
// definitions do not change, the statements of the previous binary (which do
// not know the table) still work, and the new table starts empty.
func TestMigration0021KeepsExistingSyncTables(t *testing.T) {
	u := newSchema(t)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	old := fstest.MapFS{}
	for _, name := range wantVersions[:20] {
		data, err := fs.ReadFile(migrationFiles, "migrations/"+name+".sql")
		if err != nil {
			t.Fatal(err)
		}
		old["migrations/"+name+".sql"] = &fstest.MapFile{Data: data}
	}
	if err := migrate(ctx, pool, old, "migrations"); err != nil {
		t.Fatal(err)
	}
	var id string
	if err := pool.QueryRow(ctx, "INSERT INTO users (email, created_at) VALUES ('old@example.com', now()) RETURNING id").Scan(&id); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`INSERT INTO sync_cursors (user_id, last_seq) VALUES ($1, 5)`,
		`INSERT INTO sync_subscriptions (user_id, feed_url, title, added_at, removed, updated_at, device_id, seq) VALUES ($1, 'https://a.example/rss', 'A', 1, false, 1000, 'phone', 1)`,
		`INSERT INTO sync_podcast_settings (user_id, feed_url, speed, skip_intro_seconds, skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters, auto_transcribe, updated_at, device_id, seq) VALUES ($1, 'https://a.example/rss', 1.5, 30, 15, 'medium', true, true, 'always', 1000, 'phone', 2)`,
		`INSERT INTO sync_episode_sorts (user_id, feed_url, sort, updated_at, device_id, seq) VALUES ($1, 'https://a.example/rss', 'longest', 1000, 'phone', 3)`,
		`INSERT INTO sync_folders (user_id, id, name, colour, icon, position, removed, updated_at, device_id, seq) VALUES ($1, '8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64', 'News', 'sky', 'news', 0, false, 1000, 'phone', 4)`,
		`INSERT INTO sync_settings (user_id, key, value, updated_at, device_id, seq) VALUES ($1, 'playback_speed', '1.5'::jsonb, 1000, 'phone', 5)`,
	} {
		if _, err := pool.Exec(ctx, q, id); err != nil {
			t.Fatal(err)
		}
	}
	existing := []string{"sync_cursors", "sync_subscriptions", "sync_podcast_settings", "sync_episode_sorts", "sync_folders", "sync_settings"}
	rowsOf := func(q interface {
		Query(context.Context, string, ...any) (pgx.Rows, error)
	}) string {
		var out []string
		for _, table := range existing {
			rows, err := q.Query(ctx, "SELECT t::text FROM "+table+" t ORDER BY 1")
			if err != nil {
				t.Fatal(err)
			}
			for rows.Next() {
				var s string
				if err := rows.Scan(&s); err != nil {
					t.Fatal(err)
				}
				out = append(out, table+" "+s)
			}
			rows.Close()
		}
		return strings.Join(out, "\n")
	}
	before := rowsOf(pool)
	shapes := map[string]string{}
	for _, table := range existing {
		shapes[table] = tableShape(t, &Postgres{pool: pool}, table)
	}
	pool.Close()

	p, err := Open(ctx, u)
	if err != nil {
		t.Fatalf("Open on a database at 0020: %v", err)
	}
	defer p.Close()
	if after := rowsOf(p.pool); after != before || strings.Count(before, "\n") != len(existing)-1 {
		t.Errorf("rows changed by 0021:\nbefore %s\nafter  %s", before, after)
	}
	for _, table := range existing {
		if got := tableShape(t, p, table); got != shapes[table] {
			t.Errorf("%s columns changed: %s, was %s", table, got, shapes[table])
		}
	}
	var n int
	if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM sync_radio_favourites").Scan(&n); err != nil || n != 0 {
		t.Errorf("sync_radio_favourites holds %d rows, %v", n, err)
	}
	// The previous binary's statements still work.
	if _, err := p.pool.Exec(ctx, `INSERT INTO sync_subscriptions (user_id, feed_url, title, added_at, removed, updated_at, device_id, seq) VALUES ($1, 'https://b.example/rss', 'B', 1, false, 2000, 'phone', 6)`, id); err != nil {
		t.Errorf("insert after the migration: %v", err)
	}
	if _, err := p.pool.Exec(ctx, `INSERT INTO sync_radio_favourites (user_id, station_id, name, stream_url, languages, hls, position, removed, updated_at, device_id, seq) VALUES ($1, 'curated:rac1', 'RAC1', 'https://r.example/live', '{ca}', false, 0, false, 1, 'd', 7)`, id); err != nil {
		t.Errorf("favourite refused: %v", err)
	}
	if _, err := p.pool.Exec(ctx, "DELETE FROM users WHERE id = $1", id); err != nil {
		t.Fatal(err)
	}
	if err := p.pool.QueryRow(ctx, "SELECT count(*) FROM sync_radio_favourites").Scan(&n); err != nil || n != 0 {
		t.Errorf("favourites survived their user: %d, %v", n, err)
	}
}
