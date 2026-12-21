package image

import (
	"bytes"
	"embed"
	"encoding/binary"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"log"

	"github.com/bbrks/go-blurhash"
	"github.com/disintegration/imaging"
)

var (
	pinPhotoMask image.Image // pin_image.png
	pinBorder    image.Image // pin_border.png
)

const (
	pinW         = 100
	pinH         = 100
	pinCX        = 50.0
	pinCY        = 43.0
	pinPhotoR    = 39.5
	pinOuterR    = 42.5
	pinStemHW    = 3.0
	pinStemBaseY = 83
	pinStemTipY  = 99
	pinDiameter  = 79
	pinXOffset   = 11
	pinYOffset   = 4
)

//go:embed resources
var assets embed.FS

func init() {
	pinPhotoMask = mustLoad("resources/pin_image.png")
	pinBorder = mustLoad("resources/pin_border.png")
}

func mustLoad(name string) image.Image {
	data, err := assets.ReadFile(name)
	if err != nil {
		log.Fatalf("loading template %s: %v", name, err)
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		log.Fatalf("decoding template %s: %v", name, err)
	}
	return img
}

var pngSignature = []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}

// decodeImage decodes an encoded image and normalizes its pixel orientation
// according to any EXIF orientation tag so subsequent resizing and re-encoding
// (which strips EXIF metadata) preserves the intended upright orientation.
func decodeImage(raw []byte) (image.Image, error) {
	img, err := imaging.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	return applyEXIFOrientation(img, readEXIFOrientation(raw)), nil
}

// HasNonNormalEXIFOrientation reports whether raw contains an EXIF orientation
// tag that transforms the stored pixels (values 2 through 8).
func HasNonNormalEXIFOrientation(raw []byte) bool {
	orient := readEXIFOrientation(raw)
	return orient >= 2 && orient <= 8
}

func readEXIFOrientation(raw []byte) int {
	if len(raw) >= 2 && raw[0] == 0xFF && raw[1] == 0xD8 {
		return readJPEGEXIFOrientation(raw)
	}
	if len(raw) >= len(pngSignature) && bytes.Equal(raw[:len(pngSignature)], pngSignature) {
		return readPNGEXIFOrientation(raw)
	}
	return 0
}

func readJPEGEXIFOrientation(raw []byte) int {
	pos := 2
	for pos < len(raw) {
		if raw[pos] != 0xFF {
			return 0
		}
		for pos < len(raw) && raw[pos] == 0xFF {
			pos++
		}
		if pos >= len(raw) {
			return 0
		}
		marker := raw[pos]
		pos++
		if marker == 0xDA || marker == 0xD9 || marker == 0x00 {
			return 0
		}
		if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8) {
			continue
		}
		if pos+2 > len(raw) {
			return 0
		}
		segLen := int(binary.BigEndian.Uint16(raw[pos : pos+2]))
		if segLen < 2 || pos+segLen > len(raw) {
			return 0
		}
		payload := raw[pos+2 : pos+segLen]
		pos += segLen
		if marker == 0xE1 && len(payload) >= 6 && bytes.Equal(payload[:6], []byte("Exif\x00\x00")) {
			if orient := parseTIFFOrientation(payload[6:]); orient != 0 {
				return orient
			}
		}
	}
	return 0
}

func readPNGEXIFOrientation(raw []byte) int {
	pos := len(pngSignature)
	for pos+12 <= len(raw) {
		chunkLen := int(binary.BigEndian.Uint32(raw[pos : pos+4]))
		if chunkLen < 0 || pos+12+chunkLen > len(raw) {
			return 0
		}
		chunkType := raw[pos+4 : pos+8]
		if bytes.Equal(chunkType, []byte("eXIf")) {
			if orient := parseTIFFOrientation(raw[pos+8 : pos+8+chunkLen]); orient != 0 {
				return orient
			}
		}
		if bytes.Equal(chunkType, []byte("IEND")) {
			return 0
		}
		pos += 12 + chunkLen
	}
	return 0
}

func parseTIFFOrientation(tiff []byte) int {
	if len(tiff) < 8 {
		return 0
	}
	var order binary.ByteOrder
	switch {
	case tiff[0] == 'I' && tiff[1] == 'I':
		order = binary.LittleEndian
	case tiff[0] == 'M' && tiff[1] == 'M':
		order = binary.BigEndian
	default:
		return 0
	}
	if order.Uint16(tiff[2:4]) != 0x002A {
		return 0
	}
	ifdOffset := int(order.Uint32(tiff[4:8]))
	if ifdOffset < 8 || ifdOffset+2 > len(tiff) {
		return 0
	}
	numEntries := int(order.Uint16(tiff[ifdOffset : ifdOffset+2]))
	for i := 0; i < numEntries; i++ {
		entryStart := ifdOffset + 2 + i*12
		if entryStart+12 > len(tiff) {
			break
		}
		tag := order.Uint16(tiff[entryStart : entryStart+2])
		if tag != 0x0112 {
			continue
		}
		typ := order.Uint16(tiff[entryStart+2 : entryStart+4])
		count := order.Uint32(tiff[entryStart+4 : entryStart+8])
		if count != 1 {
			return 0
		}
		var val uint32
		switch typ {
		case 3: // SHORT
			val = uint32(order.Uint16(tiff[entryStart+8 : entryStart+10]))
		case 4: // LONG
			val = order.Uint32(tiff[entryStart+8 : entryStart+12])
		default:
			return 0
		}
		if val >= 1 && val <= 8 {
			return int(val)
		}
		return 0
	}
	return 0
}

func applyEXIFOrientation(img image.Image, orient int) image.Image {
	switch orient {
	case 2:
		return imaging.FlipH(img)
	case 3:
		return imaging.Rotate180(img)
	case 4:
		return imaging.FlipV(img)
	case 5:
		return imaging.Transpose(img)
	case 6:
		return imaging.Rotate270(img)
	case 7:
		return imaging.Transverse(img)
	case 8:
		return imaging.Rotate90(img)
	default:
		return img
	}
}

// CompressJPEG resizes an image to fit within (maxW,maxH) and re-encodes as JPEG
// at the given quality. Mirrors ImageHelper.compressImage (thumbnailator).
func CompressJPEG(raw []byte, maxW, maxH, quality int) ([]byte, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, err
	}
	img = imaging.Fit(img, maxW, maxH, imaging.Lanczos)
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: quality}); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func CompressProfileJPEG(raw []byte, maxSize int) ([]byte, error) {
	return CompressJPEG(raw, maxSize, maxSize, taggedJPEGQuality(len(raw)))
}

func CompressPinJPEG(raw []byte) ([]byte, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, err
	}
	img = imaging.Resize(img, 720, 960, imaging.Lanczos)
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: taggedJPEGQuality(len(raw))}); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// CompressPinThumbnailJPEG creates a small feed and grid preview from a pin
// image while keeping the normalized portrait aspect ratio.
func CompressPinThumbnailJPEG(raw []byte) ([]byte, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, err
	}
	img = imaging.Fit(img, 320, 427, imaging.Lanczos)
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: 72}); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// PinImageBlurhash returns a compact, low-detail placeholder for a pin image.
// Three by two components keep the encoded value to 16 characters.
func PinImageBlurhash(raw []byte) (string, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return "", err
	}
	img = imaging.Resize(img, 64, 85, imaging.Lanczos)
	return blurhash.Encode(3, 2, img)
}

func taggedJPEGQuality(sizeBytes int) int {
	sizeKB := sizeBytes / 1024
	switch {
	case sizeKB > 2500:
		return 30
	case sizeKB > 1500:
		return 50
	case sizeKB > 750:
		return 80
	default:
		return 90
	}
}

// ResizePNG resizes an image to fit and encodes it as PNG.
func ResizePNG(raw []byte, maxW, maxH int) ([]byte, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, err
	}
	img = imaging.Fit(img, maxW, maxH, imaging.Lanczos)
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func notTransparent(img image.Image, x, y int) bool {
	b := img.Bounds()
	if x < b.Min.X || x >= b.Max.X || y < b.Min.Y || y >= b.Max.Y {
		return false
	}
	_, _, _, a := img.At(x, y).RGBA()
	return a != 0
}

func ComposePin(userPhoto []byte) ([]byte, error) {
	raw, err := decodeImage(userPhoto)
	if err != nil {
		return nil, err
	}

	diam := pinDiameter // SIZE_GROUP_PIN_DIAMETER
	photo := imaging.Fill(raw, diam, diam, imaging.Center, imaging.Lanczos)

	out := image.NewNRGBA(image.Rect(0, 0, pinW, pinH))
	for y := 0; y < pinH; y++ {
		for x := 0; x < pinW; x++ {
			switch {
			case x >= pinXOffset && x < pinXOffset+diam &&
				y >= pinYOffset && y < pinYOffset+diam &&
				notTransparent(pinPhotoMask, x, y):
				r, g, b, _ := photo.At(x-pinXOffset, y-pinYOffset).RGBA()
				out.Set(x, y, color.NRGBA{uint8(r >> 8), uint8(g >> 8), uint8(b >> 8), 255})

			case notTransparent(pinBorder, x, y):
				r, g, b, _ := pinBorder.At(x, y).RGBA()
				out.Set(x, y, color.NRGBA{uint8(r >> 8), uint8(g >> 8), uint8(b >> 8), 255})

				// default: leave fully transparent (NRGBA zero value)
			}
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, out); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
