package service

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
)

// ProductionAdminStore maps the database facade to the admin service stores.
type ProductionAdminStore struct {
	queries *db.Queries
	mail    *Email
}

func NewProductionAdminStore(queries *db.Queries, mail ...*Email) *ProductionAdminStore {
	store := &ProductionAdminStore{queries: queries}
	if len(mail) > 0 {
		store.mail = mail[0]
	}
	return store
}

func (s *ProductionAdminStore) ListUsers(ctx context.Context, query AdminUserQuery) (AdminUserPage, error) {
	if s == nil || s.queries == nil {
		return AdminUserPage{}, ErrAdminRepositoryAbsent
	}
	var after *uuid.UUID
	if query.Cursor != "" {
		id, err := decodeUserCursor(query.Cursor)
		if err != nil {
			return AdminUserPage{}, err
		}
		after = &id
	}
	rows, err := s.queries.ListAdminRuntimeAccounts(ctx, db.AdminRuntimeAccountQuery{
		AfterID: after, Search: query.Search, SecurityState: query.SecurityState,
		VerifiedEmail: query.VerifiedEmail, CreatedAfter: query.CreatedAfter,
		CreatedBefore: query.CreatedBefore, IncludeAdmins: true, Limit: query.Limit + 1,
	})
	if err != nil {
		return AdminUserPage{}, err
	}
	page := AdminUserPage{Items: make([]AdminUser, 0, len(rows))}
	for _, row := range rows {
		page.Items = append(page.Items, adminUserFromRuntime(row))
	}
	if len(page.Items) > query.Limit {
		page.Items = page.Items[:query.Limit]
		next := encodeUserCursor(page.Items[len(page.Items)-1].ID)
		page.Next = &next
	}
	return page, nil
}

func (s *ProductionAdminStore) GetUser(ctx context.Context, id uuid.UUID) (*AdminUser, error) {
	if s == nil || s.queries == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	row, err := s.queries.GetAdminRuntimeAccount(ctx, id)
	if err != nil || row == nil {
		return nil, err
	}
	user := adminUserFromRuntime(*row)
	return &user, nil
}

func (s *ProductionAdminStore) VerifyUserEmail(ctx context.Context, id uuid.UUID) (*AdminUser, error) {
	if s == nil || s.queries == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	var verified *AdminUser
	err := s.queries.InTxRetry(ctx, func(tx *db.Queries) error {
		row, err := tx.GetAdminRuntimeAccount(ctx, id)
		if err != nil {
			return err
		}
		if row == nil {
			return ErrUserNotFound
		}
		if row.Email == nil {
			return ErrUserEmailUnavailable
		}
		if !row.EmailConfirmed {
			ok, err := tx.ConfirmUserEmailWithClaim(ctx, id)
			if err != nil {
				return err
			}
			if !ok {
				return ErrUserEmailUnavailable
			}
			if err := tx.CreateAuditEvent(ctx, db.AuditEventParams{ID: uuid.New(), TargetAccountID: &id, Action: "admin_email_verified"}); err != nil {
				return err
			}
		}
		row, err = tx.GetAdminRuntimeAccount(ctx, id)
		if err != nil {
			return err
		}
		if row == nil {
			return ErrUserNotFound
		}
		user := adminUserFromRuntime(*row)
		verified = &user
		return nil
	})
	return verified, err
}

func (s *ProductionAdminStore) UpdateUser(ctx context.Context, id uuid.UUID, update AdminUserUpdate) (*AdminUser, error) {
	if s == nil || s.queries == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	var updated *AdminUser
	err := s.queries.InTxRetry(ctx, func(tx *db.Queries) error {
		state, err := tx.LockUserSecurity(ctx, id)
		if err != nil {
			return err
		}
		if state == nil || state.IsDeleted {
			return ErrUserNotFound
		}
		if update.ExpectedAuthGeneration == nil || state.AuthGeneration != *update.ExpectedAuthGeneration {
			return apperrors.ErrConflict
		}
		row, err := tx.GetAdminRuntimeAccount(ctx, id)
		if err != nil {
			return err
		}
		if row == nil {
			return ErrUserNotFound
		}

		changed := make([]string, 0, 5)
		authInvalidated := false
		if update.Username != nil && row.Username != *update.Username {
			existing, err := tx.GetUserByUsername(ctx, *update.Username)
			if err != nil {
				return err
			}
			if existing != nil && existing.ID != id {
				return apperrors.ErrConflict
			}
			if err := tx.UpdateUserUsername(ctx, id, *update.Username); err != nil {
				return err
			}
			row.Username = *update.Username
			changed = append(changed, "username")
		}

		securityState := row.SecurityState
		passwordDisabled := row.PasswordDisabled
		passwordResetRequired := row.PasswordResetRequired
		compromisedAt := row.CompromisedAt
		securityStateChanged := update.SecurityState != nil && row.SecurityState != *update.SecurityState
		if securityStateChanged {
			securityState = *update.SecurityState
			passwordDisabled, passwordResetRequired, compromisedAt = adminUserSecurityValues(securityState, time.Now().UTC())
		}
		if update.PasswordDisabled != nil {
			passwordDisabled = *update.PasswordDisabled
		}
		if update.PasswordResetRequired != nil {
			passwordResetRequired = *update.PasswordResetRequired
		}
		passwordDisabledChanged := row.PasswordDisabled != passwordDisabled
		passwordResetRequiredChanged := row.PasswordResetRequired != passwordResetRequired
		if securityStateChanged || passwordDisabledChanged || passwordResetRequiredChanged {
			if _, err := tx.AdvanceUserAuthGeneration(ctx, id); err != nil {
				return err
			}
			if securityState == "normal" && !passwordDisabled && !passwordResetRequired && compromisedAt == nil {
				if err := tx.ClearUserRecoveryRestriction(ctx, id); err != nil {
					return err
				}
			} else if err := tx.SetUserSecurityState(ctx, id, securityState, passwordDisabled, passwordResetRequired, compromisedAt); err != nil {
				return err
			}
			if err := tx.InvalidateUserTokens(ctx, id); err != nil {
				return err
			}
			if err := tx.RevokeAdminSessionsForUser(ctx, id); err != nil {
				return err
			}
			if err := tx.RevokeAdminLoginChallengesForUser(ctx, id); err != nil {
				return err
			}
			authInvalidated = true
			row.SecurityState = securityState
			row.PasswordDisabled = passwordDisabled
			row.PasswordResetRequired = passwordResetRequired
			row.CompromisedAt = compromisedAt
			if securityStateChanged {
				changed = append(changed, "securityState")
			}
			if passwordDisabledChanged {
				changed = append(changed, "passwordDisabled")
			}
			if passwordResetRequiredChanged {
				changed = append(changed, "passwordResetRequired")
			}
		}

		if update.Email != nil && (row.Email == nil || db.CanonicalEmail(*row.Email) != db.CanonicalEmail(*update.Email)) {
			if row.SecurityState != "normal" || s.mail == nil {
				return ErrUserEmailUnavailable
			}
			if !authInvalidated {
				if _, err := tx.AdvanceUserAuthGeneration(ctx, id); err != nil {
					return err
				}
				if err := tx.InvalidateUserTokens(ctx, id); err != nil {
					return err
				}
				if err := tx.RevokeAdminSessionsForUser(ctx, id); err != nil {
					return err
				}
				if err := tx.RevokeAdminLoginChallengesForUser(ctx, id); err != nil {
					return err
				}
				authInvalidated = true
			}
			confirmationURL := randomURL()
			if err := tx.ChangeUserEmail(ctx, id, update.Email, &confirmationURL); err != nil {
				return err
			}
			if err := deliverEmailConfirmation(ctx, s.mail, row.Username, *update.Email, confirmationURL); err != nil {
				return err
			}
			row.Email = update.Email
			row.EmailConfirmed = false
			changed = append(changed, "email")
		}

		if update.CommunicationOptOut != nil || update.PushOptedOut != nil {
			preferences, err := tx.GetCommunicationPreferences(ctx, id)
			if err != nil {
				return err
			}
			securityEmailEnabled, generalEmailEnabled, pushEnabled := true, true, true
			if preferences != nil {
				securityEmailEnabled = preferences.SecurityEmailEnabled
				generalEmailEnabled = preferences.GeneralEmailEnabled
				pushEnabled = preferences.PushEnabled
			}
			if update.CommunicationOptOut != nil && generalEmailEnabled == *update.CommunicationOptOut {
				generalEmailEnabled = !*update.CommunicationOptOut
				changed = append(changed, "communicationOptOut")
			}
			if update.PushOptedOut != nil && pushEnabled == *update.PushOptedOut {
				pushEnabled = !*update.PushOptedOut
				changed = append(changed, "pushOptedOut")
			}
			if _, err := tx.UpsertCommunicationPreferences(ctx, id, securityEmailEnabled, generalEmailEnabled, pushEnabled); err != nil {
				return err
			}
		}

		if update.IsAdmin != nil && row.IsAdmin != *update.IsAdmin {
			if err := setAppModerator(ctx, tx, id, *update.IsAdmin); err != nil {
				return err
			}
			changed = append(changed, "isAdmin")
		}

		if len(changed) > 0 {
			metadata, err := json.Marshal(map[string][]string{"fields": changed})
			if err != nil {
				return err
			}
			if err := tx.CreateAuditEvent(ctx, db.AuditEventParams{
				ID: uuid.New(), TargetAccountID: &id, Action: "admin_user_updated", Metadata: metadata,
			}); err != nil {
				return err
			}
		}

		row, err = tx.GetAdminRuntimeAccount(ctx, id)
		if err != nil {
			return err
		}
		if row == nil {
			return ErrUserNotFound
		}
		user := adminUserFromRuntime(*row)
		updated = &user
		return nil
	})
	return updated, err
}

// setAppModerator toggles the membership that gives an account moderator rights
// in the consumer API. Existing permissions and enrollment data are preserved.
func setAppModerator(ctx context.Context, tx *db.Queries, id uuid.UUID, enabled bool) error {
	if !enabled {
		return tx.RevokeAdminMembership(ctx, id)
	}
	membership, err := tx.GetAdminMembership(ctx, id)
	if err != nil {
		return err
	}
	params := db.AdminMembershipParams{ID: uuid.New(), UserID: id, Permissions: []string{}, Active: true}
	if membership != nil {
		params.ID = membership.ID
		params.Permissions = membership.Permissions
		params.TotpSecretCiphertext = membership.TotpSecretCiphertext
		params.TotpKeyID = membership.TotpKeyID
		params.TotpEnrolledAt = membership.TotpEnrolledAt
	}
	return tx.UpsertAdminMembership(ctx, params)
}

func adminUserFromRuntime(row db.AdminRuntimeAccount) AdminUser {
	user := AdminUser{
		ID:                    row.ID,
		Username:              row.Username,
		Email:                 row.Email,
		EmailVerified:         row.EmailConfirmed,
		AccountActivated:      row.AccountActivated,
		CreatedAt:             row.CreatedAt,
		SecurityState:         row.SecurityState,
		AuthGeneration:        row.AuthGeneration,
		PasswordDisabled:      row.PasswordDisabled,
		PasswordResetRequired: row.PasswordResetRequired,
		IsAdmin:               row.IsAdmin,
		CompromisedAt:         row.CompromisedAt,
		CommunicationOptOut:   !row.GeneralEmailEnabled,
		PushOptedOut:          !row.PushEnabled,
		RegisteredDeviceCount: row.DeviceCount,
	}
	user.EligibilityReasons = emailEligibility(row)
	return user
}

func emailEligibility(row db.AdminRuntimeAccount) []string {
	switch {
	case row.Email == nil || strings.TrimSpace(*row.Email) == "":
		return []string{"missing_email"}
	case !row.EmailConfirmed:
		return []string{"email_unverified"}
	case !row.GeneralEmailEnabled:
		return []string{"email_opted_out"}
	default:
		return nil
	}
}

func (s *ProductionAdminStore) ListAudit(ctx context.Context, query AdminAuditQuery) (AdminAuditPage, error) {
	if s == nil || s.queries == nil {
		return AdminAuditPage{}, ErrAdminRepositoryAbsent
	}
	var after *uuid.UUID
	if query.Cursor != "" {
		id, err := decodeAuditCursor(query.Cursor)
		if err != nil {
			return AdminAuditPage{}, err
		}
		after = &id
	}
	rows, err := s.queries.ListAdminRuntimeAuditEvents(ctx, db.AdminRuntimeAuditQuery{AfterID: after, TargetAccountID: query.TargetID, Action: query.Action, Limit: query.Limit + 1})
	if err != nil {
		return AdminAuditPage{}, err
	}
	page := AdminAuditPage{Items: make([]AdminAuditEvent, 0, len(rows))}
	for _, row := range rows {
		details := auditDetails(row.Metadata)
		outcome := ""
		if row.Outcome != nil {
			outcome = *row.Outcome
		}
		page.Items = append(page.Items, AdminAuditEvent{ID: row.ID, ActorID: row.ActorID, TargetID: row.TargetAccountID, Action: row.Action, Outcome: outcome, Reason: row.Reason, Details: details, OccurredAt: row.CreatedAt})
	}
	if len(page.Items) > query.Limit {
		page.Items = page.Items[:query.Limit]
		next := encodeAuditCursor(page.Items[len(page.Items)-1].ID)
		page.Next = &next
	}
	return page, nil
}

// auditDetails flattens event metadata to text. Lists, such as the edited
// fields of an account, are joined.
func auditDetails(metadata []byte) map[string]string {
	var raw map[string]any
	_ = json.Unmarshal(metadata, &raw)
	details := make(map[string]string, len(raw))
	for key, value := range raw {
		if list, ok := value.([]any); ok {
			parts := make([]string, 0, len(list))
			for _, item := range list {
				parts = append(parts, fmt.Sprint(item))
			}
			details[key] = strings.Join(parts, ", ")
			continue
		}
		details[key] = fmt.Sprint(value)
	}
	return details
}

var _ AdminUserStore = (*ProductionAdminStore)(nil)
var _ AdminAuditStore = (*ProductionAdminStore)(nil)
