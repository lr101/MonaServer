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

func TestBatchReadConcurrentOrderDeduplicationAndCancellation(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	userSvc := service.NewUser(q, nil, nil, auth, nil)
	groupSvc := service.NewGroup(q, nil, userSvc)
	pinSvc := service.NewPin(q, nil)
	likeSvc := service.NewLike(q)
	guardSvc := service.NewGuard(q)

	usersServicer := NewUsersServicer(userSvc, nil, q)
	groupsServicer := NewGroupsServicer(groupSvc, guardSvc)
	pinsServicer := NewPinsServicer(pinSvc, groupSvc, guardSvc, q)
	likesServicer := NewLikesServicer(likeSvc, guardSvc)
	batch := NewBatchServicer(pinsServicer, usersServicer, groupsServicer, likesServicer)

	ctx := context.Background()
	viewer, err := auth.Signup(ctx, "batch_viewer", "password123", nil)
	if err != nil {
		t.Fatalf("signup viewer: %v", err)
	}
	other, err := auth.Signup(ctx, "batch_other", "password123", nil)
	if err != nil {
		t.Fatalf("signup other: %v", err)
	}
	missingUserID := uuid.New()

	viewerCtx := middleware.WithUser(ctx, viewer.UserID, middleware.RoleUser)
	requests := []genserver.BatchReadItem{
		{Kind: "user", Id: viewer.UserID.String()},
		{Kind: "user", Id: other.UserID.String()},
		{Kind: "user", Id: missingUserID.String()},
		{Kind: "user", Id: viewer.UserID.String()},
		{Kind: "userProgression", Id: viewer.UserID.String()},
	}

	resp, err := batch.BatchRead(viewerCtx, genserver.BatchReadRequest{Requests: requests})
	if err != nil {
		t.Fatalf("BatchRead: %v", err)
	}
	if resp.Code != http.StatusOK {
		t.Fatalf("BatchRead status = %d, want 200", resp.Code)
	}
	body, ok := resp.Body.(genserver.BatchReadResponse)
	if !ok {
		t.Fatalf("BatchRead body type = %T", resp.Body)
	}
	if len(body.Results) != len(requests) {
		t.Fatalf("BatchRead returned %d results, want %d", len(body.Results), len(requests))
	}

	if body.Results[0].Status != http.StatusOK || body.Results[0].User == nil || body.Results[0].User.Username != "batch_viewer" {
		t.Fatalf("result[0] = %+v, want batch_viewer", body.Results[0])
	}
	if body.Results[1].Status != http.StatusOK || body.Results[1].User == nil || body.Results[1].User.Username != "batch_other" {
		t.Fatalf("result[1] = %+v, want batch_other", body.Results[1])
	}
	if body.Results[2].Status != http.StatusNotFound {
		t.Fatalf("result[2].Status = %d, want 404", body.Results[2].Status)
	}
	if body.Results[3].Status != http.StatusOK || body.Results[3].User == nil || body.Results[3].User.Username != "batch_viewer" {
		t.Fatalf("result[3] (deduplicated) = %+v, want batch_viewer", body.Results[3])
	}
	if body.Results[4].Status != http.StatusOK || body.Results[4].Progression == nil {
		t.Fatalf("result[4] = %+v, want progression", body.Results[4])
	}

	canceledCtx, cancel := context.WithCancel(viewerCtx)
	cancel()
	canceledResp, err := batch.BatchRead(canceledCtx, genserver.BatchReadRequest{
		Requests: []genserver.BatchReadItem{
			{Kind: "user", Id: viewer.UserID.String()},
			{Kind: "user", Id: other.UserID.String()},
		},
	})
	if err != nil {
		t.Fatalf("canceled BatchRead returned unexpected error: %v", err)
	}
	if canceledResp.Code == http.StatusOK {
		t.Fatalf("canceled BatchRead status = %d, want non-200 error status", canceledResp.Code)
	}
}

func TestBatchReadImageURLsRespectVisibilityAndFastPathThumbnails(t *testing.T) {
	authHandler, auth := setupAuthServicer(t)
	q := authHandler.q
	obj, err := service.NewObject("127.0.0.1:9100", "storage.example.test", "key", "secret", "monaserver", false, true, time.Hour)
	if err != nil {
		t.Fatalf("NewObject: %v", err)
	}
	userSvc := service.NewUser(q, obj, nil, auth, nil)
	groupSvc := service.NewGroup(q, obj, userSvc)
	pinSvc := service.NewPin(q, obj)
	likeSvc := service.NewLike(q)
	guardSvc := service.NewGuard(q)

	usersServicer := NewUsersServicer(userSvc, nil, q)
	groupsServicer := NewGroupsServicer(groupSvc, guardSvc)
	pinsServicer := NewPinsServicer(pinSvc, groupSvc, guardSvc, q)
	likesServicer := NewLikesServicer(likeSvc, guardSvc)
	batch := NewBatchServicer(pinsServicer, usersServicer, groupsServicer, likesServicer)

	ctx := context.Background()
	viewer, err := auth.Signup(ctx, "batch_img_viewer", "password123", nil)
	if err != nil {
		t.Fatalf("signup viewer: %v", err)
	}
	other, err := auth.Signup(ctx, "batch_img_other", "password123", nil)
	if err != nil {
		t.Fatalf("signup other: %v", err)
	}
	if err := q.SetUserProfilePictureExists(ctx, viewer.UserID, true); err != nil {
		t.Fatalf("set viewer profile picture: %v", err)
	}
	publicGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "batch_img_public", Visibility: 0, GroupAdmin: other.UserID,
	})
	if err != nil {
		t.Fatalf("create public group: %v", err)
	}
	privateGroup, err := groupSvc.Create(ctx, service.CreateGroupInput{
		Name: "batch_img_private", Visibility: 1, GroupAdmin: other.UserID,
	})
	if err != nil {
		t.Fatalf("create private group: %v", err)
	}
	publicPinID := uuid.New()
	blur := "LEHV6nWB2yk8pyo0"
	now := time.Now().UTC()
	if _, err := q.CreatePin(ctx, db.Pin{
		ID: publicPinID, Latitude: 1, Longitude: 1, CreationDate: &now,
		CreatorID: other.UserID, GroupID: publicGroup.ID, ImageBlurhash: &blur,
	}); err != nil {
		t.Fatalf("create public pin: %v", err)
	}
	privatePinID := uuid.New()
	if _, err := q.CreatePin(ctx, db.Pin{
		ID: privatePinID, Latitude: 2, Longitude: 2, CreationDate: &now,
		CreatorID: other.UserID, GroupID: privateGroup.ID, ImageBlurhash: &blur,
	}); err != nil {
		t.Fatalf("create private pin: %v", err)
	}

	viewerCtx := middleware.WithUser(ctx, viewer.UserID, middleware.RoleUser)
	missingID := uuid.New().String()
	resp, err := batch.BatchRead(viewerCtx, genserver.BatchReadRequest{
		Requests: []genserver.BatchReadItem{
			{Kind: "pinImage", Id: publicPinID.String()},
			{Kind: "pinImageThumbnail", Id: publicPinID.String()},
			{Kind: "pinImageThumbnail", Id: privatePinID.String()},
			{Kind: "userImageSmall", Id: viewer.UserID.String()},
			{Kind: "userImageSmall", Id: other.UserID.String()},
			{Kind: "userImageSmall", Id: missingID},
			{Kind: "groupImageSmall", Id: publicGroup.ID.String()},
			{Kind: "groupImageSmall", Id: privateGroup.ID.String()},
			{Kind: "groupPinImage", Id: publicGroup.ID.String()},
		},
	})
	if err != nil {
		t.Fatalf("BatchRead: %v", err)
	}
	if resp.Code != http.StatusOK {
		t.Fatalf("BatchRead status = %d, want 200", resp.Code)
	}
	results := resp.Body.(genserver.BatchReadResponse).Results
	if results[0].Status != 200 || results[0].ImageUrl == "" {
		t.Fatalf("public pinImage = %+v", results[0])
	}
	if results[1].Status != 200 || results[1].ImageUrl == "" {
		t.Fatalf("public pinImageThumbnail = %+v", results[1])
	}
	if results[2].Status != http.StatusForbidden {
		t.Fatalf("private pinImageThumbnail status = %d, want 403", results[2].Status)
	}
	if results[3].Status != 200 || results[3].ImageUrl == "" {
		t.Fatalf("viewer userImageSmall = %+v", results[3])
	}
	if results[4].Status != 200 || results[4].ImageUrl != "" {
		t.Fatalf("other userImageSmall (no picture) = %+v", results[4])
	}
	if results[5].Status != http.StatusNotFound {
		t.Fatalf("missing userImageSmall status = %d, want 404", results[5].Status)
	}
	if results[6].Status != 200 || results[6].ImageUrl == "" {
		t.Fatalf("public groupImageSmall = %+v", results[6])
	}
	if results[7].Status != http.StatusForbidden {
		t.Fatalf("private groupImageSmall status = %d, want 403", results[7].Status)
	}
	if results[8].Status != 200 || results[8].ImageUrl == "" {
		t.Fatalf("public groupPinImage = %+v", results[8])
	}
}
