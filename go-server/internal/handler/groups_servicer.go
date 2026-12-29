package handler

import (
	"context"
	"encoding/base64"
	"net/http"
	"time"

	"github.com/google/uuid"

	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

type GroupsServicer struct {
	group *service.Group
	guard *service.Guard
}

func NewGroupsServicer(group *service.Group, guard *service.Guard) *GroupsServicer {
	return &GroupsServicer{group: group, guard: guard}
}

func (s *GroupsServicer) GetGroupsByIds(ctx context.Context, ids []string, search, userID string, withUser, withImages bool, page, size int32, updatedAfter time.Time) (genserver.ImplResponse, error) {
	parsedIDs := make([]uuid.UUID, 0, len(ids))
	for _, raw := range ids {
		id, err := uuid.Parse(raw)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		parsedIDs = append(parsedIDs, id)
	}
	var searchPtr *string
	if search != "" {
		searchPtr = &search
	}
	var uidPtr *uuid.UUID
	var withUserPtr *bool
	if userID != "" {
		u, err := uuid.Parse(userID)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		uidPtr = &u
		withUserPtr = &withUser
	}
	var afterPtr *time.Time
	if !updatedAfter.IsZero() {
		afterPtr = &updatedAfter
	}
	result, err := s.group.Search(ctx, searchPtr, uidPtr, withUserPtr, withImages, page, size, afterPtr, parsedIDs...)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	items := make([]genserver.GroupDto, 0, len(result.Groups))
	caller, hasCaller := ctxUserID(ctx)
	allCallerMember := hasCaller && uidPtr != nil && withUserPtr != nil && *withUserPtr && *uidPtr == caller
	var visiblePrivate map[uuid.UUID]bool
	if !allCallerMember && hasCaller {
		privateIDs := make([]uuid.UUID, 0)
		for _, g := range result.Groups {
			if g.Visibility != 0 {
				privateIDs = append(privateIDs, g.ID)
			}
		}
		if len(privateIDs) > 0 {
			visiblePrivate, _ = s.group.VisibleGroupsByIDs(ctx, caller, privateIDs)
		}
	}
	for _, g := range result.Groups {
		includePrivate := g.Visibility == 0 || allCallerMember || visiblePrivate[g.ID]
		items = append(items, toGroupDto(g, includePrivate))
	}
	deleted := make([]string, 0, len(result.Deleted))
	for _, id := range result.Deleted {
		deleted = append(deleted, id.String())
	}
	return genserver.Response(http.StatusOK, genserver.GroupsSyncDto{Items: items, Deleted: deleted}), nil
}

func (s *GroupsServicer) AddGroup(ctx context.Context, dto genserver.CreateGroupDto) (genserver.ImplResponse, error) {
	if dto.ProfileImage == "" {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	groupAdminID := uid
	if dto.GroupAdmin != "" {
		id, err := uuid.Parse(dto.GroupAdmin)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		groupAdminID = id
	}
	if !ctxIsAdmin(ctx) && groupAdminID != uid {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	var imgBytes []byte
	if dto.ProfileImage != "" {
		b, err := base64.StdEncoding.DecodeString(dto.ProfileImage)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		imgBytes = b
	}
	result, err := s.group.Create(ctx, service.CreateGroupInput{
		Name:         dto.Name,
		Description:  strNilable(dto.Description),
		Link:         strNilable(dto.Link),
		Visibility:   int(dto.Visibility),
		GroupAdmin:   groupAdminID,
		ProfileImage: imgBytes,
	})
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusCreated, toGroupDto(result, true)), nil
}

func (s *GroupsServicer) GetGroup(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	dto, err := s.group.GetDTO(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	includePrivate := dto.Visibility == 0
	if !includePrivate {
		uid, ok := ctxUserID(ctx)
		if ok {
			includePrivate, _ = s.guard.IsGroupMember(ctx, id, uid)
		}
	}
	return genserver.Response(http.StatusOK, toGroupDto(dto, includePrivate)), nil
}

func (s *GroupsServicer) GetGroupProgression(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	progress, err := s.group.Progression(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if progress.Visibility != 0 {
		uid, ok := ctxUserID(ctx)
		if !ok {
			return genserver.Response(http.StatusUnauthorized, nil), nil
		}
		isMember, err := s.guard.IsGroupMember(ctx, id, uid)
		if err != nil {
			return serviceErrResp(ctx, err), nil
		}
		if !isMember {
			return genserver.Response(http.StatusForbidden, nil), nil
		}
	}
	return genserver.Response(http.StatusOK, genserver.GroupProgressionDto{
		GroupId:        progress.GroupID.String(),
		TotalXp:        progress.TotalXP,
		CurrentLevel:   progress.CurrentLevel,
		CurrentLevelXp: progress.CurrentLevelXP,
		NextLevelXp:    progress.NextLevelXP,
	}), nil
}

func (s *GroupsServicer) GetGroupAchievements(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	group, err := s.group.Get(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if group.Visibility != 0 {
		uid, ok := ctxUserID(ctx)
		if !ok {
			return genserver.Response(http.StatusUnauthorized, nil), nil
		}
		isMember, err := s.guard.IsGroupMember(ctx, id, uid)
		if err != nil {
			return serviceErrResp(ctx, err), nil
		}
		if !isMember {
			return genserver.Response(http.StatusForbidden, nil), nil
		}
	}
	items, err := s.group.AchievementProgress(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	dtos := make([]genserver.GroupAchievementsDtoInner, 0, len(items))
	for _, item := range items {
		dtos = append(dtos, genserver.GroupAchievementsDtoInner{
			AchievementId: item.ID,
			Name:          item.Name, Description: item.Description, Track: item.Track,
			Difficulty: item.Difficulty, Claimed: item.Claimed,
			Claimable: item.Claimable, ThresholdValue: item.Threshold,
			CurrentValue: item.CurrentValue, ThresholdUp: true,
			RewardType:     item.RewardType,
			RewardColor:    item.RewardColor,
			RewardXp:       item.RewardXP,
			RewardPinStyle: item.RewardPinStyle,
		})
	}
	return genserver.Response(http.StatusOK, dtos), nil
}

func (s *GroupsServicer) ClaimGroupAchievement(ctx context.Context, groupID string, achievementID int32) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	isMember, err := s.guard.IsGroupMember(ctx, id, uid)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if !isMember {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	if err := s.group.ClaimAchievement(ctx, id, uid, achievementID); err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, nil), nil
}

func (s *GroupsServicer) UpdateGroup(ctx context.Context, groupID string, dto genserver.UpdateGroupDto) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if ok2, _ := s.guard.IsGroupAdmin(ctx, id, uid); !ok2 {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	var adminID *uuid.UUID
	if dto.GroupAdmin != nil {
		a, err := uuid.Parse(*dto.GroupAdmin)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		adminID = &a
	}
	var imgBytes []byte
	if dto.ProfileImage != nil {
		if *dto.ProfileImage == "" {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		b, err := base64.StdEncoding.DecodeString(*dto.ProfileImage)
		if err != nil {
			return genserver.Response(http.StatusBadRequest, nil), nil
		}
		imgBytes = b
	}
	result, err := s.group.Update(ctx, id, service.UpdateGroupInput{
		Name:         dto.Name,
		Description:  dto.Description,
		Link:         dto.Link,
		Visibility:   int32PtrToInt(dto.Visibility),
		GroupAdmin:   adminID,
		ProfileImage: imgBytes,
		PinStyle:     dto.PinStyle,
	})
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, toGroupDto(result, true)), nil
}

func (s *GroupsServicer) DeleteGroup(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	uid, ok := ctxUserID(ctx)
	if !ok {
		return genserver.Response(http.StatusUnauthorized, nil), nil
	}
	if ok2, _ := s.guard.IsGroupAdmin(ctx, id, uid); !ok2 {
		return genserver.Response(http.StatusForbidden, nil), nil
	}
	if err := s.group.Delete(ctx, id); err != nil {
		return serviceErrResp(ctx, err), nil
	}
	return genserver.Response(http.StatusOK, nil), nil
}

func (s *GroupsServicer) GetGroupProfileImage(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	u, err := s.group.ProfileImageURL(ctx, id, false)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if u == nil {
		return genserver.Response(http.StatusOK, nil), nil
	}
	return genserver.Response(http.StatusOK, []byte(*u)), nil
}

func (s *GroupsServicer) GetGroupProfileImageSmall(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	u, err := s.group.ProfileImageURL(ctx, id, true)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if u == nil {
		return genserver.Response(http.StatusOK, nil), nil
	}
	return genserver.Response(http.StatusOK, []byte(*u)), nil
}

func (s *GroupsServicer) GetGroupPinImage(ctx context.Context, groupID string) (genserver.ImplResponse, error) {
	id, err := uuid.Parse(groupID)
	if err != nil {
		return genserver.Response(http.StatusBadRequest, nil), nil
	}
	u, err := s.group.PinImageURL(ctx, id)
	if err != nil {
		return serviceErrResp(ctx, err), nil
	}
	if u == nil {
		return genserver.Response(http.StatusOK, nil), nil
	}
	return genserver.Response(http.StatusOK, []byte(*u)), nil
}

func strNilable(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

func int32PtrToInt(n *int32) *int {
	if n == nil {
		return nil
	}
	v := int(*n)
	return &v
}
