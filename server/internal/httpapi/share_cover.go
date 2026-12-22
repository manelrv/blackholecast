package httpapi

import (
	"bytes"
	"context"
	_ "embed" // share_default_cover.jpg
	"errors"
	"fmt"
	"image"
	"image/color"
	_ "image/gif" // registers the GIF decoder (its size is read, the image is not served decoded)
	"image/jpeg"
	_ "image/png" // registers the PNG decoder
	"io"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"syscall"
	"time"
)

// The cover proxy of the share host: the page never makes the visitor's
// browser (or a link-preview crawler) ask a third party for the cover. The
// server fetches it once, checks it is a small image, shrinks it, and keeps it
// in a bounded memory cache.
const (
	maxCoverFetch  = 5 << 20   // bytes read from the origin
	maxCoverOut    = 300 << 10 // bytes served; chat apps drop larger preview images
	coverMaxSide   = 600       // pixels, the size the app's own image cache uses (D28)
	coverMinSide   = 64        // pixels; anything smaller (a favicon) is no card image
	maxCoverPixels = 10_000_000
	maxShareCovers = 200 // entries; at most about 60 MB with maxCoverOut each
	coverDecoders  = 2   // images decoded at once (a 10-megapixel RGBA is 40 MB)
	coverTTL       = 24 * time.Hour
	coverMissTTL   = 10 * time.Minute
	coverRedirects = 3
	coverTimeout   = 6 * time.Second
)

// defaultCover is what the cover route serves when the record's own cover
// cannot be (BlackholeCast app icon, 600x600 JPEG; the project's own artwork).
//
//go:embed share_default_cover.jpg
var defaultCover []byte

// coverDefaultMaxAge is short, so a source that is fixed later can replace the
// default in chat caches and browsers.
const coverDefaultCache = "public, max-age=300"

type coverImage struct {
	data  []byte
	ctype string
	tint  int // colour bucket of the cover, 0 to 11 (see share_tint.go)

	mu     sync.Mutex
	tinted map[string]bool // codes whose record has been given the tint of this cached cover
}

// claimTint is true for the first caller per code and cached cover: the one
// request that checks and, if needed, writes the tint of that record. A burst
// of requests that share one fetch (or the cache hits that follow) therefore
// writes at most once per record, and records that share a cover URL (a
// podcast and its episodes) each get their own tint from the one fetch.
func (c *coverImage) claimTint(code string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.tinted[code] {
		return false
	}
	if c.tinted == nil {
		c.tinted = map[string]bool{}
	}
	c.tinted[code] = true
	return true
}

// publicAddr reports whether ip is an address of the public internet: not
// loopback, private, link-local (the cloud metadata address is one), shared
// (CGNAT), documentation, multicast, reserved or a tunnel prefix that can
// carry an IPv4 address of those.
func publicAddr(ip netip.Addr) bool {
	ip = ip.Unmap()
	if !ip.IsValid() || !ip.IsGlobalUnicast() || ip.IsPrivate() {
		return false
	}
	for _, p := range nonPublicPrefixes {
		if p.Contains(ip) {
			return false
		}
	}
	return true
}

var nonPublicPrefixes = func() []netip.Prefix {
	var out []netip.Prefix
	for _, s := range []string{
		"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4",
		"fec0::/10", "2001:db8::/32", "64:ff9b::/96", "64:ff9b:1::/48", "2002::/16", "100::/64",
	} {
		out = append(out, netip.MustParsePrefix(s))
	}
	return out
}()

// shareDialControl runs on every connection the cover client makes, with the
// address already resolved: so a name that resolves to a private address, a
// redirect to one, or a DNS answer that changes between lookup and connect
// cannot reach the internal network. Only ports 80 and 443 are allowed.
func shareDialControl(_, address string, _ syscall.RawConn) error {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return errors.New("share cover: bad address")
	}
	ip, err := netip.ParseAddr(host)
	if err != nil || !publicAddr(ip) {
		return errors.New("share cover: not a public address")
	}
	if port != "80" && port != "443" {
		return errors.New("share cover: port not allowed")
	}
	return nil
}

// newShareImageClient is the client that fetches covers: no proxy, public
// addresses and ports 80 and 443 only, a few redirects (each one dialled
// through the same check), no cookies, every phase bounded.
func newShareImageClient() *http.Client {
	dialer := &net.Dialer{Timeout: 3 * time.Second, Control: shareDialControl}
	return &http.Client{
		Timeout: coverTimeout,
		Transport: &http.Transport{
			Proxy:                 nil,
			DialContext:           dialer.DialContext,
			TLSHandshakeTimeout:   3 * time.Second,
			ResponseHeaderTimeout: 4 * time.Second,
			DisableKeepAlives:     true,
			ForceAttemptHTTP2:     true,
		},
		CheckRedirect: func(_ *http.Request, via []*http.Request) error {
			if len(via) > coverRedirects {
				return errors.New("share cover: too many redirects")
			}
			return nil
		},
	}
}

// WithShareImageClient replaces the client that fetches covers (tests). The
// default refuses non-public addresses.
func WithShareImageClient(c *http.Client) Option { return func(cfg *config) { cfg.shareImage = c } }

// fetchCover reads the cover at url and returns it ready to serve. Every
// failure (a bad status, a body that is not a small enough image, a timeout)
// is a nil cover cached for a while: the origin is not asked again at once and
// nothing about it is logged (the URL can be private).
func (s *shareSite) fetchCover(ctx context.Context, url string) (*coverImage, time.Duration, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, coverMissTTL, nil
	}
	req.Header.Set("Accept", "image/jpeg,image/png,image/webp,image/gif")
	req.Header.Set("User-Agent", "BlackholeCast-Share/1")
	resp, err := s.image.Do(req)
	if err != nil {
		return nil, coverMissTTL, nil
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK || resp.ContentLength > maxCoverFetch {
		return nil, coverMissTTL, nil
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxCoverFetch+1))
	if err != nil || len(data) == 0 || len(data) > maxCoverFetch {
		return nil, coverMissTTL, nil
	}
	select {
	case s.decode <- struct{}{}:
		defer func() { <-s.decode }()
	case <-ctx.Done():
		return nil, coverMissTTL, nil
	}
	if c := processCover(data); c != nil {
		return c, coverTTL, nil
	}
	return nil, coverMissTTL, nil
}

// processCover validates and shrinks an image. The type is sniffed from the
// bytes (the header of the origin is not trusted; SVG and everything else that
// is not a raster image is refused). JPEG and PNG are decoded in full (a
// truncated or corrupt one is refused), flattened on white and, unless they
// are small already, shrunk to 600 pixels and re-encoded as JPEG. GIF and WebP
// cannot be resized here, so they are served only when small.
func processCover(data []byte) *coverImage {
	ctype := http.DetectContentType(data)
	switch ctype {
	case "image/gif", "image/webp":
		// Served as they are, so the size limits that decoding gives JPEG and
		// PNG are checked on the declared dimensions.
		w, h, ok := declaredSize(ctype, data)
		if !ok || min(w, h) < coverMinSide || w*h > maxCoverPixels || len(data) > maxCoverOut {
			return nil
		}
		tint := tintNeutral // WebP has no decoder here
		if ctype == "image/gif" {
			if img, _, err := image.Decode(bytes.NewReader(data)); err == nil {
				tint = tintOf(img)
			}
		}
		return &coverImage{data: data, ctype: ctype, tint: tint}
	case "image/jpeg", "image/png":
	default:
		return nil
	}
	cfg, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || min(cfg.Width, cfg.Height) < coverMinSide || cfg.Width*cfg.Height > maxCoverPixels {
		return nil
	}
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil
	}
	tint := tintOf(img)
	if ctype == "image/jpeg" && max(cfg.Width, cfg.Height) <= coverMaxSide && len(data) <= maxCoverOut {
		return &coverImage{data: data, ctype: ctype, tint: tint}
	}
	small := shrinkOnWhite(img, coverMaxSide)
	for _, q := range []int{80, 60} {
		var buf bytes.Buffer
		if err := jpeg.Encode(&buf, small, &jpeg.Options{Quality: q}); err != nil {
			return nil
		}
		if buf.Len() <= maxCoverOut {
			return &coverImage{data: buf.Bytes(), ctype: "image/jpeg", tint: tint}
		}
	}
	return nil
}

// shrinkOnWhite averages the source pixels under each pixel of an image whose
// longest side is at most maxSide, and composites the result on white (JPEG
// has no alpha).
func shrinkOnWhite(src image.Image, maxSide int) *image.RGBA {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	ow, oh := w, h
	if m := max(w, h); m > maxSide {
		ow, oh = max(1, w*maxSide/m), max(1, h*maxSide/m)
	}
	dst := image.NewRGBA(image.Rect(0, 0, ow, oh))
	for y := 0; y < oh; y++ {
		y0, y1 := y*h/oh, max(y*h/oh+1, (y+1)*h/oh)
		for x := 0; x < ow; x++ {
			x0, x1 := x*w/ow, max(x*w/ow+1, (x+1)*w/ow)
			var r, g, bl, a, n uint64
			for sy := y0; sy < y1; sy++ {
				for sx := x0; sx < x1; sx++ {
					cr, cg, cb, ca := src.At(b.Min.X+sx, b.Min.Y+sy).RGBA()
					r, g, bl, a, n = r+uint64(cr), g+uint64(cg), bl+uint64(cb), a+uint64(ca), n+1
				}
			}
			r, g, bl, a = r/n, g/n, bl/n, a/n
			// Premultiplied colour over white: c + (1 - alpha) * white.
			dst.SetRGBA(x, y, color.RGBA{uint8((r + 0xffff - a) >> 8), uint8((g + 0xffff - a) >> 8), uint8((bl + 0xffff - a) >> 8), 255})
		}
	}
	return dst
}

// serveCover answers GET /{code}/cover.
func (s *shareSite) serveCover(w http.ResponseWriter, r *http.Request) {
	rec, ok := s.record(w, r, r.PathValue("code"), asBare)
	if !ok {
		return
	}
	// Whatever the reason a cover is unusable (none, refused, too small or
	// large, fetch failure, busy), the page never shows a broken image: the
	// BlackholeCast default is served, with a short cache.
	cache := "public, max-age=86400"
	var c *coverImage
	if rec.ImageURL != "" {
		var err error
		c, _, err = s.covers.do(r.Context(), rec.ImageURL, func(ctx context.Context) (*coverImage, time.Duration, error) {
			return s.fetchCover(ctx, rec.ImageURL)
		})
		if err != nil {
			if r.Context().Err() != nil {
				return
			}
			c = nil
		}
	}
	if c == nil {
		c, cache = &coverImage{data: defaultCover, ctype: "image/jpeg"}, coverDefaultCache
	} else if c.claimTint(rec.Code) && (rec.Tint == nil || *rec.Tint != c.tint) {
		s.storeTint(r.Context(), rec.Code, rec.ImageURL, c.tint)
	}
	h := w.Header()
	h.Set("Content-Type", c.ctype)
	h.Set("Content-Length", fmt.Sprint(len(c.data)))
	h.Set("Cache-Control", cache)
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Content-Security-Policy", "default-src 'none'")
	h.Set("Referrer-Policy", "no-referrer")
	_, _ = w.Write(c.data)
}

// storeTint keeps the colour bucket of a processed cover on a record. It names
// the cover the bucket was computed from: the store drops it when a refresh has
// replaced that cover meanwhile, and writes nothing when the bucket is already
// there. The page reads the stored bucket and never touches the
// image. Best effort: a failure leaves the fixed store line and the cover is
// served either way.
func (s *shareSite) storeTint(ctx context.Context, code, imageURL string, tint int) {
	if _, err := s.cfg.shares.SetShareTint(ctx, code, imageURL, tint); err != nil && ctx.Err() == nil {
		s.cfg.stats.StoreError("set share tint")
		s.cfg.logger.Error("store operation failed", "op", "set share tint")
	}
}

// declaredSize reads the width and height a GIF or WebP file declares in its
// header, without decoding it. WebP: the RIFF container's first chunk, VP8
// (lossy), VP8L (lossless) or VP8X (extended); anything else is not accepted.
func declaredSize(ctype string, data []byte) (w, h int, ok bool) {
	if ctype == "image/gif" {
		cfg, _, err := image.DecodeConfig(bytes.NewReader(data))
		return cfg.Width, cfg.Height, err == nil
	}
	if len(data) < 30 || string(data[0:4]) != "RIFF" || string(data[8:12]) != "WEBP" {
		return 0, 0, false
	}
	le24 := func(b []byte) int { return int(b[0]) | int(b[1])<<8 | int(b[2])<<16 }
	switch string(data[12:16]) {
	case "VP8X":
		return le24(data[24:27]) + 1, le24(data[27:30]) + 1, true
	case "VP8 ": // frame tag (3 bytes), start code 9d 01 2a, then 14-bit sizes
		if len(data) < 30 || data[23] != 0x9d || data[24] != 0x01 || data[25] != 0x2a {
			return 0, 0, false
		}
		return int(data[26]) | int(data[27]&0x3f)<<8, int(data[28]) | int(data[29]&0x3f)<<8, true
	case "VP8L": // signature 0x2f, then 14-bit width-1 and height-1
		if data[20] != 0x2f {
			return 0, 0, false
		}
		bits := uint32(data[21]) | uint32(data[22])<<8 | uint32(data[23])<<16 | uint32(data[24])<<24
		return int(bits&0x3fff) + 1, int(bits>>14&0x3fff) + 1, true
	}
	return 0, 0, false
}
