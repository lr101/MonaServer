package handler

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/middleware"
	"github.com/lrprojects/monaserver/internal/service"
)

func TestBootstrapSyncFullAndIncrementalDelta(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	likeSvc := service.NewLike(q)
	pinSvc := service.NewPin(q, nil)
	pinDesignsSvc := service.NewGroupPinDesignCatalogService(q)
	servicer := NewBootstrapServicer(userSvc, groupSvc, likeSvc, pinDesignsSvc, q)

	ctx := context.Background()

	// Unauthenticated must be 401.
	resp, err := servicer.SyncBootstrap(ctx, time.Time{})
	if err != nil {
		t.Fatalf("unauth bootstrap: %v", err)
	}
	if resp.Code != http.StatusUnauthorized {
		t.Fatalf("unauth status = %d, want 401", resp.Code)
	}

	alice, err := auth.Signup(ctx, "bootstrap_alice", "password123", nil)
	if err != nil {
		t.Fatalf("signup alice: %v", err)
	}
	bob, err := auth.Signup(ctx, "bootstrap_bob", "password123", nil)
	if err != nil {
		t.Fatalf("signup bob: %v", err)
	}

	// Joined group for Alice.
	joinedGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "Bootstrap Joined", Visibility: 1, GroupAdmin: alice.UserID,
	})
	if err != nil {
		t.Fatalf("create joined group: %v", err)
	}
	// Private group Alice is NOT in (must never leak).
	privateOtherGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "Bootstrap Private Other", Visibility: 1, GroupAdmin: bob.UserID,
	})
	if err != nil {
		t.Fatalf("create private other group: %v", err)
	}
	// Public group Alice is NOT in, where Alice previously created a pin (must appear in profilePinIds & pins).
	publicOtherGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "Bootstrap Public Other", Visibility: 0, GroupAdmin: bob.UserID,
	})
	if err != nil {
		t.Fatalf("create public other group: %v", err)
	}

	joinedPin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 49.0, Longitude: 8.2, CreationDate: time.Now().UTC().Add(-2 * time.Minute),
		UserID: alice.UserID, GroupID: joinedGroup.ID,
	})
	if err != nil {
		t.Fatalf("create joined pin: %v", err)
	}
	if _, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 48.0, Longitude: 9.0, CreationDate: time.Now().UTC().Add(-2 * time.Minute),
		UserID: bob.UserID, GroupID: privateOtherGroup.ID,
	}); err != nil {
		t.Fatalf("create private pin: %v", err)
	}
	publicAuthoredPin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 47.0, Longitude: 10.0, CreationDate: time.Now().UTC().Add(-2 * time.Minute),
		UserID: alice.UserID, GroupID: publicOtherGroup.ID,
	})
	if err != nil {
		t.Fatalf("create public authored pin: %v", err)
	}

	// Historical deletion before first sync should NOT be dumped on fullSync.
	if err := q.LogDeletion(ctx, db.DeletedEntityPin, uuid.New()); err != nil {
		t.Fatalf("log historical deletion: %v", err)
	}

	aliceCtx := middleware.WithUser(ctx, alice.UserID, middleware.RoleUser)
	fullResp, err := servicer.SyncBootstrap(aliceCtx, time.Time{})
	if err != nil {
		t.Fatalf("full bootstrap: %v", err)
	}
	if fullResp.Code != http.StatusOK {
		t.Fatalf("full status = %d, want 200", fullResp.Code)
	}
	full, ok := fullResp.Body.(genserver.BootstrapSyncDto)
	if !ok {
		t.Fatalf("body type = %T", fullResp.Body)
	}
	if !full.FullSync {
		t.Fatalf("fullSync = false, want true")
	}
	if full.User.UserId != alice.UserID.String() {
		t.Fatalf("user.userId = %q, want %q", full.User.UserId, alice.UserID)
	}
	if len(full.Groups) != 1 || full.Groups[0].Id != joinedGroup.ID.String() {
		t.Fatalf("groups = %+v, want only joined group", full.Groups)
	}
	if len(full.Pins) != 2 {
		t.Fatalf("pins = %d, want 2 (joined + public authored)", len(full.Pins))
	}
	if len(full.ProfilePinIds) != 2 {
		t.Fatalf("profilePinIds = %d, want 2", len(full.ProfilePinIds))
	}
	if len(full.DeletedPins) != 0 {
		t.Fatalf("deletedPins on fullSync = %d, want 0", len(full.DeletedPins))
	}
	if len(full.GroupPinDesigns) != 0 {
		t.Fatalf("classic-only group should omit groupPinDesigns, got %+v", full.GroupPinDesigns)
	}

	// Now create one new pin and delete an existing pin AFTER full.SyncCursor.
	time.Sleep(10 * time.Millisecond)
	newPin, err := pinSvc.Create(ctx, service.CreatePinInput{
		Latitude: 49.1, Longitude: 8.3, CreationDate: time.Now().UTC(),
		UserID: alice.UserID, GroupID: joinedGroup.ID,
	})
	if err != nil {
		t.Fatalf("create new pin: %v", err)
	}
	if err := pinSvc.Delete(ctx, joinedPin.ID); err != nil {
		t.Fatalf("delete joined pin: %v", err)
	}

	deltaResp, err := servicer.SyncBootstrap(aliceCtx, full.SyncCursor)
	if err != nil {
		t.Fatalf("delta bootstrap: %v", err)
	}
	delta := deltaResp.Body.(genserver.BootstrapSyncDto)
	if delta.FullSync {
		t.Fatalf("delta.FullSync = true, want false")
	}
	if len(delta.Pins) != 1 || delta.Pins[0].Id != newPin.ID.String() {
		t.Fatalf("delta.Pins = %+v, want only newPin %s", delta.Pins, newPin.ID)
	}
	if len(delta.DeletedPins) != 1 || delta.DeletedPins[0] != joinedPin.ID.String() {
		t.Fatalf("delta.DeletedPins = %v, want [%s]", delta.DeletedPins, joinedPin.ID)
	}
	// Active profile pins should now be publicAuthoredPin + newPin.
	if len(delta.ProfilePinIds) != 2 {
		t.Fatalf("delta.ProfilePinIds = %v, want 2 active pins (%s, %s)", delta.ProfilePinIds, publicAuthoredPin.ID, newPin.ID)
	}

	// Second incremental sync with no new activity skips achievement recomputation.
	time.Sleep(10 * time.Millisecond)
	quietResp, err := servicer.SyncBootstrap(aliceCtx, delta.SyncCursor)
	if err != nil {
		t.Fatalf("quiet delta bootstrap: %v", err)
	}
	quiet := quietResp.Body.(genserver.BootstrapSyncDto)
	if !quiet.AchievementsUnchanged {
		t.Fatalf("quiet.AchievementsUnchanged = false, want true")
	}
	if len(quiet.Achievements) != 0 {
		t.Fatalf("quiet.Achievements = %d, want 0 when unchanged", len(quiet.Achievements))
	}
}
