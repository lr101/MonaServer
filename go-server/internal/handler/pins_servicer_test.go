package handler

import (
	"context"
	"fmt"
	"net/http"
	"reflect"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/middleware"
	"github.com/lrprojects/monaserver/internal/service"
)

func TestPinSyncAppliesVisibilityAndFilters(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	pinSvc := service.NewPin(q, nil)
	guardSvc := service.NewGuard(q)
	servicer := NewPinsServicer(pinSvc, groupSvc, guardSvc, q)
	ctx := context.Background()

	owner, err := auth.Signup(ctx, "pin_sync_owner", "password123", nil)
	if err != nil {
		t.Fatalf("signup owner: %v", err)
	}
	outsider, err := auth.Signup(ctx, "pin_sync_outsider", "password123", nil)
	if err != nil {
		t.Fatalf("signup outsider: %v", err)
	}
	privateGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "pin_sync_private", Visibility: 1, GroupAdmin: owner.UserID,
	})
	if err != nil {
		t.Fatalf("create private group: %v", err)
	}
	publicGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "pin_sync_public", Visibility: 0, GroupAdmin: owner.UserID,
	})
	if err != nil {
		t.Fatalf("create public group: %v", err)
	}
	privatePin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 1, Longitude: 1, CreationDate: time.Now().Add(-time.Minute),
		UserID: owner.UserID, GroupID: privateGroup.ID,
	})
	if err != nil {
		t.Fatalf("create private pin: %v", err)
	}
	publicPin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 2, Longitude: 2, CreationDate: time.Now(),
		UserID: owner.UserID, GroupID: publicGroup.ID,
	})
	if err != nil {
		t.Fatalf("create public pin: %v", err)
	}

	outsiderCtx := middleware.WithUser(ctx, outsider.UserID, middleware.RoleUser)
	resp, err := servicer.GetPinImagesByIds(outsiderCtx, nil, privateGroup.ID.String(), "", false, 0, 0, 0, 20, time.Time{}, time.Time{}, "")
	if err != nil {
		t.Fatalf("private group sync: %v", err)
	}
	privateResult, ok := resp.Body.(genserver.PinsSyncDto)
	if !ok {
		t.Fatalf("private response body type = %T", resp.Body)
	}
	if len(privateResult.Items) != 0 {
		t.Fatalf("non-member received %d private pins", len(privateResult.Items))
	}

	resp, err = servicer.GetPinImagesByIds(outsiderCtx, []string{publicPin.ID.String()}, "", "", false, 0, 0, 0, 20, time.Time{}, time.Time{}, "")
	if err != nil {
		t.Fatalf("id-filtered sync: %v", err)
	}
	if resp.Code != 200 {
		t.Fatalf("id-filtered sync status = %d, want 200", resp.Code)
	}
	idResult, ok := resp.Body.(genserver.PinsSyncDto)
	if !ok {
		t.Fatalf("id response body type = %T", resp.Body)
	}
	if len(idResult.Items) != 1 || idResult.Items[0].Id != publicPin.ID.String() {
		t.Fatalf("id filter returned %+v, want only %s", idResult.Items, publicPin.ID)
	}
	for _, item := range idResult.Items {
		if item.Id == privatePin.ID.String() {
			t.Fatal("id filter leaked a private pin")
		}
	}
}

func TestMarkingPinsGoneCreditsTheReporterAndGroupOncePerLocation(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	pinSvc := service.NewPin(q, nil)
	servicer := NewPinsServicer(pinSvc, groupSvc, service.NewGuard(q), q)
	ctx := context.Background()
	owner, err := auth.Signup(ctx, "gone_achievement_owner", "password123", nil)
	if err != nil {
		t.Fatalf("signup owner: %v", err)
	}
	reporter, err := auth.Signup(ctx, "gone_achievement_reporter", "password123", nil)
	if err != nil {
		t.Fatalf("signup reporter: %v", err)
	}
	secondReporter, err := auth.Signup(ctx, "gone_achievement_reporter_2", "password123", nil)
	if err != nil {
		t.Fatalf("signup second reporter: %v", err)
	}
	group, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "gone_achievement_group", Visibility: 0, GroupAdmin: owner.UserID,
	})
	if err != nil {
		t.Fatalf("create group: %v", err)
	}
	pin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 48.1, Longitude: 11.6, CreationDate: time.Now(),
		UserID: owner.UserID, GroupID: group.ID,
	})
	if err != nil {
		t.Fatalf("create pin: %v", err)
	}

	reporterCtx := middleware.WithUser(ctx, reporter.UserID, middleware.RoleUser)
	for _, state := range []string{"gone", "here", "gone", "gone"} {
		response, err := servicer.SetPinPresence(
			reporterCtx, pin.ID.String(), genserver.PinPresenceRequestDto{State: state},
		)
		if err != nil || response.Code != http.StatusOK {
			t.Fatalf("set pin state %q: response=%+v error=%v", state, response, err)
		}
	}

	var reportCount int
	if err := q.Pool().QueryRow(ctx, `
		SELECT COUNT(*) FROM pin_gone_reports WHERE pin_id = $1 AND user_id = $2`,
		pin.ID, reporter.UserID,
	).Scan(&reportCount); err != nil {
		t.Fatalf("count reporter history: %v", err)
	}
	if reportCount != 1 {
		t.Fatalf("report history rows = %d, want one per reporter and location", reportCount)
	}
	secondReporterCtx := middleware.WithUser(ctx, secondReporter.UserID, middleware.RoleUser)
	response, err := servicer.SetPinPresence(
		secondReporterCtx, pin.ID.String(), genserver.PinPresenceRequestDto{State: "gone"},
	)
	if err != nil || response.Code != http.StatusOK {
		t.Fatalf("second reporter marks an already-gone pin: response=%+v error=%v", response, err)
	}
	secondReporterProgress, err := q.GetAchievementProgress(ctx, secondReporter.UserID)
	if err != nil {
		t.Fatalf("get second reporter achievements: %v", err)
	}
	secondReporterClaimable := false
	for _, achievement := range secondReporterProgress {
		if achievement.ID == 27 {
			secondReporterClaimable = achievement.CurrentValue == 1 && achievement.Claimable
			break
		}
	}
	if !secondReporterClaimable {
		t.Fatalf("second reporter achievements = %+v, want one claimable gone-pin report", secondReporterProgress)
	}

	userProgress, err := q.GetAchievementProgress(ctx, reporter.UserID)
	if err != nil {
		t.Fatalf("get reporter achievements: %v", err)
	}
	foundUserAchievement := false
	for _, achievement := range userProgress {
		if achievement.ID == 27 {
			if achievement.CurrentValue != 1 || !achievement.Claimable {
				t.Fatalf("reporter gone-pin achievement = %+v, want one claimable report", achievement)
			}
			foundUserAchievement = true
			break
		}
	}
	if !foundUserAchievement {
		t.Fatal("reporter gone-pin achievement 27 is missing")
	}

	groupAchievements, err := q.GetGroupAchievementProgress(ctx, group.ID)
	if err != nil {
		t.Fatalf("get group achievements: %v", err)
	}
	foundGroupAchievement := false
	for _, achievement := range groupAchievements {
		if achievement.ID == 16 {
			if achievement.CurrentValue != 1 || !achievement.Claimable {
				t.Fatalf("group gone-pin achievement = %+v, want one claimable location", achievement)
			}
			foundGroupAchievement = true
			break
		}
	}
	if !foundGroupAchievement {
		t.Fatal("group gone-pin achievement 16 is missing")
	}
}

func TestPinSyncCursorPaginatesSameCreationDate(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	groupSvc := service.NewGroup(q, nil, service.NewUser(q, nil, nil, auth, nil))
	servicer := NewPinsServicer(
		service.NewPin(q, nil),
		groupSvc,
		service.NewGuard(q),
		q,
	)
	ctx := context.Background()
	owner, err := auth.Signup(ctx, "pin_sync_cursor_owner", "password123", nil)
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	group, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "pin_sync_cursor_group", Visibility: 0, GroupAdmin: owner.UserID,
	})
	if err != nil {
		t.Fatalf("create group: %v", err)
	}
	createdAt := time.Date(2026, time.January, 2, 3, 4, 5, 0, time.UTC)
	wantIDs := []uuid.UUID{
		uuid.MustParse("00000000-0000-0000-0000-000000000013"),
		uuid.MustParse("00000000-0000-0000-0000-000000000012"),
		uuid.MustParse("00000000-0000-0000-0000-000000000011"),
	}
	for i, id := range wantIDs {
		if _, err := q.CreatePin(ctx, db.Pin{
			ID:           id,
			Latitude:     float64(i + 1),
			Longitude:    float64(i + 1),
			CreationDate: &createdAt,
			CreatorID:    owner.UserID,
			GroupID:      group.ID,
		}); err != nil {
			t.Fatalf("create pin %d: %v", i, err)
		}
	}

	caller := middleware.WithUser(ctx, owner.UserID, middleware.RoleUser)
	first, err := servicer.GetPinImagesByIds(
		caller,
		nil,
		group.ID.String(),
		"",
		false,
		0,
		0,
		0,
		1,
		time.Time{},
		time.Time{},
		"",
	)
	if err != nil {
		t.Fatalf("first page: %v", err)
	}
	firstResult, ok := first.Body.(genserver.PinsSyncDto)
	if !ok || len(firstResult.Items) != 1 {
		t.Fatalf("first page response = %#v, want one item", first.Body)
	}
	if firstResult.Items[0].Id != wantIDs[0].String() {
		t.Fatalf("first page id = %s, want %s", firstResult.Items[0].Id, wantIDs[0])
	}
	if err := q.SoftDeletePin(ctx, wantIDs[1]); err != nil {
		t.Fatalf("delete intervening pin: %v", err)
	}
	insertedID := uuid.MustParse("00000000-0000-0000-0000-000000000001")
	if _, err := q.CreatePin(ctx, db.Pin{
		ID:           insertedID,
		Latitude:     9,
		Longitude:    9,
		CreationDate: &createdAt,
		CreatorID:    owner.UserID,
		GroupID:      group.ID,
	}); err != nil {
		t.Fatalf("create inserted pin: %v", err)
	}

	var cursorDate time.Time
	var cursorID string
	seen := map[string]struct{}{firstResult.Items[0].Id: {}}
	cursorDate = firstResult.Items[0].CreationDate
	cursorID = firstResult.Items[0].Id
	for page := 1; page < 3; page++ {
		resp, err := servicer.GetPinImagesByIds(
			caller,
			nil,
			group.ID.String(),
			"",
			false,
			0,
			0,
			int32(page),
			1,
			time.Time{},
			cursorDate,
			cursorID,
		)
		if err != nil {
			t.Fatalf("page %d: %v", page, err)
		}
		result, ok := resp.Body.(genserver.PinsSyncDto)
		if !ok || len(result.Items) != 1 {
			t.Fatalf("page %d response = %#v, want one item", page, resp.Body)
		}
		item := result.Items[0]
		if _, duplicate := seen[item.Id]; duplicate {
			t.Fatalf("page %d repeated pin %s", page, item.Id)
		}
		seen[item.Id] = struct{}{}
		cursorDate = item.CreationDate
		cursorID = item.Id
	}
	wantSeen := map[string]struct{}{
		wantIDs[0].String(): {},
		wantIDs[2].String(): {},
		insertedID.String(): {},
	}
	if !reflect.DeepEqual(seen, wantSeen) {
		t.Fatalf("saw pins %v, want %v", seen, wantSeen)
	}
}

func TestPinSyncIncludesAllUserGroups(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	servicer := NewPinsServicer(service.NewPin(q, nil), groupSvc, service.NewGuard(q), q)
	ctx := context.Background()

	user, err := auth.Signup(ctx, "pin_sync_many_groups", "password123", nil)
	if err != nil {
		t.Fatalf("signup: %v", err)
	}

	const groupCount = 1001
	for i := range groupCount {
		groupID := uuid.New()
		if _, err := q.CreateGroup(ctx, db.Group{
			ID:         groupID,
			Name:       fmt.Sprintf("pin_sync_many_%04d", i),
			Visibility: 0,
			AdminID:    user.UserID,
		}); err != nil {
			t.Fatalf("create group %d: %v", i, err)
		}
		if err := q.AddMember(ctx, groupID, user.UserID); err != nil {
			t.Fatalf("add member %d: %v", i, err)
		}
	}

	resp, err := servicer.Sync(
		middleware.WithUser(ctx, user.UserID, middleware.RoleUser),
		time.Time{},
	)
	if err != nil {
		t.Fatalf("sync: %v", err)
	}
	result, ok := resp.Body.(genserver.SyncDto)
	if !ok {
		t.Fatalf("sync response body type = %T", resp.Body)
	}
	if len(result.GroupUpdates) != groupCount {
		t.Fatalf("sync returned %d groups, want %d", len(result.GroupUpdates), groupCount)
	}
}

func TestGetPinOmitsImageWhenWithImageIsFalse(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	obj, err := service.NewObject("localhost:9999", "localhost:9999", "key", "secret", "bucket", false, false, time.Hour)
	if err != nil {
		t.Fatalf("create object service: %v", err)
	}
	pinSvc := service.NewPin(q, obj)
	servicer := NewPinsServicer(pinSvc, groupSvc, service.NewGuard(q), q)
	ctx := context.Background()
	user, err := auth.Signup(ctx, "pin_without_image", "password123", nil)
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	group, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "pin_without_image_group", Visibility: 0, GroupAdmin: user.UserID,
	})
	if err != nil {
		t.Fatalf("create group: %v", err)
	}
	title := "Pin without a photo"
	pin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 1, Longitude: 1, CreationDate: time.Now(), UserID: user.UserID, GroupID: group.ID,
		Title: &title,
	})
	if err != nil {
		t.Fatalf("create pin: %v", err)
	}

	userCtx := middleware.WithUser(ctx, user.UserID, middleware.RoleUser)
	resp, err := servicer.GetPin(userCtx, pin.ID.String(), false)
	if err != nil {
		t.Fatalf("get pin: %v", err)
	}
	got, ok := resp.Body.(genserver.PinWithOptionalImageDto)
	if !ok {
		t.Fatalf("response body type = %T", resp.Body)
	}
	if got.Image != "" {
		t.Fatalf("withImage=false returned image URL %q", got.Image)
	}
	if got.Title == nil || *got.Title != title {
		t.Fatalf("pin title = %v, want %q", got.Title, title)
	}
}

func TestCreatePinRejectsEmptyImage(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	servicer := NewPinsServicer(service.NewPin(q, nil), groupSvc, service.NewGuard(q), q)
	ctx := context.Background()
	user, err := auth.Signup(ctx, "empty_pin_image_user", "password123", nil)
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	group, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "empty_pin_image_group", Visibility: 0, GroupAdmin: user.UserID,
	})
	if err != nil {
		t.Fatalf("create group: %v", err)
	}
	userCtx := middleware.WithUser(ctx, user.UserID, middleware.RoleUser)
	resp, err := servicer.CreatePin(userCtx, genserver.PinRequestDto{
		Image: "", Latitude: 1, Longitude: 1, UserId: user.UserID.String(), GroupId: group.ID.String(),
	})
	if err != nil {
		t.Fatalf("create pin: %v", err)
	}
	if resp.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", resp.Code)
	}
}
