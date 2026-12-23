package service

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
)

func TestUserGetAndUpdate(t *testing.T) {
	q, auth, user, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "bob")

	t.Run("get existing user", func(t *testing.T) {
		u, err := user.Get(ctx, uid)
		if err != nil {
			t.Fatalf("get: %v", err)
		}
		if u.Username != "bob" {
			t.Fatalf("username: got %q", u.Username)
		}
	})

	t.Run("update description", func(t *testing.T) {
		desc := "hello world"
		res, err := user.Update(ctx, uid, UserUpdateInput{Description: &desc})
		if err != nil {
			t.Fatalf("update: %v", err)
		}
		if res.UserInfoDto.Description == nil || *res.UserInfoDto.Description != desc {
			t.Fatalf("description not persisted")
		}
	})

	t.Run("update username", func(t *testing.T) {
		name := "bob2"
		res, err := user.Update(ctx, uid, UserUpdateInput{Username: &name})
		if err != nil {
			t.Fatalf("update username: %v", err)
		}
		if res.UserInfoDto.Username != name {
			t.Fatalf("username mismatch: got %q", res.UserInfoDto.Username)
		}
	})

	t.Run("duplicate username rejected", func(t *testing.T) {
		createTestUser(t, auth, "carol")
		name := "carol"
		if _, err := user.Update(ctx, uid, UserUpdateInput{Username: &name}); err == nil {
			t.Fatal("expected conflict on duplicate username")
		}
	})

	t.Run("profile image url nil without object store", func(t *testing.T) {
		u, err := user.ProfileImageURL(ctx, uid, false)
		if err != nil {
			t.Fatalf("profile image url: %v", err)
		}
		if u != nil {
			t.Fatal("expected nil with no object store")
		}
	})

	t.Run("add xp", func(t *testing.T) {
		before, _ := user.Get(ctx, uid)
		if err := q.AddUserXp(ctx, uid, 15); err != nil {
			t.Fatalf("add xp: %v", err)
		}
		after, _ := user.Get(ctx, uid)
		if after.XP-before.XP != 15 {
			t.Fatalf("xp not incremented: delta=%d", after.XP-before.XP)
		}
	})

	t.Run("achievements no claimed initially", func(t *testing.T) {
		rows, err := user.Achievements(ctx, uid)
		if err != nil {
			t.Fatalf("achievements: %v", err)
		}
		for _, r := range rows {
			if r.Claimed {
				t.Fatalf("unexpected claimed achievement %d", r.AchievementID)
			}
		}
	})
}

func TestUserUpdateRollsBackEarlierFieldsWhenLaterValidationFails(t *testing.T) {
	_, auth, user, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	userID := createTestUser(t, auth, "atomic_update_user")
	createTestUser(t, auth, "atomic_update_conflict")
	description := "must roll back"
	conflictingUsername := "atomic_update_conflict"
	if _, err := user.Update(ctx, userID, UserUpdateInput{Description: &description, Username: &conflictingUsername}); err == nil {
		t.Fatal("update should fail on duplicate username")
	}
	stored, err := user.Get(ctx, userID)
	if err != nil {
		t.Fatalf("get user: %v", err)
	}
	if stored.Description != nil {
		t.Fatalf("failed update persisted description %q", *stored.Description)
	}
}

func TestUserUpdateRejectsUnknownSelectedAchievement(t *testing.T) {
	_, auth, user, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	userID := createTestUser(t, auth, "unknown_selected_achievement")
	achievementID := int32(999)
	if _, err := user.Update(ctx, userID, UserUpdateInput{SelectedBatch: &achievementID}); err == nil {
		t.Fatal("selecting an unknown achievement should fail")
	}
}

func TestUserDelete(t *testing.T) {
	q, auth, user, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "todelete")

	t.Run("delete with no code fails", func(t *testing.T) {
		if err := user.Delete(ctx, uid, 42); err == nil {
			t.Fatal("expected error without a code set")
		}
	})

	t.Run("delete with correct code succeeds", func(t *testing.T) {
		exp := time.Now().Add(time.Hour)
		if err := q.SetUserRecoveryCode(ctx, uid, "000042", exp); err != nil {
			t.Fatalf("set code: %v", err)
		}
		if err := user.Delete(ctx, uid, 42); err != nil {
			t.Fatalf("delete: %v", err)
		}
		// After deletion, user.Get should return not-found.
		if _, err := user.Get(ctx, uid); err == nil {
			t.Fatal("expected not-found after deletion")
		}
		if _, err := auth.Signup(ctx, "todelete", "password123", nil); err != nil {
			t.Fatalf("reuse deleted username: %v", err)
		}
	})
}

func TestNewUserTreatsTypedNilObjectStoreAsUnavailable(t *testing.T) {
	var object *Object
	user := NewUser(nil, object, nil, nil, nil)
	if user.obj != nil {
		t.Fatal("typed nil object store should be treated as unavailable")
	}
}

func TestClaimAchievementCreatesRowAwardsXpOnceAndRejectsDuplicate(t *testing.T) {
	q, auth, user, _, _, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "achievement_claimant")
	createTestGroup(t, group, uid, "achievement_group")

	before, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user before claim: %v", err)
	}
	if err := user.ClaimAchievement(ctx, uid, 3); err != nil {
		t.Fatalf("first claim: %v", err)
	}

	var claimed bool
	if err := q.Pool().QueryRow(ctx,
		`SELECT claimed FROM user_achievement WHERE user_id = $1 AND achievement_id = 3`, uid,
	).Scan(&claimed); err != nil {
		t.Fatalf("read claimed achievement: %v", err)
	}
	if !claimed {
		t.Fatal("new achievement row was not marked claimed")
	}
	afterFirst, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user after first claim: %v", err)
	}
	if got := afterFirst.XP - before.XP; got != 20 {
		t.Fatalf("first claim XP delta = %d, want 20", got)
	}

	if err := user.ClaimAchievement(ctx, uid, 3); err == nil {
		t.Fatal("duplicate claim should return a conflict")
	}
	afterSecond, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user after duplicate claim: %v", err)
	}
	if afterSecond.XP != afterFirst.XP {
		t.Fatalf("duplicate claim changed XP from %d to %d", afterFirst.XP, afterSecond.XP)
	}
}

func TestAchievementClaimAwardsTieredXPExactlyOnce(t *testing.T) {
	q, auth, user, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	for _, tc := range []struct {
		username string
		id       int32
		wantXP   int64
	}{
		{username: "easy_xp_achievement", id: 3, wantXP: 20},
		{username: "medium_color_achievement", id: 4, wantXP: 0},
		{username: "hard_badge_achievement", id: 12, wantXP: 0},
	} {
		t.Run(tc.username, func(t *testing.T) {
			uid := createTestUser(t, auth, tc.username)
			before, err := user.Get(ctx, uid)
			if err != nil {
				t.Fatalf("get user before claim: %v", err)
			}
			if err := q.ClaimUserAchievement(ctx, uid, tc.id); err != nil {
				t.Fatalf("claim achievement: %v", err)
			}
			after, err := user.Get(ctx, uid)
			if err != nil {
				t.Fatalf("get user after claim: %v", err)
			}
			if got := after.XP - before.XP; got != tc.wantXP {
				t.Fatalf("claim XP delta = %d, want %d", got, tc.wantXP)
			}
			if err := q.ClaimUserAchievement(ctx, uid, tc.id); err == nil {
				t.Fatal("duplicate claim should conflict")
			}
			afterDuplicate, err := user.Get(ctx, uid)
			if err != nil {
				t.Fatalf("get user after duplicate: %v", err)
			}
			if afterDuplicate.XP != after.XP {
				t.Fatalf("duplicate claim changed XP from %d to %d", after.XP, afterDuplicate.XP)
			}
		})
	}
}

func TestAchievementClaimsAreReevaluatedWithoutReversingOrRepayingXP(t *testing.T) {
	q, auth, user, _, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "achievement_recheck")
	groupID := createTestGroup(t, group, uid, "achievement_recheck_group")

	if err := q.ClaimUserAchievement(ctx, uid, 3); err != nil {
		t.Fatalf("seed previously awarded first-stick achievement: %v", err)
	}
	before, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user before reevaluation: %v", err)
	}
	progress, err := q.GetAchievementProgress(ctx, uid)
	if err != nil {
		t.Fatalf("get achievement progress: %v", err)
	}
	twoSticks := achievementByID(t, progress, 3)
	if twoSticks.Claimed || twoSticks.Claimable || twoSticks.RewardAvailable {
		t.Fatalf("two-stick progress without a pin = %+v, want revoked and not claimable", twoSticks)
	}
	progressAfterRevoke, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user after revocation: %v", err)
	}
	if progressAfterRevoke.XP != before.XP {
		t.Fatalf("revoking achievement changed XP from %d to %d", before.XP, progressAfterRevoke.XP)
	}

	for i := 0; i < 2; i++ {
		if _, err := pin.Create(ctx, CreatePinInput{
			Latitude: 48.1 + float64(i)/1000, Longitude: 11.6,
			CreationDate: time.Now(), UserID: uid, GroupID: groupID,
		}); err != nil {
			t.Fatalf("create qualifying pin %d: %v", i+1, err)
		}
	}
	progress, err = q.GetAchievementProgress(ctx, uid)
	if err != nil {
		t.Fatalf("get progress after qualifying action: %v", err)
	}
	twoSticks = achievementByID(t, progress, 3)
	if !twoSticks.Claimable || twoSticks.Claimed || twoSticks.RewardAvailable {
		t.Fatalf("two-stick progress after qualifying pins = %+v, want claimable", twoSticks)
	}
	beforeReclaim, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user before reclaim: %v", err)
	}
	if err := user.ClaimAchievement(ctx, uid, 3); err != nil {
		t.Fatalf("reclaim qualifying achievement: %v", err)
	}
	afterReclaim, err := user.Get(ctx, uid)
	if err != nil {
		t.Fatalf("get user after reclaim: %v", err)
	}
	if afterReclaim.XP != beforeReclaim.XP {
		t.Fatalf("reclaim repaid historical reward: XP changed from %d to %d", beforeReclaim.XP, afterReclaim.XP)
	}
	progress, err = q.GetAchievementProgress(ctx, uid)
	if err != nil {
		t.Fatalf("get claimed achievement progress: %v", err)
	}
	if got := achievementByID(t, progress, 3); !got.Claimed || got.Claimable || got.RewardAvailable {
		t.Fatalf("reclaimed achievement = %+v, want earned", got)
	}
}

func TestAchievementProgressReportsOneTimeRewardAvailability(t *testing.T) {
	q, auth, user, _, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "achievement_reward_state")
	groupID := createTestGroup(t, group, uid, "achievement_reward_state_group")
	for i := 0; i < 2; i++ {
		if _, err := pin.Create(ctx, CreatePinInput{
			Latitude: 48.1 + float64(i)/1000, Longitude: 11.6,
			CreationDate: time.Now(), UserID: uid, GroupID: groupID,
		}); err != nil {
			t.Fatalf("create qualifying pin %d: %v", i+1, err)
		}
	}

	progress, err := q.GetAchievementProgress(ctx, uid)
	if err != nil {
		t.Fatalf("get available achievement progress: %v", err)
	}
	if got := achievementByID(t, progress, 3); !got.Claimable || !got.RewardAvailable {
		t.Fatalf("unclaimed achievement = %+v, want available reward", got)
	}
	if err := user.ClaimAchievement(ctx, uid, 3); err != nil {
		t.Fatalf("claim achievement: %v", err)
	}
	progress, err = q.GetAchievementProgress(ctx, uid)
	if err != nil {
		t.Fatalf("get claimed achievement progress: %v", err)
	}
	if got := achievementByID(t, progress, 3); !got.Claimed || got.RewardAvailable {
		t.Fatalf("claimed achievement = %+v, want reward no longer available", got)
	}
}

func TestPhotoUpdatesCountOnceAsSticksAndUnlockUserAndGroupMilestones(t *testing.T) {
	q, auth, _, _, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	creator := createTestUser(t, auth, "photo_update_count_owner")
	contributor := createTestUser(t, auth, "photo_update_count_contributor")
	groupID := createTestGroup(t, group, creator, "photo_update_count_group")
	pinID := createTestPin(t, pin, creator, groupID)
	for i := 0; i < 2; i++ {
		photoID := uuid.New()
		if err := q.CreatePinPhoto(ctx, db.PinPhoto{
			ID: photoID, PinID: pinID, ContributorID: &contributor,
			ContributorUsername: "photo_update_count_contributor",
			ImageKey:            "test/" + photoID.String(), ObservedAt: time.Now(),
		}); err != nil {
			t.Fatalf("create photo update %d: %v", i+1, err)
		}
	}

	userProgress, err := q.GetAchievementProgress(ctx, contributor)
	if err != nil {
		t.Fatalf("get user achievement progress: %v", err)
	}
	if got := achievementByID(t, userProgress, 3); got.CurrentValue != 1 {
		t.Fatalf("unique contributed sticks = %d, want one location", got.CurrentValue)
	}
	if got := achievementByID(t, userProgress, 24); got.CurrentValue != 2 || !got.Claimable {
		t.Fatalf("photo update milestone = %+v, want two updates and claimable", got)
	}

	groupProgress, err := group.AchievementProgress(ctx, groupID)
	if err != nil {
		t.Fatalf("get group achievement progress: %v", err)
	}
	var updates GroupAchievementProgress
	for _, item := range groupProgress {
		if item.ID == 13 {
			updates = item
			break
		}
	}
	if updates.CurrentValue != 2 || !updates.Claimable {
		t.Fatalf("group photo update milestone = %+v, want two updates and claimable", updates)
	}
	if err := group.ClaimAchievement(ctx, groupID, creator, 13); err != nil {
		t.Fatalf("claim group photo update achievement: %v", err)
	}
}

func TestLikeMilestonesCountLikesGivenAndReceivedSeparately(t *testing.T) {
	q, auth, _, like, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	ownerID := createTestUser(t, auth, "milestone_pin_owner")
	likerID := createTestUser(t, auth, "milestone_pin_liker")
	groupID := createTestGroup(t, group, ownerID, "milestone_likes_group")
	for i := 0; i < 20; i++ {
		created, err := pin.Create(ctx, CreatePinInput{
			Latitude: 48.1 + float64(i)/1000, Longitude: 11.6, CreationDate: time.Now(), UserID: ownerID, GroupID: groupID,
		})
		if err != nil {
			t.Fatalf("create pin %d: %v", i, err)
		}
		likeInput := CreateLikeInput{UserID: likerID}
		liked := true
		likeInput.Like = &liked
		if _, err := like.CreateOrUpdate(ctx, created.ID, likeInput); err != nil {
			t.Fatalf("like pin %d: %v", i, err)
		}
	}

	likerProgress, err := q.GetAchievementProgress(ctx, likerID)
	if err != nil {
		t.Fatalf("get liker progress: %v", err)
	}
	if got := achievementByID(t, likerProgress, 5); !got.Claimable || got.CurrentValue != 20 {
		t.Fatalf("likes-given milestone = %+v, want twenty likes given", got)
	}
	if got := achievementByID(t, likerProgress, 6); got.CurrentValue != 0 || got.Claimable {
		t.Fatalf("likes-received milestone for liker = %+v, want zero", got)
	}

	ownerProgress, err := q.GetAchievementProgress(ctx, ownerID)
	if err != nil {
		t.Fatalf("get owner progress: %v", err)
	}
	if got := achievementByID(t, ownerProgress, 6); !got.Claimable || got.CurrentValue != 20 {
		t.Fatalf("likes-received milestone = %+v, want twenty likes received", got)
	}
	if got := achievementByID(t, ownerProgress, 5); got.CurrentValue != 0 || got.Claimable {
		t.Fatalf("likes-given milestone for pin owner = %+v, want zero", got)
	}
}

func TestLikesOnDeletedUpdateContributorAreNotCreditedToPinOwner(t *testing.T) {
	q, auth, _, like, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	ownerID := createTestUser(t, auth, "deleted_update_pin_owner")
	contributorID := createTestUser(t, auth, "deleted_update_contributor")
	likerID := createTestUser(t, auth, "deleted_update_liker")
	groupID := createTestGroup(t, group, ownerID, "deleted_update_likes_group")
	created, err := pin.Create(ctx, CreatePinInput{
		Latitude: 48.1, Longitude: 11.6, CreationDate: time.Now(), UserID: ownerID, GroupID: groupID,
	})
	if err != nil {
		t.Fatalf("create pin: %v", err)
	}

	updatePhotoID := uuid.New()
	if _, err := q.Pool().Exec(ctx, `
		INSERT INTO pin_photos (
			id, pin_id, contributor_id, contributor_username, image_key,
			observed_at, is_original
		) VALUES ($1, $2, $3, 'former contributor', $4, NOW(), FALSE)`,
		updatePhotoID, created.ID, contributorID, "pins/"+updatePhotoID.String()+".png",
	); err != nil {
		t.Fatalf("insert update photo: %v", err)
	}
	liked := true
	if _, err := like.CreateOrUpdate(ctx, created.ID, CreateLikeInput{UserID: likerID, Like: &liked}); err != nil {
		t.Fatalf("like original photo: %v", err)
	}
	if _, err := like.CreateOrUpdate(ctx, updatePhotoID, CreateLikeInput{UserID: likerID, Like: &liked}); err != nil {
		t.Fatalf("like update photo: %v", err)
	}
	for i := 1; i < 20; i++ {
		photoID := uuid.New()
		if _, err := q.Pool().Exec(ctx, `
			INSERT INTO pin_photos (
				id, pin_id, contributor_id, contributor_username, image_key,
				observed_at, is_original
			) VALUES ($1, $2, $3, 'former contributor', $4, NOW(), FALSE)`,
			photoID, created.ID, contributorID, "pins/"+photoID.String()+".png",
		); err != nil {
			t.Fatalf("insert update photo %d: %v", i+1, err)
		}
		if _, err := like.CreateOrUpdate(ctx, photoID, CreateLikeInput{UserID: likerID, Like: &liked}); err != nil {
			t.Fatalf("like update photo %d: %v", i+1, err)
		}
	}

	if _, err := q.Pool().Exec(ctx, `DELETE FROM users WHERE id = $1`, contributorID); err != nil {
		t.Fatalf("delete update contributor: %v", err)
	}
	var contributorWasCleared bool
	if err := q.Pool().QueryRow(ctx, `SELECT contributor_id IS NULL FROM pin_photos WHERE id = $1`, updatePhotoID).Scan(&contributorWasCleared); err != nil {
		t.Fatalf("read deleted contributor: %v", err)
	}
	if !contributorWasCleared {
		t.Fatal("deleted contributor_id was not cleared")
	}

	ownerLikes, err := like.UserLikes(ctx, ownerID)
	if err != nil {
		t.Fatalf("count owner likes: %v", err)
	}
	if ownerLikes.LikeCount != 1 {
		t.Fatalf("owner like count = %d, want only the original photo's like", ownerLikes.LikeCount)
	}
	ownerProgress, err := q.GetAchievementProgress(ctx, ownerID)
	if err != nil {
		t.Fatalf("get owner achievement progress: %v", err)
	}
	if got := achievementByID(t, ownerProgress, 6); got.CurrentValue != 1 {
		t.Fatalf("owner likes-received progress = %+v, want one like on the original photo", got)
	}
	likerProgress, err := q.GetAchievementProgress(ctx, likerID)
	if err != nil {
		t.Fatalf("get liker achievement progress: %v", err)
	}
	if got := achievementByID(t, likerProgress, 5); got.CurrentValue != 21 || !got.Claimable {
		t.Fatalf("liker likes-given progress = %+v, want all 21 likes to count", got)
	}
	var achievementIsCurrent bool
	if err := q.Pool().QueryRow(ctx, `SELECT user_achievement_is_current($1, 5)`, likerID).Scan(&achievementIsCurrent); err != nil {
		t.Fatalf("check persisted achievement eligibility: %v", err)
	}
	if !achievementIsCurrent {
		t.Fatal("persisted likes-given achievement eligibility should include deleted contributors' photos")
	}
}

func TestPublicRankingsHideSelectedBadgesWhenRequirementsNoLongerHold(t *testing.T) {
	q, auth, user, _, pin, group, member, ranking, _ := setupServices(t)
	ctx := context.Background()
	boundaryID := uuid.New()
	if _, err := q.Pool().Exec(ctx, `
		INSERT INTO admin2_boundaries (id, gid_0, name_0, gid_1, name_1, gid_2, name_2, geom)
		VALUES ($1, 'ACHBADGE', 'Test', 'ACHBADGE.1', 'Test One', 'ACHBADGE.1.1', 'Test Two',
		        ST_GeomFromText('MULTIPOLYGON(((10 40, 10 50, 15 50, 15 40, 10 40)))', 4326))`, boundaryID,
	); err != nil {
		t.Fatalf("insert boundary: %v", err)
	}
	t.Cleanup(func() {
		_, _ = q.Pool().Exec(context.Background(), `DELETE FROM admin2_boundaries WHERE id = $1`, boundaryID)
	})

	likerID := createTestUser(t, auth, "selected_badge_liker")
	groupID := createTestGroup(t, group, likerID, "selected_badge_group")
	for i := 2; i <= 10; i++ {
		created, err := group.Create(ctx, CreateGroupInput{
			Name:       fmt.Sprintf("selected_badge_group_%d", i),
			Visibility: 0, GroupAdmin: likerID,
		})
		if err != nil {
			t.Fatalf("create group %d for badge eligibility: %v", i, err)
		}
		if _, err := pin.Create(ctx, CreatePinInput{
			Latitude: 48.1, Longitude: 11.6, CreationDate: time.Now(), UserID: likerID, GroupID: created.ID,
		}); err != nil {
			t.Fatalf("create contribution in group %d: %v", i, err)
		}
	}
	if _, err := pin.Create(ctx, CreatePinInput{
		Latitude: 48.1, Longitude: 11.6, CreationDate: time.Now(), UserID: likerID, GroupID: groupID,
	}); err != nil {
		t.Fatalf("create ranking pin: %v", err)
	}
	if err := user.ClaimAchievement(ctx, likerID, 21); err != nil {
		t.Fatalf("claim cross-group contribution achievement: %v", err)
	}
	rowID, err := q.GetUserAchievementRow(ctx, likerID, 21)
	if err != nil || rowID == nil {
		t.Fatalf("get claimed achievement row: id=%v err=%v", rowID, err)
	}
	if err := q.SetUserSelectedBatch(ctx, likerID, *rowID); err != nil {
		t.Fatalf("select cross-group contribution achievement: %v", err)
	}

	assertSelected := func(want bool) {
		t.Helper()
		userRows, err := ranking.UserRanking(ctx, nil, nil, nil, nil, false, 0, 20)
		if err != nil {
			t.Fatalf("get user ranking: %v", err)
		}
		foundUser := false
		for _, row := range userRows {
			if row.UserID != likerID {
				continue
			}
			foundUser = true
			if hasSelected := row.SelectedBatch != nil && *row.SelectedBatch == 21; hasSelected != want {
				t.Errorf("user ranking selected badge present = %t, want %t", hasSelected, want)
			}
		}
		if !foundUser {
			t.Fatal("liker is absent from the user ranking")
		}

		groupRows, err := member.Ranking(ctx, groupID)
		if err != nil {
			t.Fatalf("get group ranking: %v", err)
		}
		foundMember := false
		for _, row := range groupRows {
			if row.UserID != likerID {
				continue
			}
			foundMember = true
			if hasSelected := row.SelectedBatch != nil && *row.SelectedBatch == 21; hasSelected != want {
				t.Errorf("group ranking selected badge present = %t, want %t", hasSelected, want)
			}
		}
		if !foundMember {
			t.Fatal("liker is absent from the group ranking")
		}
	}
	assertSelected(true)

	if _, err := q.Pool().Exec(ctx, `
		UPDATE pins SET is_deleted = TRUE
		WHERE creator_id = $1 AND group_id <> $2`, likerID, groupID); err != nil {
		t.Fatalf("remove group contributions: %v", err)
	}
	// Keep membership while revoking the selected badge's contribution requirement.
	assertSelected(false)
}

func achievementByID(t *testing.T, progress []db.AchievementProgress, id int32) db.AchievementProgress {
	t.Helper()
	for _, item := range progress {
		if item.ID == id {
			return item
		}
	}
	t.Fatalf("achievement %d not found", id)
	return db.AchievementProgress{}
}

func TestDeletionLogUsesCompatibleEntityOrdinals(t *testing.T) {
	q, auth, user, _, pin, group, _, _, _ := setupServices(t)
	ctx := context.Background()
	uid := createTestUser(t, auth, "delete_log_user")
	gid := createTestGroup(t, group, uid, "delete_log_group")
	pid := createTestPin(t, pin, uid, gid)

	if err := pin.Delete(ctx, pid); err != nil {
		t.Fatalf("delete pin: %v", err)
	}
	if err := group.Delete(ctx, gid); err != nil {
		t.Fatalf("delete group: %v", err)
	}
	exp := time.Now().Add(time.Hour)
	if err := q.SetUserRecoveryCode(ctx, uid, "000042", exp); err != nil {
		t.Fatalf("set deletion code: %v", err)
	}
	if err := user.Delete(ctx, uid, 42); err != nil {
		t.Fatalf("delete user: %v", err)
	}

	wants := map[uuid.UUID]int16{gid: 0, pid: 1, uid: 2}
	for id, want := range wants {
		var got int16
		if err := q.Pool().QueryRow(ctx,
			`SELECT deleted_entity_type FROM delete_log WHERE deleted_entity_id = $1`, id,
		).Scan(&got); err != nil {
			t.Fatalf("read deletion log for %s: %v", id, err)
		}
		if got != want {
			t.Fatalf("deletion log type for %s = %d, want %d", id, got, want)
		}
	}
}

func TestEmailUpdateRollsBackWhenConfirmationMailFails(t *testing.T) {
	q, auth, _, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	oldEmail := "old-email@example.com"
	pair, err := auth.Signup(ctx, "email_rollback_user", "password123", &oldEmail)
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	if err := q.ConfirmUserEmail(ctx, pair.UserID); err != nil {
		t.Fatalf("confirm initial email: %v", err)
	}
	failingMail := NewEmail(&config.Config{
		MailHost: "127.0.0.1", MailPort: 1, MailUsername: "sender@example.com",
		MailPassword: "password", MailFrom: "sender@example.com", WebHost: "app.example.com",
	}, nil)
	userSvc := NewUser(q, nil, nil, auth, failingMail)
	newEmail := "new-email@example.com"
	if _, err := userSvc.Update(ctx, pair.UserID, UserUpdateInput{Email: &newEmail}); err == nil {
		t.Fatal("email update should fail when the confirmation email cannot be sent")
	}
	stored, err := q.GetUserByID(ctx, pair.UserID)
	if err != nil {
		t.Fatalf("get user after failed update: %v", err)
	}
	if stored.Email == nil || *stored.Email != oldEmail || !stored.EmailConfirmed {
		t.Fatalf("failed email update was not rolled back: email=%v confirmed=%v", stored.Email, stored.EmailConfirmed)
	}
}
