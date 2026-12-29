package handler

import (
	"context"
	"net/http"
	"sync"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

const (
	maxBatchReadRequests    = 100
	maxBatchReadConcurrency = 8
)

var batchReadKinds = map[string]struct{}{
	"pinImage":          {},
	"pinImageThumbnail": {},
	"userImageSmall":    {},
	"userImage":         {},
	"groupImageSmall":   {},
	"groupImage":        {},
	"groupPinImage":     {},
	"user":              {},
	"pinLikes":          {},
	"userProgression":   {},
	"groupProgression":  {},
}

type BatchServicer struct {
	pins   *PinsServicer
	users  *UsersServicer
	groups *GroupsServicer
	likes  *LikesServicer
}

func NewBatchServicer(pins *PinsServicer, users *UsersServicer, groups *GroupsServicer, likes *LikesServicer) *BatchServicer {
	return &BatchServicer{pins: pins, users: users, groups: groups, likes: likes}
}

func BatchAPIErrorHandler(w http.ResponseWriter, r *http.Request, err error, result *genserver.ImplResponse) {
	if result == nil {
		code := http.StatusBadRequest
		_ = genserver.EncodeJSONResponse(err.Error(), &code, w)
		return
	}
	genserver.DefaultErrorHandler(w, r, err, result)
}

func (s *BatchServicer) BatchRead(ctx context.Context, request genserver.BatchReadRequest) (genserver.ImplResponse, error) {
	viewerID, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if len(request.Requests) < 1 || len(request.Requests) > maxBatchReadRequests {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	for _, item := range request.Requests {
		if _, ok := batchReadKinds[item.Kind]; !ok {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		if _, err := uuid.Parse(item.Id); err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
	}

	userIDs := batchItemIDs(request.Requests, "userProgression")
	groupIDs := batchItemIDs(request.Requests, "groupProgression")
	pinImageIDs := batchItemIDsForKinds(request.Requests, "pinImage", "pinImageThumbnail")
	userImageIDs := batchItemIDsForKinds(request.Requests, "userImage", "userImageSmall")
	groupImageIDs := batchItemIDsForKinds(request.Requests, "groupImage", "groupImageSmall", "groupPinImage")
	userInfoIDs := batchItemIDs(request.Requests, "user")
	pinLikeIDs := batchItemIDs(request.Requests, "pinLikes")

	var (
		userProgressions  map[uuid.UUID]service.AvatarLevelProgression
		groupProgressions map[uuid.UUID]service.GroupAvatarProgression
		visiblePins       map[uuid.UUID]bool
		userPictures      map[uuid.UUID]bool
		visibleGroups     map[uuid.UUID]bool
		usersBatch        map[uuid.UUID]db.BatchUserInfo
		userSeasons       map[uuid.UUID]*db.SeasonItem
		pinLikesBatch     map[uuid.UUID]db.BatchPinLikes

		prefetchCtx, cancelPrefetch = context.WithCancel(ctx)
		prefetchErr                 error
		prefetchErrOnce             sync.Once
		prefetchWg                  sync.WaitGroup
	)
	defer cancelPrefetch()
	recordPrefetchErr := func(err error) {
		if err != nil {
			prefetchErrOnce.Do(func() {
				prefetchErr = err
				cancelPrefetch()
			})
		}
	}

	if len(userIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.users.user.AvatarProgressions(prefetchCtx, userIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			userProgressions = loaded
		}()
	}
	if len(groupIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.groups.group.AvatarProgressions(prefetchCtx, viewerID, groupIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			groupProgressions = loaded
		}()
	}
	if len(pinImageIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.pins.q.GetVisiblePinsForBatch(prefetchCtx, viewerID, pinImageIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			visiblePins = loaded
		}()
	}
	if len(userImageIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.users.user.ProfilePicturesByIDs(prefetchCtx, userImageIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			userPictures = loaded
		}()
	}
	if len(groupImageIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.groups.group.VisibleGroupsByIDs(prefetchCtx, viewerID, groupImageIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			visibleGroups = loaded
		}()
	}
	if len(userInfoIDs) > 0 {
		prefetchWg.Add(2)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.users.q.GetUsersBatchInfoByIDs(prefetchCtx, userInfoIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			usersBatch = loaded
		}()
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.users.q.GetBestUserSeasonsByUserIDs(prefetchCtx, userInfoIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			userSeasons = loaded
		}()
	}
	if len(pinLikeIDs) > 0 {
		prefetchWg.Add(1)
		go func() {
			defer prefetchWg.Done()
			loaded, err := s.likes.like.BatchByPins(prefetchCtx, viewerID, pinLikeIDs)
			if err != nil {
				recordPrefetchErr(err)
				return
			}
			pinLikesBatch = loaded
		}()
	}
	prefetchWg.Wait()
	if prefetchErr != nil {
		return serviceErrResp(ctx, prefetchErr), nil
	}

	cache := make(map[string]genserver.BatchReadResult, len(request.Requests))
	uniqueItems := make([]genserver.BatchReadItem, 0, len(request.Requests))
	uniqueKeys := make([]string, 0, len(request.Requests))
	uniqueSeen := make(map[string]struct{}, len(request.Requests))
	for _, item := range request.Requests {
		key := item.Kind + "\x00" + item.Id
		switch item.Kind {
		case "userProgression":
			if _, ok := cache[key]; !ok {
				cache[key] = readUserProgression(item, userProgressions)
			}
		case "groupProgression":
			if _, ok := cache[key]; !ok {
				cache[key] = readGroupProgression(item, groupProgressions)
			}
		case "pinImage", "pinImageThumbnail":
			if _, ok := cache[key]; !ok {
				id, _ := uuid.Parse(item.Id)
				hasBlurhash, visible := visiblePins[id]
				if !visible {
					cache[key] = genserver.BatchReadResult{Kind: item.Kind, Id: item.Id, Status: http.StatusForbidden}
				} else if item.Kind == "pinImage" || hasBlurhash {
					cache[key] = s.readPinImageDirect(ctx, item, id, hasBlurhash)
				} else if _, seen := uniqueSeen[key]; !seen {
					uniqueSeen[key] = struct{}{}
					uniqueItems = append(uniqueItems, item)
					uniqueKeys = append(uniqueKeys, key)
				}
			}
		case "userImage", "userImageSmall":
			if _, ok := cache[key]; !ok {
				cache[key] = s.readUserImageDirect(ctx, item, userPictures)
			}
		case "groupImage", "groupImageSmall", "groupPinImage":
			if _, ok := cache[key]; !ok {
				cache[key] = s.readGroupImageDirect(ctx, item, visibleGroups)
			}
		case "user":
			if _, ok := cache[key]; !ok {
				cache[key] = readUserInfoDirect(item, viewerID, usersBatch, userSeasons)
			}
		case "pinLikes":
			if _, ok := cache[key]; !ok {
				cache[key] = readPinLikesDirect(item, pinLikesBatch)
			}
		default:
			if _, ok := uniqueSeen[key]; !ok {
				uniqueSeen[key] = struct{}{}
				uniqueItems = append(uniqueItems, item)
				uniqueKeys = append(uniqueKeys, key)
			}
		}
	}

	if err := ctx.Err(); err != nil {
		return serviceErrResp(ctx, err), nil
	}

	if len(uniqueItems) == 1 {
		cache[uniqueKeys[0]] = s.readOne(ctx, uniqueItems[0])
	} else if len(uniqueItems) > 1 {
		uniqueResults := make([]genserver.BatchReadResult, len(uniqueItems))
		workers := maxBatchReadConcurrency
		if len(uniqueItems) < workers {
			workers = len(uniqueItems)
		}
		jobs := make(chan int, len(uniqueItems))
		for idx := range uniqueItems {
			jobs <- idx
		}
		close(jobs)

		var wg sync.WaitGroup
		wg.Add(workers)
		for range workers {
			go func() {
				defer wg.Done()
				for idx := range jobs {
					if ctx.Err() != nil {
						return
					}
					uniqueResults[idx] = s.readOne(ctx, uniqueItems[idx])
				}
			}()
		}
		wg.Wait()
		if err := ctx.Err(); err != nil {
			return serviceErrResp(ctx, err), nil
		}
		for idx, key := range uniqueKeys {
			cache[key] = uniqueResults[idx]
		}
	}

	if err := ctx.Err(); err != nil {
		return serviceErrResp(ctx, err), nil
	}

	results := make([]genserver.BatchReadResult, 0, len(request.Requests))
	for _, item := range request.Requests {
		key := item.Kind + "\x00" + item.Id
		results = append(results, cache[key])
	}
	return genserver.Response(http.StatusOK, genserver.BatchReadResponse{Results: results}), nil
}

func batchItemIDs(items []genserver.BatchReadItem, kind string) []uuid.UUID {
	return batchItemIDsForKinds(items, kind)
}

func batchItemIDsForKinds(items []genserver.BatchReadItem, kinds ...string) []uuid.UUID {
	ids := make([]uuid.UUID, 0)
	seen := make(map[uuid.UUID]struct{})
	for _, item := range items {
		matched := false
		for _, kind := range kinds {
			if item.Kind == kind {
				matched = true
				break
			}
		}
		if !matched {
			continue
		}
		id, _ := uuid.Parse(item.Id)
		if _, ok := seen[id]; ok {
			continue
		}
		seen[id] = struct{}{}
		ids = append(ids, id)
	}
	return ids
}

func (s *BatchServicer) readPinImageDirect(ctx context.Context, item genserver.BatchReadItem, id uuid.UUID, hasBlurhash bool) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	var u *string
	var err error
	if item.Kind == "pinImageThumbnail" {
		u, err = s.pins.pin.ThumbnailImageURLFast(ctx, id, hasBlurhash)
	} else {
		u, err = s.pins.pin.ImageURL(ctx, id)
	}
	if err != nil {
		result.Status = int32(serviceErrResp(ctx, err).Code)
		return result
	}
	result.Status = http.StatusOK
	if u != nil {
		result.ImageUrl = *u
	}
	return result
}

func (s *BatchServicer) readUserImageDirect(ctx context.Context, item genserver.BatchReadItem, pictures map[uuid.UUID]bool) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	hasPicture, ok := pictures[id]
	if !ok {
		result.Status = http.StatusNotFound
		return result
	}
	if !hasPicture {
		result.Status = http.StatusOK
		return result
	}
	u, err := s.users.user.ProfileImageURLDirect(ctx, id, item.Kind == "userImageSmall")
	if err != nil {
		result.Status = int32(serviceErrResp(ctx, err).Code)
		return result
	}
	result.Status = http.StatusOK
	if u != nil {
		result.ImageUrl = *u
	}
	return result
}

func (s *BatchServicer) readGroupImageDirect(ctx context.Context, item genserver.BatchReadItem, visibleGroups map[uuid.UUID]bool) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	if !visibleGroups[id] {
		result.Status = http.StatusForbidden
		return result
	}
	var u *string
	var err error
	switch item.Kind {
	case "groupImageSmall":
		u, err = s.groups.group.ProfileImageURLDirect(ctx, id, true)
	case "groupImage":
		u, err = s.groups.group.ProfileImageURLDirect(ctx, id, false)
	case "groupPinImage":
		u, err = s.groups.group.PinImageURLDirect(ctx, id)
	}
	if err != nil {
		result.Status = int32(serviceErrResp(ctx, err).Code)
		return result
	}
	result.Status = http.StatusOK
	if u != nil {
		result.ImageUrl = *u
	}
	return result
}

func readUserProgression(item genserver.BatchReadItem, progressions map[uuid.UUID]service.AvatarLevelProgression) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	progression, ok := progressions[id]
	if !ok {
		result.Status = http.StatusNotFound
		return result
	}
	result.Status = http.StatusOK
	result.Progression = progressionDto(progression)
	return result
}

func readGroupProgression(item genserver.BatchReadItem, progressions map[uuid.UUID]service.GroupAvatarProgression) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	groupProgression, ok := progressions[id]
	if !ok {
		result.Status = http.StatusNotFound
		return result
	}
	if !groupProgression.Visible {
		result.Status = http.StatusForbidden
		return result
	}
	result.Status = http.StatusOK
	result.Progression = progressionDto(groupProgression.Progression)
	return result
}

func progressionDto(progression service.AvatarLevelProgression) *genserver.ProfileProgressionDto {
	return &genserver.ProfileProgressionDto{
		Level:    progression.Level,
		Fraction: progression.Fraction,
	}
}

func readUserInfoDirect(item genserver.BatchReadItem, viewerID uuid.UUID, users map[uuid.UUID]db.BatchUserInfo, seasons map[uuid.UUID]*db.SeasonItem) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	u, ok := users[id]
	if !ok {
		result.Status = http.StatusNotFound
		return result
	}
	registered := viewerID == id && u.FirebaseToken != nil
	color := u.SelectedBatchColor
	info := &service.UserInfo{
		ID:                    u.ID,
		Username:              u.Username,
		Description:           u.Description,
		Xp:                    u.XP,
		ProfilePictureExists:  u.ProfilePictureExists,
		SelectedBatch:         u.SelectedBatch,
		SelectedBatchColor:    &color,
		BestSeason:            seasons[id],
		IsMessagingRegistered: &registered,
	}
	dto := toUserInfoDto(info)
	result.Status = http.StatusOK
	result.User = &dto
	return result
}

func readPinLikesDirect(item genserver.BatchReadItem, likes map[uuid.UUID]db.BatchPinLikes) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	id, _ := uuid.Parse(item.Id)
	entry, ok := likes[id]
	if !ok || !entry.Exists {
		result.Status = http.StatusNotFound
		return result
	}
	if !entry.Visible {
		result.Status = http.StatusForbidden
		return result
	}
	dto := genserver.PinLikeDto{
		LikeCount:   int32(entry.LikeCount),
		LikedByUser: entry.LikedByUser,
	}
	result.Status = http.StatusOK
	result.Likes = &dto
	return result
}

func (s *BatchServicer) readOne(ctx context.Context, item genserver.BatchReadItem) genserver.BatchReadResult {
	result := genserver.BatchReadResult{Kind: item.Kind, Id: item.Id}
	if item.Kind == "pinImageThumbnail" {
		id, _ := uuid.Parse(item.Id)
		u, err := s.pins.pin.ThumbnailImageURL(ctx, id)
		if err != nil {
			result.Status = int32(serviceErrResp(ctx, err).Code)
			return result
		}
		result.Status = http.StatusOK
		if u != nil {
			result.ImageUrl = *u
		}
		return result
	}
	result.Status = http.StatusBadRequest
	return result
}
