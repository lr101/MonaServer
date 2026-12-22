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

// BootstrapServicer implements genserver.BootstrapAPIServicer.
type BootstrapServicer struct {
	user       *service.User
	group      *service.Group
	like       *service.Like
	pinDesigns *service.GroupPinDesignCatalogService
	q          *db.Queries
}

func NewBootstrapServicer(
	user *service.User,
	group *service.Group,
	like *service.Like,
	pinDesigns *service.GroupPinDesignCatalogService,
	q *db.Queries,
) *BootstrapServicer {
	return &BootstrapServicer{
		user:       user,
		group:      group,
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

	// 1. User profile + XP + presigned profile URLs.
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
		info.SelectedBatch, err = s.q.GetSelectedUserAchievementID(workCtx, uid)
		if err != nil {
			recordErr(err)
			return
		}
		info.BestSeason, err = s.q.GetBestUserSeason(workCtx, uid)
		if err != nil {
			recordErr(err)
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
			if img, err := s.user.ProfileImageURL(workCtx, uid, false); err == nil && img != nil {
				userProfileImage = *img
			}
			if small, err := s.user.ProfileImageURL(workCtx, uid, true); err == nil && small != nil {
				userProfileImageSmall = *small
			}
		}
	}()

	// 2. User like count.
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

	// 3. User achievements (skip recomputation on incremental sync when no
	// achievement-relevant activity occurred since `since`).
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

	// 4. Joined groups -> then pins, profile pin IDs, pin design catalogs, and deleted pins in parallel.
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

		// 4a. Deduplicated pins for joined groups + user's own profile pins (without per-pin presigned URLs).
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
				out[i] = pinToDto(p)
			}
			pinDtos = out
		}()

		// 4b. Complete set of active profile pin IDs for the current user.
		subWg.Add(1)
		go func() {
			defer subWg.Done()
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

		// 4c. Bulk pin design catalogs for joined groups (only emit groups with custom/unlocked styles).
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

		// 4d. Deleted pins (only needed for incremental syncs).
		if !fullSync {
			subWg.Add(1)
			go func() {
				defer subWg.Done()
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
