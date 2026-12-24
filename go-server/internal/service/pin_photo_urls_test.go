package service

import (
	"context"
	"net/url"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/lrprojects/monaserver/internal/db"
)

type countingPresignStore struct {
	getIfExistsCalls int
}

func (s *countingPresignStore) Put(context.Context, string, []byte, string) error { return nil }
func (s *countingPresignStore) Remove(context.Context, string) error              { return nil }
func (s *countingPresignStore) GetIfExists(context.Context, string) ([]byte, bool, error) {
	s.getIfExistsCalls++
	return nil, false, nil
}
func (s *countingPresignStore) PresignedGet(_ context.Context, key string) (string, error) {
	return "https://storage.example.test/photos/" + key, nil
}

func TestThumbnailImageURLFastSkipsObjectStoreReadsWhenBlurhashKnown(t *testing.T) {
	store := &countingPresignStore{}
	svc := &Pin{obj: store}
	id := uuid.New()
	got, err := svc.ThumbnailImageURLFast(context.Background(), id, true)
	if err != nil {
		t.Fatalf("ThumbnailImageURLFast: %v", err)
	}
	want := "https://storage.example.test/photos/" + PinThumbnailKey(PinKey(id))
	if got == nil || *got != want {
		t.Fatalf("ThumbnailImageURLFast = %v, want %q", got, want)
	}
	if store.getIfExistsCalls != 0 {
		t.Fatalf("ThumbnailImageURLFast made %d GetIfExists calls, want 0", store.getIfExistsCalls)
	}
}

func TestPhotoDTOKeepsFullAndThumbnailURLsDistinct(t *testing.T) {
	obj, err := NewObject("127.0.0.1:9100", "storage.example.test", "testkey", "testsecret", "photos", false, false, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	svc := &Pin{obj: obj}
	blurhash := "already-stored"
	for _, tc := range []struct {
		name          string
		key           string
		fullPath      string
		thumbnailPath string
	}{
		{"original", "pins/original.png", "/photos/pins/original.png", "/photos/pins/original.png.v2.thumbnail.jpg"},
		{"update", "pins/pin/photos/update.jpg", "/photos/pins/pin/photos/update.jpg", "/photos/pins/pin/photos/update.jpg.v2.thumbnail.jpg"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			photo, err := svc.photoDTO(context.Background(), db.PinPhoto{ImageKey: tc.key, ImageBlurhash: &blurhash})
			if err != nil {
				t.Fatal(err)
			}
			for _, variant := range []struct {
				name  string
				value *string
				want  string
			}{
				{"full", photo.Image, tc.fullPath},
				{"thumbnail", photo.ImageThumbnail, tc.thumbnailPath},
			} {
				if variant.value == nil {
					t.Fatalf("%s URL is missing", variant.name)
				}
				parsed, err := url.Parse(*variant.value)
				if err != nil {
					t.Fatal(err)
				}
				if parsed.Path != variant.want {
					t.Errorf("%s object path = %q, want %q", variant.name, parsed.Path, variant.want)
				}
			}
		})
	}
}
