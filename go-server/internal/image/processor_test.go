package image

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"math"
	"testing"
)

func makeTestPNG(w, h int, c color.RGBA) []byte {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.Set(x, y, c)
		}
	}
	var buf bytes.Buffer
	_ = png.Encode(&buf, img)
	return buf.Bytes()
}

func TestCompressJPEG(t *testing.T) {
	in := makeTestPNG(800, 600, color.RGBA{255, 0, 0, 255})
	out, err := CompressJPEG(in, 400, 300, 80)
	if err != nil {
		t.Fatal(err)
	}
	if len(out) == 0 {
		t.Fatal("empty output")
	}
}

func TestCompressPinJPEGUsesTaggedDimensions(t *testing.T) {
	in := makeTestPNG(800, 600, color.RGBA{255, 0, 0, 255})
	out, err := CompressPinJPEG(in)
	if err != nil {
		t.Fatal(err)
	}
	img, format, err := image.Decode(bytes.NewReader(out))
	if err != nil {
		t.Fatal(err)
	}
	if format != "jpeg" {
		t.Fatalf("format = %q, want jpeg", format)
	}
	if img.Bounds().Dx() != 720 || img.Bounds().Dy() != 960 {
		t.Fatalf("dimensions = %v, want 720x960", img.Bounds())
	}
}

func TestResizePNG(t *testing.T) {
	in := makeTestPNG(200, 200, color.RGBA{0, 255, 0, 255})
	out, err := ResizePNG(in, 50, 50)
	if err != nil {
		t.Fatal(err)
	}
	img, err := png.Decode(bytes.NewReader(out))
	if err != nil {
		t.Fatal(err)
	}
	if img.Bounds().Dx() > 50 || img.Bounds().Dy() > 50 {
		t.Fatalf("not resized: %v", img.Bounds())
	}
}

func TestComposePin(t *testing.T) {
	photoColor := color.RGBA{50, 100, 200, 255}
	photo := makeTestPNG(256, 256, photoColor)

	out, err := ComposePin(photo)
	if err != nil {
		t.Fatal(err)
	}
	img, err := png.Decode(bytes.NewReader(out))
	if err != nil {
		t.Fatalf("result not a valid PNG: %v", err)
	}

	// Output must be exactly 100×100.
	b := img.Bounds()
	if b.Dx() != pinW || b.Dy() != pinH {
		t.Fatalf("expected %dx%d canvas, got %dx%d", pinW, pinH, b.Dx(), b.Dy())
	}

	// Centre of the photo circle should carry the photo colour.
	cx, cy := int(pinCX), int(pinCY)
	r, g, bv, a := img.At(cx, cy).RGBA()
	if a == 0 {
		t.Fatalf("pixel at photo-area centre (%d,%d) is fully transparent", cx, cy)
	}
	if uint8(r>>8) != photoColor.R || uint8(g>>8) != photoColor.G || uint8(bv>>8) != photoColor.B {
		t.Fatalf("pixel at (%d,%d) = R%d G%d B%d, want R%d G%d B%d",
			cx, cy, uint8(r>>8), uint8(g>>8), uint8(bv>>8),
			photoColor.R, photoColor.G, photoColor.B)
	}

	// A pixel in the border ring (between pinPhotoR and pinOuterR) must be non-transparent.
	borderR := int((pinPhotoR + pinOuterR) / 2)
	bx, by := int(pinCX)+borderR, int(pinCY)
	_, _, _, ba := img.At(bx, by).RGBA()
	if ba == 0 {
		t.Errorf("border pixel at (%d,%d) should be non-transparent", bx, by)
	}

	// A pixel in the stem should be non-transparent.
	sx, sy := int(pinCX), (pinStemBaseY+pinStemTipY)/2
	_, _, _, sa := img.At(sx, sy).RGBA()
	if sa == 0 {
		t.Errorf("stem pixel at (%d,%d) should be non-transparent", sx, sy)
	}

	// Corners of the canvas must be transparent (outside pin shape).
	for _, pt := range [][2]int{{0, 0}, {99, 0}, {0, 99}, {99, 99}} {
		dx := float64(pt[0]) - pinCX
		dy := float64(pt[1]) - pinCY
		d := math.Sqrt(dx*dx + dy*dy)
		if d > pinOuterR { // only check corners that are geometrically outside
			_, _, _, a := img.At(pt[0], pt[1]).RGBA()
			if a != 0 {
				t.Errorf("corner (%d,%d) should be transparent, got alpha=%d", pt[0], pt[1], a)
			}
		}
	}
}

// makeQuadrantJPEG builds a JPEG with four solid-color quadrants (TL=red,
// TR=green, BL=blue, BR=yellow) and injects an EXIF APP1 orientation segment
// (optionally preceded by an XMP APP1 segment).
func makeQuadrantJPEG(t *testing.T, w, h int, orientation uint16, bigEndian, prependXMP bool) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			var c color.RGBA
			switch {
			case x < w/2 && y < h/2:
				c = color.RGBA{240, 20, 20, 255} // red (TL)
			case x >= w/2 && y < h/2:
				c = color.RGBA{20, 240, 20, 255} // green (TR)
			case x < w/2 && y >= h/2:
				c = color.RGBA{20, 20, 240, 255} // blue (BL)
			default:
				c = color.RGBA{240, 240, 20, 255} // yellow (BR)
			}
			img.Set(x, y, c)
		}
	}
	var raw bytes.Buffer
	if err := jpeg.Encode(&raw, img, &jpeg.Options{Quality: 100}); err != nil {
		t.Fatalf("encode jpeg: %v", err)
	}
	jpegBytes := raw.Bytes()
	if len(jpegBytes) < 2 || jpegBytes[0] != 0xFF || jpegBytes[1] != 0xD8 {
		t.Fatalf("unexpected jpeg header")
	}

	var out bytes.Buffer
	out.Write(jpegBytes[:2]) // SOI

	if prependXMP {
		xmpPayload := []byte("http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta/>")
		var segLen [2]byte
		binary.BigEndian.PutUint16(segLen[:], uint16(len(xmpPayload)+2))
		out.Write([]byte{0xFF, 0xE1})
		out.Write(segLen[:])
		out.Write(xmpPayload)
	}

	if orientation != 0 {
		var order binary.ByteOrder = binary.LittleEndian
		orderTag := []byte{'I', 'I'}
		if bigEndian {
			order = binary.BigEndian
			orderTag = []byte{'M', 'M'}
		}
		var tiff bytes.Buffer
		tiff.Write(orderTag)
		_ = binary.Write(&tiff, order, uint16(0x002A))
		_ = binary.Write(&tiff, order, uint32(8))
		_ = binary.Write(&tiff, order, uint16(1))      // 1 IFD entry
		_ = binary.Write(&tiff, order, uint16(0x0112)) // Orientation tag
		_ = binary.Write(&tiff, order, uint16(3))      // SHORT
		_ = binary.Write(&tiff, order, uint32(1))      // count = 1
		_ = binary.Write(&tiff, order, orientation)
		_ = binary.Write(&tiff, order, uint16(0)) // padding
		_ = binary.Write(&tiff, order, uint32(0)) // next IFD

		exifPayload := append([]byte("Exif\x00\x00"), tiff.Bytes()...)
		var segLen [2]byte
		binary.BigEndian.PutUint16(segLen[:], uint16(len(exifPayload)+2))
		out.Write([]byte{0xFF, 0xE1})
		out.Write(segLen[:])
		out.Write(exifPayload)
	}

	out.Write(jpegBytes[2:])
	return out.Bytes()
}

func dominantColorName(c color.Color) string {
	r, g, b, _ := c.RGBA()
	rv, gv, bv := r>>8, g>>8, b>>8
	switch {
	case rv > 180 && gv > 180 && bv < 100:
		return "yellow"
	case rv > 180 && gv < 100 && bv < 100:
		return "red"
	case gv > 180 && rv < 100 && bv < 100:
		return "green"
	case bv > 180 && rv < 100 && gv < 100:
		return "blue"
	default:
		return "other"
	}
}

func TestCompressPinThumbnailJPEGAppliesEXIFOrientation(t *testing.T) {
	// Raw 960x720 landscape sensor pixels tagged with EXIF Orientation 6
	// (rotate 90 degrees clockwise -> upright 720x960 portrait).
	// Raw quadrants: TL=red, TR=green, BL=blue, BR=yellow.
	// After 90° CW: TL=blue, TR=red, BL=yellow, BR=green.
	for _, tc := range []struct {
		name       string
		bigEndian  bool
		prependXMP bool
	}{
		{"little-endian", false, false},
		{"big-endian", true, false},
		{"xmp-before-exif", false, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			in := makeQuadrantJPEG(t, 960, 720, 6, tc.bigEndian, tc.prependXMP)
			if !HasNonNormalEXIFOrientation(in) {
				t.Fatal("expected HasNonNormalEXIFOrientation = true for orientation 6")
			}
			out, err := CompressPinThumbnailJPEG(in)
			if err != nil {
				t.Fatalf("CompressPinThumbnailJPEG: %v", err)
			}
			if HasNonNormalEXIFOrientation(out) {
				t.Fatal("re-encoded thumbnail should not retain EXIF orientation")
			}
			img, _, err := image.Decode(bytes.NewReader(out))
			if err != nil {
				t.Fatalf("decode thumbnail: %v", err)
			}
			b := img.Bounds()
			if b.Dx() != 320 || b.Dy() != 426 {
				t.Fatalf("thumbnail dimensions = %dx%d, want 320x426 (upright portrait)", b.Dx(), b.Dy())
			}
			checkCorner := func(label string, x, y int, want string) {
				t.Helper()
				if got := dominantColorName(img.At(x, y)); got != want {
					t.Errorf("%s (%d,%d) = %s, want %s", label, x, y, got, want)
				}
			}
			checkCorner("TL", b.Dx()/4, b.Dy()/4, "blue")
			checkCorner("TR", 3*b.Dx()/4, b.Dy()/4, "red")
			checkCorner("BL", b.Dx()/4, 3*b.Dy()/4, "yellow")
			checkCorner("BR", 3*b.Dx()/4, 3*b.Dy()/4, "green")
		})
	}
}

func TestDecodeImageEXIFOrientations(t *testing.T) {
	// Source 120x80: TL=red, TR=green, BL=blue, BR=yellow.
	cases := []struct {
		orient             uint16
		wantW, wantH       int
		tl, tr, bl, br     string
		wantNeedsAutoRotor bool
	}{
		{1, 120, 80, "red", "green", "blue", "yellow", false},
		{2, 120, 80, "green", "red", "yellow", "blue", true},
		{3, 120, 80, "yellow", "blue", "green", "red", true},
		{4, 120, 80, "blue", "yellow", "red", "green", true},
		{5, 80, 120, "red", "blue", "green", "yellow", true},
		{6, 80, 120, "blue", "red", "yellow", "green", true},
		{7, 80, 120, "yellow", "green", "blue", "red", true},
		{8, 80, 120, "green", "yellow", "red", "blue", true},
	}
	for _, tc := range cases {
		in := makeQuadrantJPEG(t, 120, 80, tc.orient, false, false)
		if got := HasNonNormalEXIFOrientation(in); got != tc.wantNeedsAutoRotor {
			t.Errorf("orient %d: HasNonNormalEXIFOrientation = %v, want %v", tc.orient, got, tc.wantNeedsAutoRotor)
		}
		img, err := decodeImage(in)
		if err != nil {
			t.Fatalf("orient %d: decodeImage: %v", tc.orient, err)
		}
		b := img.Bounds()
		if b.Dx() != tc.wantW || b.Dy() != tc.wantH {
			t.Fatalf("orient %d: size = %dx%d, want %dx%d", tc.orient, b.Dx(), b.Dy(), tc.wantW, tc.wantH)
		}
		if got := dominantColorName(img.At(b.Dx()/4, b.Dy()/4)); got != tc.tl {
			t.Errorf("orient %d TL = %s, want %s", tc.orient, got, tc.tl)
		}
		if got := dominantColorName(img.At(3*b.Dx()/4, b.Dy()/4)); got != tc.tr {
			t.Errorf("orient %d TR = %s, want %s", tc.orient, got, tc.tr)
		}
		if got := dominantColorName(img.At(b.Dx()/4, 3*b.Dy()/4)); got != tc.bl {
			t.Errorf("orient %d BL = %s, want %s", tc.orient, got, tc.bl)
		}
		if got := dominantColorName(img.At(3*b.Dx()/4, 3*b.Dy()/4)); got != tc.br {
			t.Errorf("orient %d BR = %s, want %s", tc.orient, got, tc.br)
		}
	}
}
