package storetest

import (
	"context"
	"slices"
	"sort"

	"blackholecast/server/internal/store"
)

// syncData is one user's synced state, like the sync_* tables.
type syncData struct {
	last   int64
	subs   map[string]seqd[store.SyncSubscription]
	eps    map[[2]string]seqd[store.SyncEpisodeState]
	queue  *seqd[store.SyncQueue]
	setngs map[string]seqd[store.SyncSetting]
	pods   map[string]seqd[store.SyncPodcastSettings]
	hist   map[[2]string]seqd[store.SyncHistory]
	stats  map[[3]string]seqd[store.SyncListeningStat]
	arch   map[[2]string]seqd[store.SyncEpisodeArchive]
	lists  map[string]seqd[store.SyncSmartList]
	marks  map[string]seqd[store.SyncBookmark]
	flds   map[string]seqd[store.SyncFolder]
	pfs    map[string]seqd[store.SyncPodcastFolder]
	esorts map[string]seqd[store.SyncEpisodeSort]
	radios map[string]seqd[store.SyncRadioFavourite]
	gts    map[string]seqd[store.SyncGeneratedTranscript]
}

type seqd[T any] struct {
	seq  int64
	item T
}

func (f *Fake) Sync(_ context.Context, p store.SyncParams) (store.SyncResult, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failure(); err != nil {
		return store.SyncResult{}, err
	}
	if _, ok := f.users[p.UserID]; !ok {
		return store.SyncResult{}, store.ErrNotFound
	}
	if p.Limit <= 0 {
		p.Limit = store.SyncPageSize
	}
	if f.sync == nil {
		f.sync = map[string]*syncData{}
	}
	d := f.sync[p.UserID]
	if d == nil {
		d = &syncData{subs: map[string]seqd[store.SyncSubscription]{}, eps: map[[2]string]seqd[store.SyncEpisodeState]{}, setngs: map[string]seqd[store.SyncSetting]{}, pods: map[string]seqd[store.SyncPodcastSettings]{}, hist: map[[2]string]seqd[store.SyncHistory]{}, stats: map[[3]string]seqd[store.SyncListeningStat]{}, arch: map[[2]string]seqd[store.SyncEpisodeArchive]{}, lists: map[string]seqd[store.SyncSmartList]{}, marks: map[string]seqd[store.SyncBookmark]{}, flds: map[string]seqd[store.SyncFolder]{}, pfs: map[string]seqd[store.SyncPodcastFolder]{}, esorts: map[string]seqd[store.SyncEpisodeSort]{}, radios: map[string]seqd[store.SyncRadioFavourite]{}, gts: map[string]seqd[store.SyncGeneratedTranscript]{}}
	}
	if p.Cursor < 0 || p.Cursor > d.last {
		return store.SyncResult{}, store.ErrInvalidCursor
	}
	f.sync[p.UserID] = d

	for _, s := range p.Changes.Subscriptions {
		s.UpdatedAt = store.ClampUpdatedAt(s.UpdatedAt, p.Now)
		if old, ok := d.subs[s.FeedURL]; !ok || s.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.subs[s.FeedURL] = seqd[store.SyncSubscription]{d.last, s}
		}
	}
	for _, e := range p.Changes.EpisodeStates {
		e.UpdatedAt = store.ClampUpdatedAt(e.UpdatedAt, p.Now)
		k := [2]string{e.FeedURL, e.GUID}
		if old, ok := d.eps[k]; !ok || e.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.eps[k] = seqd[store.SyncEpisodeState]{d.last, e}
		}
	}
	if q := p.Changes.Queue; q != nil {
		cp := *q
		cp.Items = append([]store.SyncQueueEntry{}, q.Items...)
		cp.UpdatedAt = store.ClampUpdatedAt(cp.UpdatedAt, p.Now)
		if d.queue == nil || cp.SyncStamp.After(d.queue.item.SyncStamp) {
			d.last++
			d.queue = &seqd[store.SyncQueue]{d.last, cp}
		}
	}
	for _, s := range p.Changes.Settings {
		s.UpdatedAt = store.ClampUpdatedAt(s.UpdatedAt, p.Now)
		if old, ok := d.setngs[s.Key]; !ok || s.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.setngs[s.Key] = seqd[store.SyncSetting]{d.last, s}
		}
	}
	for _, c := range p.Changes.PodcastSettings {
		c.UpdatedAt = store.ClampUpdatedAt(c.UpdatedAt, p.Now)
		c.SpeedTenths = copyInt(c.SpeedTenths)
		c.TrimLevel, c.VoiceBoost, c.SkipSponsorChapters = copyString(c.TrimLevel), copyBool(c.VoiceBoost), copyBool(c.SkipSponsorChapters)
		c.AutoTranscribe = copyString(c.AutoTranscribe)
		if old, ok := d.pods[c.FeedURL]; !ok || c.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.pods[c.FeedURL] = seqd[store.SyncPodcastSettings]{d.last, c}
		}
	}
	for _, h := range p.Changes.History {
		h.UpdatedAt = store.ClampUpdatedAt(h.UpdatedAt, p.Now)
		h.ListenedAt = store.ClampListenedAt(h.ListenedAt, p.Now)
		h.PublishedAt = copyInt64(h.PublishedAt)
		k := [2]string{h.FeedURL, h.GUID}
		if old, ok := d.hist[k]; !ok || h.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.hist[k] = seqd[store.SyncHistory]{d.last, h}
		}
	}

	for _, l := range p.Changes.ListeningStats {
		l.UpdatedAt = store.ClampUpdatedAt(l.UpdatedAt, p.Now)
		k := [3]string{l.Day, l.FeedURL, l.DeviceID}
		if old, ok := d.stats[k]; !ok || l.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.stats[k] = seqd[store.SyncListeningStat]{d.last, l}
		}
	}

	for _, a := range p.Changes.EpisodeArchive {
		a.UpdatedAt = store.ClampUpdatedAt(a.UpdatedAt, p.Now)
		k := [2]string{a.FeedURL, a.GUID}
		if old, ok := d.arch[k]; !ok || a.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.arch[k] = seqd[store.SyncEpisodeArchive]{d.last, a}
		}
	}

	for _, l := range p.Changes.SmartList {
		l.UpdatedAt = store.ClampUpdatedAt(l.UpdatedAt, p.Now)
		l.Definition = append([]byte(nil), l.Definition...)
		if old, ok := d.lists[l.ID]; !ok || l.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.lists[l.ID] = seqd[store.SyncSmartList]{d.last, l}
		}
	}

	for _, b := range p.Changes.Bookmark {
		b.UpdatedAt = store.ClampUpdatedAt(b.UpdatedAt, p.Now)
		b.CreatedAt = store.ClampListenedAt(b.CreatedAt, p.Now)
		if old, ok := d.marks[b.ID]; !ok || b.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.marks[b.ID] = seqd[store.SyncBookmark]{d.last, b}
		}
	}

	for _, x := range p.Changes.Folder {
		x.UpdatedAt = store.ClampUpdatedAt(x.UpdatedAt, p.Now)
		if old, ok := d.flds[x.ID]; !ok || x.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.flds[x.ID] = seqd[store.SyncFolder]{d.last, x}
		}
	}

	for _, x := range p.Changes.PodcastFolder {
		x.UpdatedAt = store.ClampUpdatedAt(x.UpdatedAt, p.Now)
		if old, ok := d.pfs[x.FeedURL]; !ok || x.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.pfs[x.FeedURL] = seqd[store.SyncPodcastFolder]{d.last, x}
		}
	}

	for _, x := range p.Changes.EpisodeSort {
		x.UpdatedAt = store.ClampUpdatedAt(x.UpdatedAt, p.Now)
		x.Sort = copyString(x.Sort)
		if old, ok := d.esorts[x.FeedURL]; !ok || x.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.esorts[x.FeedURL] = seqd[store.SyncEpisodeSort]{d.last, x}
		}
	}

	for _, x := range p.Changes.RadioFavourite {
		x.UpdatedAt = store.ClampUpdatedAt(x.UpdatedAt, p.Now)
		x = copyRadio(x)
		if x.Languages == nil {
			x.Languages = []string{}
		}
		if old, ok := d.radios[x.StationID]; !ok || x.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.radios[x.StationID] = seqd[store.SyncRadioFavourite]{d.last, x}
		}
	}

	var stale []string
	for _, g := range p.Changes.GeneratedTranscript {
		g.UpdatedAt = store.ClampUpdatedAt(g.UpdatedAt, p.Now)
		g.CreatedAt = store.ClampListenedAt(g.CreatedAt, p.Now)
		g.Platform = copyString(g.Platform)
		if old, ok := d.gts[g.ID]; !ok || g.SyncStamp.After(old.item.SyncStamp) {
			d.last++
			d.gts[g.ID] = seqd[store.SyncGeneratedTranscript]{d.last, g}
			if !slices.Contains(stale, g.ID) {
				stale = append(stale, g.ID)
			}
		}
	}

	var all []store.SyncChange
	for _, v := range d.subs {
		if v.seq > p.Cursor {
			s := v.item
			all = append(all, store.SyncChange{Seq: v.seq, Subscription: &s})
		}
	}
	// A row with credentials in its guid (stored by an older build) is never
	// returned, as in Postgres: skipped before the page is cut.
	for _, v := range d.eps {
		if v.seq > p.Cursor && !store.GUIDHasUserInfo(v.item.GUID) {
			e := v.item
			all = append(all, store.SyncChange{Seq: v.seq, EpisodeState: &e})
		}
	}
	if d.queue != nil && d.queue.seq > p.Cursor {
		q := d.queue.item
		q.Items = nil
		for _, it := range d.queue.item.Items {
			if !store.GUIDHasUserInfo(it.GUID) {
				q.Items = append(q.Items, it)
			}
		}
		if q.Items == nil {
			q.Items = []store.SyncQueueEntry{}
		}
		all = append(all, store.SyncChange{Seq: d.queue.seq, Queue: &q})
	}
	for _, v := range d.setngs {
		if v.seq > p.Cursor {
			s := v.item
			all = append(all, store.SyncChange{Seq: v.seq, Setting: &s})
		}
	}
	for _, v := range d.pods {
		if v.seq > p.Cursor {
			c := v.item
			c.SpeedTenths = copyInt(c.SpeedTenths)
			c.TrimLevel, c.VoiceBoost, c.SkipSponsorChapters = copyString(c.TrimLevel), copyBool(c.VoiceBoost), copyBool(c.SkipSponsorChapters)
			c.AutoTranscribe = copyString(c.AutoTranscribe)
			all = append(all, store.SyncChange{Seq: v.seq, PodcastSettings: &c})
		}
	}
	for _, v := range d.hist {
		if v.seq > p.Cursor && !store.GUIDHasUserInfo(v.item.GUID) {
			h := v.item
			h.PublishedAt = copyInt64(h.PublishedAt)
			all = append(all, store.SyncChange{Seq: v.seq, History: &h})
		}
	}
	for _, v := range d.stats {
		if v.seq > p.Cursor {
			l := v.item
			all = append(all, store.SyncChange{Seq: v.seq, ListeningStat: &l})
		}
	}
	for _, v := range d.arch {
		if v.seq > p.Cursor && !store.GUIDHasUserInfo(v.item.GUID) {
			a := v.item
			all = append(all, store.SyncChange{Seq: v.seq, EpisodeArchive: &a})
		}
	}
	for _, v := range d.lists {
		if v.seq > p.Cursor {
			l := v.item
			l.Definition = append([]byte(nil), l.Definition...)
			all = append(all, store.SyncChange{Seq: v.seq, SmartList: &l})
		}
	}
	for _, v := range d.marks {
		if v.seq > p.Cursor && !store.GUIDHasUserInfo(v.item.GUID) {
			b := v.item
			all = append(all, store.SyncChange{Seq: v.seq, Bookmark: &b})
		}
	}
	for _, v := range d.flds {
		if v.seq > p.Cursor {
			x := v.item
			all = append(all, store.SyncChange{Seq: v.seq, Folder: &x})
		}
	}
	for _, v := range d.pfs {
		if v.seq > p.Cursor {
			x := v.item
			all = append(all, store.SyncChange{Seq: v.seq, PodcastFolder: &x})
		}
	}
	for _, v := range d.gts {
		if v.seq > p.Cursor && !store.GUIDHasUserInfo(v.item.GUID) {
			x := v.item
			x.Platform = copyString(x.Platform)
			all = append(all, store.SyncChange{Seq: v.seq, GeneratedTranscript: &x})
		}
	}
	for _, v := range d.esorts {
		if v.seq > p.Cursor {
			x := v.item
			x.Sort = copyString(x.Sort)
			all = append(all, store.SyncChange{Seq: v.seq, EpisodeSort: &x})
		}
	}
	for _, v := range d.radios {
		if v.seq > p.Cursor {
			x := copyRadio(v.item)
			all = append(all, store.SyncChange{Seq: v.seq, RadioFavourite: &x})
		}
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Seq < all[j].Seq })
	res := store.SyncResult{Cursor: p.Cursor, Changes: all, StaleBlobs: stale}
	if len(all) > p.Limit {
		res.Changes, res.More = all[:p.Limit], true
	}
	if n := len(res.Changes); n > 0 {
		res.Cursor = res.Changes[n-1].Seq
	}
	return res, nil
}

func copyRadio(x store.SyncRadioFavourite) store.SyncRadioFavourite {
	x.Favicon, x.CountryCode = copyString(x.Favicon), copyString(x.CountryCode)
	x.Languages = append([]string(nil), x.Languages...)
	if x.Languages == nil {
		x.Languages = []string{}
	}
	return x
}

func copyString(p *string) *string {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}

func copyBool(p *bool) *bool {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}

func copyInt(p *int) *int {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}

func copyInt64(p *int64) *int64 {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}
