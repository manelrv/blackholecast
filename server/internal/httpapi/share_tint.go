package httpapi

import (
	"bytes"
	"image"
	"math"
	"sync"
)

// The cover tint (T10): a bucket 0 to 11 naming the dominant hue of a cover,
// in steps of 30 degrees from red (0) through yellow (2), green (4), cyan (6)
// and blue (8) to magenta (10). The page glows in the matching palette of
// share.css (`[data-tint="N"]`), so the page needs no inline style and no
// image work while it renders: the bucket is computed once, when the cover is
// processed, and stored on the record.
const (
	tintBuckets = 12
	tintSide    = 24 // samples per side
	// tintNeutral is used for covers without a dominant hue (grey, black,
	// white, a favicon that cannot be read): the amber of the brand.
	tintNeutral = 1
)

// tintOf returns the bucket of the most colourful hue of img: each sampled
// pixel votes for its hue bucket with its saturation times its brightness;
// pixels that are grey, near black or near white do not vote. When fewer than
// a tenth of the samples are colourful the answer is tintNeutral.
func tintOf(img image.Image) int {
	b := img.Bounds()
	if b.Empty() {
		return tintNeutral
	}
	var votes [tintBuckets]float64
	colourful := 0
	for j := 0; j < tintSide; j++ {
		for i := 0; i < tintSide; i++ {
			x := b.Min.X + (2*i+1)*b.Dx()/(2*tintSide)
			y := b.Min.Y + (2*j+1)*b.Dy()/(2*tintSide)
			r, g, bl, a := img.At(x, y).RGBA()
			if a < 0x8000 {
				continue
			}
			h, s, v := hsv(float64(r)/65535, float64(g)/65535, float64(bl)/65535)
			if s < 0.25 || v < 0.2 {
				continue
			}
			colourful++
			votes[int(math.Round(h/30))%tintBuckets] += s * v
		}
	}
	if colourful*10 < tintSide*tintSide {
		return tintNeutral
	}
	best := 0
	for i, v := range votes {
		if v > votes[best] {
			best = i
		}
	}
	return best
}

// hsv converts RGB in 0..1 to hue in degrees [0, 360), saturation and value.
func hsv(r, g, b float64) (h, s, v float64) {
	mx, mn := math.Max(r, math.Max(g, b)), math.Min(r, math.Min(g, b))
	v = mx
	d := mx - mn
	if mx == 0 || d == 0 {
		return 0, 0, v
	}
	s = d / mx
	switch mx {
	case r:
		h = math.Mod((g-b)/d, 6)
	case g:
		h = (b-r)/d + 2
	default:
		h = (r-g)/d + 4
	}
	h *= 60
	if h < 0 {
		h += 360
	}
	return h, s, v
}

// defaultCoverTint is the fixed bucket of the BlackholeCast default cover
// (what a record shows until, or unless, its own cover is processed).
var defaultCoverTint = sync.OnceValue(func() int {
	img, _, err := image.Decode(bytes.NewReader(defaultCover))
	if err != nil {
		return tintNeutral
	}
	return tintOf(img)
})
