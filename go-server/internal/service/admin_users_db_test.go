package service

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
)

func TestAdminUserUpdateChangesEmailAndSecurityState(t *testing.T) {
	q, auth, _, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	pair, err := auth.Signup(ctx, "admin_edit_target", "password123", nil)
	if err != nil {
		t.Fatal(err)
	}
	users := NewAdminUserService(NewProductionAdminStore(q, serviceTestEmail(t)))
	initial, err := q.GetAdminRuntimeAccount(ctx, pair.UserID)
	if err != nil || initial == nil {
		t.Fatalf("load initial target: %#v, err=%v", initial, err)
	}
	staleGeneration := initial.AuthGeneration

	newEmail := "admin-edit-target@example.com"
	newUsername := "admin_edit_target_renamed"
	optOut := true
	updated, err := users.Update(ctx, pair.UserID, AdminUserUpdate{
		ExpectedAuthGeneration: &staleGeneration,
		Username:               &newUsername, Email: &newEmail, CommunicationOptOut: &optOut,
	})
	if err != nil {
		t.Fatalf("update profile: %v", err)
	}
	if updated.Username != newUsername || updated.Email == nil || *updated.Email != newEmail || updated.EmailVerified || !updated.CommunicationOptOut {
		t.Fatalf("updated profile = %#v", updated)
	}
	generation := updated.AuthGeneration
	stored, err := q.GetUserByID(ctx, pair.UserID)
	if err != nil || stored == nil || stored.EmailConfirmationUrl == nil || stored.AuthGeneration < 1 {
		t.Fatalf("stored email confirmation/generation = %#v, err=%v", stored, err)
	}
	if _, err := users.Update(ctx, pair.UserID, AdminUserUpdate{ExpectedAuthGeneration: &staleGeneration, PushOptedOut: &optOut}); !errors.Is(err, apperrors.ErrConflict) {
		t.Fatalf("stale update error = %v, want conflict", err)
	}

	compromised := "compromised"
	updated, err = users.Update(ctx, pair.UserID, AdminUserUpdate{ExpectedAuthGeneration: &generation, SecurityState: &compromised})
	if err != nil {
		t.Fatalf("update security state: %v", err)
	}
	if updated.SecurityState != compromised || !updated.PasswordDisabled || !updated.PasswordResetRequired || updated.CompromisedAt == nil {
		t.Fatalf("updated security state = %#v", updated)
	}
	security, err := q.GetUserSecurityState(ctx, pair.UserID)
	if err != nil || security == nil || security.AuthGeneration < 2 {
		t.Fatalf("stored security generation = %#v, err=%v", security, err)
	}
	audit, err := q.ListAuditEvents(ctx, nil, 10)
	if err != nil {
		t.Fatal(err)
	}
	updatedEvents := 0
	for _, event := range audit {
		if event.Action == "admin_user_updated" && event.TargetAccountID != nil && *event.TargetAccountID == pair.UserID && event.ActorID == nil {
			updatedEvents++
		}
	}
	if updatedEvents != 2 {
		t.Fatalf("admin user update audit events = %d, want 2", updatedEvents)
	}
}

func TestAdminUserModeratorToggleCreatesAndRevokesMembership(t *testing.T) {
	q, auth, _, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	pair, err := auth.Signup(ctx, "admin_moderator_target", "password123", nil)
	if err != nil {
		t.Fatal(err)
	}
	users := NewAdminUserService(NewProductionAdminStore(q, nil))
	set := func(enabled bool) *AdminUser {
		t.Helper()
		current, err := users.Get(ctx, pair.UserID)
		if err != nil {
			t.Fatalf("get user: %v", err)
		}
		updated, err := users.Update(ctx, pair.UserID, AdminUserUpdate{ExpectedAuthGeneration: &current.AuthGeneration, IsAdmin: &enabled})
		if err != nil {
			t.Fatalf("set moderator %t: %v", enabled, err)
		}
		return updated
	}
	for _, enabled := range []bool{true, false, true} {
		if updated := set(enabled); updated.IsAdmin != enabled {
			t.Fatalf("moderator = %t, want %t", updated.IsAdmin, enabled)
		}
	}
}

func TestAdminUserModeratorTogglePreservesExistingMembershipData(t *testing.T) {
	q, auth, _, _, _, _, _, _, _ := setupServices(t)
	ctx := context.Background()
	pair, err := auth.Signup(ctx, "admin_existing_moderator", "password123", nil)
	if err != nil {
		t.Fatal(err)
	}
	keyID := "test-admin-key"
	enrolledAt := time.Now().UTC()
	if err := q.UpsertAdminMembership(ctx, db.AdminMembershipParams{
		ID: uuid.New(), UserID: pair.UserID, Permissions: []string{"users.read"}, Active: true,
		TotpSecretCiphertext: []byte("encrypted-totp"), TotpKeyID: &keyID, TotpEnrolledAt: &enrolledAt,
	}); err != nil {
		t.Fatalf("seed admin membership: %v", err)
	}
	users := NewAdminUserService(NewProductionAdminStore(q, nil))
	generation := int64(0)
	enabled := true
	if _, err := users.Update(ctx, pair.UserID, AdminUserUpdate{ExpectedAuthGeneration: &generation, IsAdmin: &enabled}); err != nil {
		t.Fatalf("enable moderator: %v", err)
	}
	membership, err := q.GetAdminMembership(ctx, pair.UserID)
	if err != nil || membership == nil || len(membership.Permissions) != 1 || membership.TotpKeyID == nil || string(membership.TotpSecretCiphertext) != "encrypted-totp" {
		t.Fatalf("membership = %#v, err=%v; want existing data preserved", membership, err)
	}
}
