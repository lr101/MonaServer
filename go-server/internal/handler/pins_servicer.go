package handler

import (
	"context"
	"encoding/base64"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

type pinCreateKeyContextKey struct{}

func CapturePinCreateIdempotency(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && r.URL.Path == "/api/v2/pins" {
			key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
			r = r.WithContext(context.WithValue(r.Context(), pinCreateKeyContextKey{}, key))
		}
		next.ServeHTTP(w, r)
	})
}

type PinsServicer struct {
	pin   *service.Pin
	group *service.Group
	guard *service.Guard
	q     *db.Queries
}

func NewPinsServicer(pin *service.Pin, group *service.Group, guard *service.Guard, q *db.Queries) *PinsServicer {
	return &PinsServicer{pin: pin, group: group, guard: guard, q: q}
}

func (s *PinsServicer) GetPinImagesByIds(ctx context.Context, ids []string, groupID, userID string, withImage bool, compression, height, page, size int32, updatedAfter, beforeCreationDate time.Time, beforeID string) (genserver.ImplResponse, error) {
	caller, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	parsedIDs := make([]uuid.UUID, 0, len(ids))
	for _, raw := range ids {
		id, err := uuid.Parse(raw)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		parsedIDs = append(parsedIDs, id)
	}
	var gid *uuid.UUID
	if groupID != "" {
		id, err := uuid.Parse(groupID)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		gid = &id
	}
	var creatorID *uuid.UUID
	if userID != "" {
		id, err := uuid.Parse(userID)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		creatorID = &id
	}
	var after *time.Time
	if !updatedAfter.IsZero() {
		after = &updatedAfter
	}
	var beforeDate *time.Time
	if !beforeCreationDate.IsZero() {
		beforeDate = &beforeCreationDate
	}
	var beforePinID *uuid.UUID
	if beforeID != "" {
		id, err := uuid.Parse(beforeID)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		beforePinID = &id
	}
	if (beforeDate == nil) != (beforePinID == nil) {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	limit := size
	offset := page * size
	if len(parsedIDs) > 0 {
		limit = 0
		offset = 0
	}
	if beforeDate != nil {
		offset = 0
	}
	syncCursor := time.Now().UTC()
	var (
		pins       []db.Pin
		pinsErr    error
		deletedIDs []uuid.UUID
		delErr     error
	)
	if after != nil {
		var wg sync.WaitGroup
		wg.Add(2)
		go func() {
			defer wg.Done()
			pins, pinsErr = s.q.SearchPins(ctx, db.PinSearch{
				CallerID: caller, IDs: parsedIDs, GroupID: gid, CreatorID: creatorID,
				UpdatedAfter: after, BeforeCreationDate: beforeDate, BeforeID: beforePinID,
				Limit: limit, Offset: offset,
			})
		}()
		go func() {
			defer wg.Done()
			deletedIDs, delErr = s.q.ListDeletedPinsAfter(ctx, *after)
		}()
		wg.Wait()
	} else {
		pins, pinsErr = s.q.SearchPins(ctx, db.PinSearch{
			CallerID: caller, IDs: parsedIDs, GroupID: gid, CreatorID: creatorID,
			UpdatedAfter: after, BeforeCreationDate: beforeDate, BeforeID: beforePinID,
			Limit: limit, Offset: offset,
		})
	}
	if pinsErr != nil {
		return serviceErrResp(ctx, pinsErr), nil
	}
	if delErr != nil {
		return serviceErrResp(ctx, delErr), nil
	}
	items := make([]genserver.PinWithOptionalImageDto, 0, len(pins))
	for _, p := range pins {
		dto := pinToDto(p)
		if withImage {
			if imgURL, _ := s.pin.ImageURL(ctx, p.ID); imgURL != nil {
				dto.Image = *imgURL
			}
			if p.ImageBlurhash != nil && *p.ImageBlurhash != "" {
				if thumbURL, _ := s.pin.ThumbnailImageURLFast(ctx, p.ID, true); thumbURL != nil {
					dto.ImageThumbnail = *thumbURL
				}
			}
		}
		items = append(items, dto)
	}
	deleted := make([]string, 0, len(deletedIDs))
	for _, id := range deletedIDs {
		deleted = append(deleted, id.String())
	}
	return genserver.Response(http.StatusOK, genserver.PinsSyncDto{
		SyncCursor: &syncCursor,
		Items:      items,
		Deleted:    deleted,
	}), nil
}

func (s *PinsServicer) CreatePin(ctx context.Context, dto genserver.PinRequestDto) (genserver.ImplResponse, error) {
	var key *uuid.UUID
	if raw, ok := ctx.Value(pinCreateKeyContextKey{}).(string); ok && raw != "" {
		parsed, err := uuid.Parse(raw)
		if err != nil || len(raw) > 36 {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		key = &parsed
	}
	if dto.Image == "" {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, err := uuid.Parse(dto.UserId)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	gid, err := uuid.Parse(dto.GroupId)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	caller, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if !ctxIsAdmin(ctx) {
		isMember, _ := s.guard.IsGroupMember(ctx, gid, caller)
		if !isMember || caller != uid {
			return genserver.Response(http.StatusForbidden, nil), nil
		}
	}
	imgBytes, err := base64.StdEncoding.DecodeString(dto.Image)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	result, err := s.pin.Create(ctx, service.CreatePinInput{
		Latitude:       float64(dto.Latitude),
		Longitude:      float64(dto.Longitude),
		CreationDate:   dto.CreationDate,
		Title:          dto.Title,
		Description:    dto.Description,
		UserID:         uid,
		GroupID:        gid,
		Image:          imgBytes,
		CallerID:       caller,
		IdempotencyKey: key,
	})
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusCreated, pinDTOtoDto(result)), nil
}

func (s *PinsServicer) GetPin(ctx context.Context, pinID string, withImage bool) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if ok2, _ := s.guard.IsPinPublicOrMember(ctx, id, uid); !ok2 {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	dto, err := s.pin.GetWithImage(ctx, id, withImage)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, pinDTOtoDto(dto)), nil
}

func (s *PinsServicer) SetPinPresence(ctx context.Context, pinID string, request genserver.PinPresenceRequestDto) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	var isGone bool
	switch request.State {
	case "here":
		isGone = false
	case "gone":
		isGone = true
	default:
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	userID, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	visible, err := s.guard.IsPinPublicOrMember(ctx, id, userID)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if !visible {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	if err := s.pin.SetGone(ctx, id, userID, isGone); err != nil {
		return serviceErrResp(ctx, err), nil
	}
	result, err := s.pin.Get(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, pinDTOtoDto(result)), nil
}

func (s *PinsServicer) GetPinPhotos(ctx context.Context, pinID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	userID, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	visible, err := s.guard.IsPinPublicOrMember(ctx, id, userID)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if !visible {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	photos, err := s.pin.Photos(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	result := make([]genserver.PinPhotoDto, 0, len(photos))
	for i := range photos {
		result = append(result, pinPhotoToDto(photos[i]))
	}
	return genserver.Response(http.StatusOK, result), nil
}

func (s *PinsServicer) AddPinPhoto(ctx context.Context, pinID string, request genserver.PinPhotoRequestDto) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	userID, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	visible, err := s.guard.IsPinPublicOrMember(ctx, id, userID)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if !visible {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	if len(request.Image) > base64.StdEncoding.EncodedLen(8<<20) {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	imageBytes, err := base64.StdEncoding.DecodeString(request.Image)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	idempotencyKey, err := uuid.Parse(request.IdempotencyKey)
	if err != nil || idempotencyKey == uuid.Nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	photo, err := s.pin.AddPhoto(ctx, id, userID, service.AddPinPhotoInput{
		Image: imageBytes, IdempotencyKey: idempotencyKey,
		Latitude: float64(request.Latitude), Longitude: float64(request.Longitude),
		AccuracyMeters: float64(request.AccuracyMeters), Caption: request.Caption,
	})
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusCreated, pinPhotoToDto(*photo)), nil
}

func (s *PinsServicer) DeletePin(ctx context.Context, pinID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	isCreator, _ := s.guard.IsPinCreator(ctx, id, uid)
	if !isCreator {
		isGroupAdmin, _ := s.guard.IsPinGroupAdmin(ctx, id, uid)
		if !isGroupAdmin {
			return genserver.Response(http.StatusForbidden, nil), nil
		}
	}
	if err := s.pin.Delete(ctx, id); err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, nil), nil
}

func (s *PinsServicer) GetPinImage(ctx context.Context, pinID string) (genserver.ImplResponse, error) {
	return s.pinImageResponse(ctx, pinID, false)
}

func (s *PinsServicer) GetPinImageThumbnail(ctx context.Context, pinID string) (genserver.ImplResponse, error) {
	return s.pinImageResponse(ctx, pinID, true)
}

func (s *PinsServicer) pinImageResponse(ctx context.Context, pinID string, thumbnail bool) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(pinID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if ok2, _ := s.guard.IsPinPublicOrMember(ctx, id, uid); !ok2 {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	var u *string
	if thumbnail {
		u, err = s.pin.ThumbnailImageURL(ctx, id)
	} else {
		u, err = s.pin.ImageURL(ctx, id)
	}
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if u == nil {
		return genserver.Response(http.StatusOK, nil), nil
	}
	return genserver.Response(http.StatusOK, []byte(*u)), nil
}

func (s *PinsServicer) Sync(ctx context.Context, since time.Time) (genserver.ImplResponse, error) {
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	withUser := true
	groups, err := s.group.Search(ctx, nil, &uid, &withUser, true, 0, 0, nil)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	groupIDs := make([]uuid.UUID, 0, len(groups.Groups))
	for _, g := range groups.Groups {
		groupIDs = append(groupIDs, g.ID)
	}
	var (
		deletedPins []uuid.UUID
		delErr      error
		updatedPins []db.Pin
		updErr      error
		wg          sync.WaitGroup
	)
	wg.Add(2)
	go func() {
		defer wg.Done()
		deletedPins, delErr = s.q.ListDeletedPinsAfter(ctx, since)
	}()
	go func() {
		defer wg.Done()
		updatedPins, updErr = s.q.ListUpdatedPinsForGroups(ctx, groupIDs, &since)
	}()
	wg.Wait()
	if delErr != nil {
		return serviceErrResp(ctx, delErr), nil
	}
	if updErr != nil {
		return serviceErrResp(ctx, updErr), nil
	}
	deletedStrs := make([]string, 0, len(deletedPins))
	for _, id := range deletedPins {
		deletedStrs = append(deletedStrs, id.String())
	}
	pinsByGroup := make(map[uuid.UUID][]genserver.PinWithOptionalImageDto)
	for _, p := range updatedPins {
		dto := pinToDto(p)
		if imgURL, _ := s.pin.ImageURL(ctx, p.ID); imgURL != nil {
			dto.Image = *imgURL
		}
		if p.ImageBlurhash != nil && *p.ImageBlurhash != "" {
			if thumbURL, _ := s.pin.ThumbnailImageURLFast(ctx, p.ID, true); thumbURL != nil {
				dto.ImageThumbnail = *thumbURL
			}
		}
		pinsByGroup[p.GroupID] = append(pinsByGroup[p.GroupID], dto)
	}
	groupUpdates := make([]genserver.SyncDtoGroupUpdatesInner, 0, len(groups.Groups))
	for _, g := range groups.Groups {
		dto := toGroupDto(g, true)
		pins := pinsByGroup[g.ID]
		if pins == nil {
			pins = make([]genserver.PinWithOptionalImageDto, 0)
		}
		groupUpdates = append(groupUpdates, genserver.SyncDtoGroupUpdatesInner{
			Group:     dto,
			PinsAdded: pins,
		})
	}
	return genserver.Response(http.StatusOK, genserver.SyncDto{
		DeletedPins:  deletedStrs,
		GroupUpdates: groupUpdates,
	}), nil
}

func pinToDto(p db.Pin) genserver.PinWithOptionalImageDto {
	var creationDate time.Time
	if p.CreationDate != nil {
		creationDate = *p.CreationDate
	}
	isGone := p.IsGone
	imageBlurhash := ""
	if p.ImageBlurhash != nil {
		imageBlurhash = *p.ImageBlurhash
	}
	return genserver.PinWithOptionalImageDto{
		Id:            p.ID.String(),
		CreationDate:  creationDate,
		Latitude:      float32(p.Latitude),
		Longitude:     float32(p.Longitude),
		CreationUser:  p.CreatorID.String(),
		GroupId:       p.GroupID.String(),
		Title:         p.Title,
		Description:   p.Description,
		IsGone:        &isGone,
		ImageBlurhash: imageBlurhash,
	}
}

func pinDTOtoDto(p *service.PinDTO) genserver.PinWithOptionalImageDto {
	var creationDate time.Time
	if p.CreationDate != nil {
		creationDate = *p.CreationDate
	}
	img := ""
	if p.Image != nil {
		img = *p.Image
	}
	imgThumb := ""
	if p.ImageThumbnail != nil {
		imgThumb = *p.ImageThumbnail
	}
	imageBlurhash := ""
	if p.ImageBlurhash != nil {
		imageBlurhash = *p.ImageBlurhash
	}
	isGone := p.IsGone
	return genserver.PinWithOptionalImageDto{
		Id:             p.ID.String(),
		CreationDate:   creationDate,
		Latitude:       float32(p.Latitude),
		Longitude:      float32(p.Longitude),
		CreationUser:   p.UserID.String(),
		GroupId:        p.GroupID.String(),
		Title:          p.Title,
		Description:    p.Description,
		IsGone:         &isGone,
		Image:          img,
		ImageThumbnail: imgThumb,
		ImageBlurhash:  imageBlurhash,
	}
}

func pinPhotoToDto(photo service.PinPhotoDTO) genserver.PinPhotoDto {
	var contributorID *string
	if photo.ContributorID != nil {
		value := photo.ContributorID.String()
		contributorID = &value
	}
	return genserver.PinPhotoDto{
		Id: photo.ID.String(), PinId: photo.PinID.String(),
		ContributorId: contributorID, ContributorUsername: photo.ContributorUsername,
		Image: photo.Image, ImageThumbnail: photo.ImageThumbnail,
		ImageBlurhash: photo.ImageBlurhash, Caption: photo.Caption,
		ObservedAt: photo.ObservedAt, IsOriginal: photo.IsOriginal,
	}
}
