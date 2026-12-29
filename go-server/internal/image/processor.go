package image

import (
	"bytes"
	"embed"
	"encoding/binary"
	"image"
	"image/jpeg"
	"image/png"

	"github.com/bbrks/go-blurhash"
	"github.com/disintegration/imaging"
)

var (
	pinPhotoMask *image.NRGBA
	pinBorder    *image.NRGBA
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

func mustLoad(name string) *image.NRGBA {
	data, err := assets.ReadFile(name)
	if err != nil {
		panic(err)
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		panic(err)
	}
	return imaging.Clone(img)
}

var pngSignature = []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}

func decodeImage(raw []byte) (image.Image, error) {
	img, err := imaging.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	return applyEXIFOrientation(img, readEXIFOrientation(raw)), nil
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
		case 3:
			val = uint32(order.Uint16(tiff[entryStart+8 : entryStart+10]))
		case 4:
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

func encodeJPEG(img image.Image, quality int) ([]byte, error) {
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: quality}); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func ProcessProfileImages(raw []byte) (large, small []byte, err error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, nil, err
	}
	quality := taggedJPEGQuality(len(raw))
	largeImg := imaging.Fit(img, 500, 500, imaging.CatmullRom)
	large, err = encodeJPEG(largeImg, quality)
	if err != nil {
		return nil, nil, err
	}
	smallImg := imaging.Fit(largeImg, 100, 100, imaging.CatmullRom)
	small, err = encodeJPEG(smallImg, quality)
	if err != nil {
		return nil, nil, err
	}
	return large, small, nil
}

func ProcessGroupImages(raw []byte) (pin, large, small []byte, err error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, nil, nil, err
	}
	quality := taggedJPEGQuality(len(raw))
	largeImg := imaging.Fit(img, 500, 500, imaging.CatmullRom)
	large, err = encodeJPEG(largeImg, quality)
	if err != nil {
		return nil, nil, nil, err
	}
	smallImg := imaging.Fit(largeImg, 100, 100, imaging.CatmullRom)
	small, err = encodeJPEG(smallImg, quality)
	if err != nil {
		return nil, nil, nil, err
	}
	pin, err = composePinFromImage(largeImg)
	if err != nil {
		return nil, nil, nil, err
	}
	return pin, large, small, nil
}

func ProcessPinImage(raw []byte) (compressed, thumbnail []byte, hash string, err error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, nil, "", err
	}
	fullImg := imaging.Resize(img, 720, 960, imaging.CatmullRom)
	compressed, err = encodeJPEG(fullImg, taggedJPEGQuality(len(raw)))
	if err != nil {
		return nil, nil, "", err
	}
	thumbImg := imaging.Fit(fullImg, 320, 427, imaging.CatmullRom)
	thumbnail, err = encodeJPEG(thumbImg, 72)
	if err != nil {
		return nil, nil, "", err
	}
	tinyImg := imaging.Resize(thumbImg, 64, 85, imaging.Box)
	hash, err = blurhash.Encode(3, 2, tinyImg)
	if err != nil {
		return nil, nil, "", err
	}
	return compressed, thumbnail, hash, nil
}

func CompressPinThumbnailJPEG(raw []byte) ([]byte, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return nil, err
	}
	img = imaging.Fit(img, 320, 427, imaging.CatmullRom)
	return encodeJPEG(img, 72)
}

func PinImageBlurhash(raw []byte) (string, error) {
	img, err := decodeImage(raw)
	if err != nil {
		return "", err
	}
	img = imaging.Resize(img, 64, 85, imaging.Box)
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

func nrgbaAlphaNonZero(img *image.NRGBA, x, y int) bool {
	if x < 0 || y < 0 || x >= img.Rect.Dx() || y >= img.Rect.Dy() {
		return false
	}
	return img.Pix[y*img.Stride+x*4+3] != 0
}

func composePinFromImage(raw image.Image) ([]byte, error) {
	diam := pinDiameter
	photo := imaging.Fill(raw, diam, diam, imaging.Center, imaging.CatmullRom)

	out := image.NewNRGBA(image.Rect(0, 0, pinW, pinH))
	for y := 0; y < pinH; y++ {
		outRow := y * out.Stride
		borderRow := y * pinBorder.Stride
		for x := 0; x < pinW; x++ {
			outIdx := outRow + x*4
			switch {
			case x >= pinXOffset && x < pinXOffset+diam &&
				y >= pinYOffset && y < pinYOffset+diam &&
				nrgbaAlphaNonZero(pinPhotoMask, x, y):
				pIdx := (y-pinYOffset)*photo.Stride + (x-pinXOffset)*4
				out.Pix[outIdx] = photo.Pix[pIdx]
				out.Pix[outIdx+1] = photo.Pix[pIdx+1]
				out.Pix[outIdx+2] = photo.Pix[pIdx+2]
				out.Pix[outIdx+3] = 255

			case nrgbaAlphaNonZero(pinBorder, x, y):
				bIdx := borderRow + x*4
				out.Pix[outIdx] = pinBorder.Pix[bIdx]
				out.Pix[outIdx+1] = pinBorder.Pix[bIdx+1]
				out.Pix[outIdx+2] = pinBorder.Pix[bIdx+2]
				out.Pix[outIdx+3] = 255
			}
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, out); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
