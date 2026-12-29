package handler

import (
	"context"
	"net/http"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

const bootstrapPresignedPinsLimit = 30

type BootstrapServicer struct {
	user       *service.User
	group      *service.Group
	pin        *service.Pin
	like       *service.Like
	pinDesigns *service.GroupPinDesignCatalogService
	q          *db.Queries
}

func NewBootstrapServicer(
	user *service.User,
	group *service.Group,
	pin *service.Pin,
	like *service.Like,
	pinDesigns *service.GroupPinDesignCatalogService,
	q *db.Queries,
) *BootstrapServicer {
	return &BootstrapServicer{
		user:       user,
		group:      group,
		pin:        pin,
		like:       like,
		pinDesigns: pinDesigns,
		q:          q,
	}
}

func (s *BootstrapServicer) SyncBootstrap(ctx context.Context, since time.Time) (genserver.ImplResponse, error) {
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}

	syncCursor := time.Now().UTC()
	fullSync := since.IsZero()
	var updatedAfter *time.Time
	if !fullSync {
		t := since.UTC()
		updatedAfter = &t
	}

	workCtx, cancel := context.WithCancel(ctx)
	defer cancel()

	var (
		firstErr  error
		errOnce   sync.Once
		recordErr = func(err error) {
			if err != nil {
				errOnce.Do(func() {
					firstErr = err
					cancel()
				})
			}
		}

		userNotFound          bool
		userDto               genserver.UserInfoDto
		userXpDto             genserver.UserXpDto
		userProfileImage      string
		userProfileImageSmall string
		userLikeCount         int64
		achievementDtos       []genserver.UserAchievementsDtoInner
		achievementsUnchanged bool
		groupDtos             []genserver.GroupDto
		pinDesignDtos         map[string]genserver.GroupPinDesignCatalogDto
		pinDtos               []genserver.PinWithOptionalImageDto
		profilePinIDs         []string
		deletedPinIDs         []string
	)

	var wg sync.WaitGroup

	wg.Add(1)
	go func() {
		defer wg.Done()
		u, err := s.user.Get(workCtx, uid)
		if err != nil {
			recordErr(err)
			return
		}
		if u == nil {
			userNotFound = true
			cancel()
			return
		}
		info := service.ToPublicUserInfo(u)
		var userSubWg sync.WaitGroup
		userSubWg.Add(2)
		go func() {
			defer userSubWg.Done()
			selectedBatch, err := s.q.GetSelectedUserAchievementID(workCtx, uid)
			if err != nil {
				recordErr(err)
				return
			}
			info.SelectedBatch = selectedBatch
		}()
		go func() {
			defer userSubWg.Done()
			bestSeason, err := s.q.GetBestUserSeason(workCtx, uid)
			if err != nil {
				recordErr(err)
				return
			}
			info.BestSeason = bestSeason
		}()
		userSubWg.Wait()
		if workCtx.Err() != nil {
			return
		}
		registered := u.FirebaseToken != nil
		info.IsMessagingRegistered = &registered
		userDto = toUserInfoDto(info)

		progress := service.ProgressForXP(u.XP)
		userXpDto = genserver.UserXpDto{
			TotalXp:        int32(u.XP),
			CurrentLevel:   progress.Level,
			CurrentLevelXp: progress.CurrentLevel,
			NextLevelXp:    progress.NextLevel,
		}
		if u.ProfilePictureExists {
			if img, err := s.user.ProfileImageURLDirect(workCtx, uid, false); err == nil && img != nil {
				userProfileImage = *img
			}
			if small, err := s.user.ProfileImageURLDirect(workCtx, uid, true); err == nil && small != nil {
				userProfileImageSmall = *small
			}
		}
	}()

	wg.Add(1)
	go func() {
		defer wg.Done()
		likes, err := s.like.UserLikes(workCtx, uid)
		if err != nil {
			recordErr(err)
			return
		}
		if likes != nil {
			userLikeCount = likes.LikeCount
		}
	}()

	wg.Add(1)
	go func() {
		defer wg.Done()
		if !fullSync {
			changed, err := s.q.HasUserAchievementActivitySince(workCtx, uid, since.UTC())
			if err == nil && !changed {
				achievementsUnchanged = true
				achievementDtos = []genserver.UserAchievementsDtoInner{}
				return
			}
		}
		items, err := s.q.GetAchievementProgress(workCtx, uid)
		if err != nil {
			recordErr(err)
			return
		}
		dtos := make([]genserver.UserAchievementsDtoInner, 0, len(items))
		for _, a := range items {
			rewardType := a.RewardType
			dtos = append(dtos, genserver.UserAchievementsDtoInner{
				AchievementId:     a.ID,
				Name:              a.Name,
				Description:       a.Description,
				Track:             a.Track,
				Difficulty:        a.Difficulty,
				RewardType:        &rewardType,
				RewardColor:       a.RewardColor,
				RewardXp:          a.RewardXP,
				Claimable:         a.Claimable,
				RewardAvailable:   &a.RewardAvailable,
				DefinitionVersion: a.DefinitionVersion,
				Claimed:           a.Claimed,
				CurrentValue:      a.CurrentValue,
				ThresholdValue:    a.Threshold,
				ThresholdUp:       a.ThresholdUp,
			})
		}
		achievementDtos = dtos
	}()

	wg.Add(1)
	go func() {
		defer wg.Done()
		ids, err := s.q.ListUserProfilePinIDs(workCtx, uid)
		if err != nil {
			recordErr(err)
			return
		}
		out := make([]string, len(ids))
		for i, id := range ids {
			out[i] = id.String()
		}
		profilePinIDs = out
	}()

	if !fullSync {
		wg.Add(1)
		go func() {
			defer wg.Done()
			ids, err := s.q.ListDeletedPinsAfter(workCtx, since.UTC())
			if err != nil {
				recordErr(err)
				return
			}
			out := make([]string, len(ids))
			for i, id := range ids {
				out[i] = id.String()
			}
			deletedPinIDs = out
		}()
	} else {
		deletedPinIDs = []string{}
	}

	wg.Add(1)
	go func() {
		defer wg.Done()
		withUser := true
		groups, err := s.group.Search(workCtx, nil, &uid, &withUser, true, 0, 0, nil)
		if err != nil {
			recordErr(err)
			return
		}
		groupIDs := make([]uuid.UUID, len(groups.Groups))
		groupDtos = make([]genserver.GroupDto, len(groups.Groups))
		for i, g := range groups.Groups {
			groupIDs[i] = g.ID
			groupDtos[i] = toGroupDto(g, true)
		}

		var subWg sync.WaitGroup

		subWg.Add(1)
		go func() {
			defer subWg.Done()
			pins, err := s.q.ListUpdatedPinsForBootstrap(workCtx, uid, groupIDs, updatedAfter)
			if err != nil {
				recordErr(err)
				return
			}
			out := make([]genserver.PinWithOptionalImageDto, len(pins))
			for i, p := range pins {
				dto := pinToDto(p)
				if i < bootstrapPresignedPinsLimit {
					if imgURL, _ := s.pin.ImageURL(workCtx, p.ID); imgURL != nil {
						dto.Image = *imgURL
					}
					if p.ImageBlurhash != nil && *p.ImageBlurhash != "" {
						if thumbURL, _ := s.pin.ThumbnailImageURLFast(workCtx, p.ID, true); thumbURL != nil {
							dto.ImageThumbnail = *thumbURL
						}
					}
				}
				out[i] = dto
			}
			pinDtos = out
		}()

		subWg.Add(1)
		go func() {
			defer subWg.Done()
			catalogs := make(map[string]genserver.GroupPinDesignCatalogDto)
			if s.pinDesigns != nil && len(groupIDs) > 0 {
				loaded, err := s.pinDesigns.GetMany(workCtx, groupIDs)
				if err != nil {
					recordErr(err)
					return
				}
				for gid, catalog := range loaded {
					if catalog.Revision > 1 || len(catalog.Designs) > 1 {
						catalogs[gid.String()] = toGroupPinDesignCatalogDto(catalog)
					}
				}
			}
			pinDesignDtos = catalogs
		}()

		subWg.Wait()
	}()

	wg.Wait()

	if userNotFound {
		return genserver.Response(http.StatusNotFound, nil), nil
	}
	if firstErr != nil {
		return serviceErrResp(ctx, firstErr), nil
	}
	if achievementDtos == nil {
		achievementDtos = []genserver.UserAchievementsDtoInner{}
	}
	if groupDtos == nil {
		groupDtos = []genserver.GroupDto{}
	}
	if pinDesignDtos == nil {
		pinDesignDtos = map[string]genserver.GroupPinDesignCatalogDto{}
	}
	if pinDtos == nil {
		pinDtos = []genserver.PinWithOptionalImageDto{}
	}
	if profilePinIDs == nil {
		profilePinIDs = []string{}
	}
	if deletedPinIDs == nil {
		deletedPinIDs = []string{}
	}

	return genserver.Response(http.StatusOK, genserver.BootstrapSyncDto{
		SyncCursor:            syncCursor,
		FullSync:              fullSync,
		User:                  userDto,
		UserProfileImage:      userProfileImage,
		UserProfileImageSmall: userProfileImageSmall,
		UserXp:                userXpDto,
		UserLikeCount:         userLikeCount,
		Achievements:          achievementDtos,
		AchievementsUnchanged: achievementsUnchanged,
		Groups:                groupDtos,
		GroupPinDesigns:       pinDesignDtos,
		Pins:                  pinDtos,
		ProfilePinIds:         profilePinIDs,
		DeletedPins:           deletedPinIDs,
	}), nil
}

var _ genserver.BootstrapAPIServicer = (*BootstrapServicer)(nil)
