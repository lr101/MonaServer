package db

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgtype"
	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

type GalleryPhoto struct {
	Pin   Pin
	Photo PinPhoto
}
type GalleryPhotoSearch struct {
	CallerID               uuid.UUID
	GroupID, ContributorID *uuid.UUID
	PhotoIDs               []uuid.UUID
	BeforeDate             *time.Time
	BeforeID               *uuid.UUID
	Limit                  int32
}

// CountGalleryPins counts distinct visible pins in a user or group gallery.
func (q *Queries) CountGalleryPins(ctx context.Context, in GalleryPhotoSearch) (int32, error) {
	return q.g.CountGalleryPins(ctx, dbgen.CountGalleryPinsParams{CallerID: pgUUID(in.CallerID), GroupID: pgUUIDPtr(in.GroupID), ContributorID: pgUUIDPtr(in.ContributorID)})
}

func (q *Queries) GalleryPhotos(ctx context.Context, in GalleryPhotoSearch) ([]GalleryPhoto, error) {
	ids := make([]pgtype.UUID, len(in.PhotoIDs))
	for i, id := range in.PhotoIDs {
		ids[i] = pgUUID(id)
	}
	rows, err := q.g.GalleryPhotos(ctx, dbgen.GalleryPhotosParams{CallerID: pgUUID(in.CallerID), GroupID: pgUUIDPtr(in.GroupID), ContributorID: pgUUIDPtr(in.ContributorID), PhotoIds: ids, BeforeDate: pgTZ(in.BeforeDate), BeforeID: pgUUIDPtr(in.BeforeID), Lim: in.Limit})
	if err != nil {
		return nil, err
	}
	out := make([]GalleryPhoto, 0, len(rows))
	for _, row := range rows {
		out = append(out, GalleryPhoto{
			Pin: Pin{
				ID: goUUID(row.PinID), Latitude: row.Latitude.Float64, Longitude: row.Longitude.Float64,
				CreationDate: goTZ(row.CreationDate), UpdateDate: goTZ(row.UpdateDate),
				Title: goText(row.Title), Description: goText(row.Description),
				CreatorID: goUUID(row.CreatorID), GroupID: goUUID(row.GroupID),
				IsGone: row.IsGone, ImageBlurhash: goText(row.PinBlurhash),
			},
			Photo: PinPhoto{
				ID: goUUID(row.PhotoID), PinID: goUUID(row.PinID),
				ContributorID: goUUIDPtr(row.ContributorID), ContributorUsername: row.ContributorUsername,
				ImageKey: row.ImageKey, Caption: goText(row.Caption), ObservedAt: row.ObservedAt.Time,
				IsOriginal: row.IsOriginal, ImageBlurhash: goText(row.PhotoBlurhash),
			},
		})
	}
	return out, nil
}
