package service

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/mail"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
)

var (
	ErrInvalidUserQuery     = apperrors.New(http.StatusBadRequest, "invalid user query")
	ErrInvalidUserUpdate    = apperrors.New(http.StatusBadRequest, "invalid user update")
	ErrUserNotFound         = apperrors.New(http.StatusNotFound, "user was not found")
	ErrUserEmailUnavailable = apperrors.New(http.StatusConflict, "user email cannot be verified")
)

const maxAdminUserSearchBytes = 256

// AdminUser is the safe administrative account projection. It intentionally
// has no password, refresh token, action token, provider token, or delivery
// payload field, so accidental JSON encoding cannot disclose credentials.
type AdminUser struct {
	ID                    uuid.UUID
	Username              string
	Email                 *string
	EmailVerified         bool
	AccountActivated      bool
	CreatedAt             time.Time
	SecurityState         string
	AuthGeneration        int64
	PasswordDisabled      bool
	PasswordResetRequired bool
	IsAdmin               bool
	CompromisedAt         *time.Time
	EligibilityReasons    []string
	CommunicationOptOut   bool
	PushOptedOut          bool
	RegisteredDeviceCount int32
}

// AdminUserUpdate contains the editable account fields exposed to admins.
// Identity, creation metadata, authentication generation, eligibility, and
// aggregate device counts are managed by the server.
type AdminUserUpdate struct {
	ExpectedAuthGeneration *int64
	Username               *string
	Email                  *string
	SecurityState          *string
	PasswordDisabled       *bool
	PasswordResetRequired  *bool
	CommunicationOptOut    *bool
	PushOptedOut           *bool
	// IsAdmin grants or revokes moderator rights inside the consumer app.
	IsAdmin *bool
}

type AdminUserQuery struct {
	Cursor        string
	Limit         int
	Search        string
	SecurityState string
	VerifiedEmail *bool
	CreatedAfter  *time.Time
	CreatedBefore *time.Time
}

type AdminUserPage struct {
	Items []AdminUser
	Next  *string
}

// AdminUserStore is deliberately paginated at the persistence boundary. A
// production implementation must evaluate filters in PostgreSQL and return
// one stable page; it must not load every account into a request handler.
type AdminUserStore interface {
	ListUsers(context.Context, AdminUserQuery) (AdminUserPage, error)
	GetUser(context.Context, uuid.UUID) (*AdminUser, error)
	VerifyUserEmail(context.Context, uuid.UUID) (*AdminUser, error)
	UpdateUser(context.Context, uuid.UUID, AdminUserUpdate) (*AdminUser, error)
}

type AdminUserService struct {
	store AdminUserStore
}

func NewAdminUserService(store AdminUserStore) *AdminUserService {
	return &AdminUserService{store: store}
}

func (s *AdminUserService) Update(ctx context.Context, id uuid.UUID, update AdminUserUpdate) (*AdminUser, error) {
	if s == nil || s.store == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	if id == uuid.Nil {
		return nil, ErrInvalidUserUpdate
	}
	update, err := normalizeAdminUserUpdate(update)
	if err != nil {
		return nil, err
	}
	user, err := s.store.UpdateUser(ctx, id, update)
	if err != nil {
		return nil, err
	}
	if user == nil {
		return nil, ErrUserNotFound
	}
	clean := sanitizeUser(*user)
	return &clean, nil
}

func normalizeAdminUserUpdate(update AdminUserUpdate) (AdminUserUpdate, error) {
	if update.ExpectedAuthGeneration == nil || *update.ExpectedAuthGeneration < 0 ||
		(update.Username == nil && update.Email == nil && update.SecurityState == nil &&
			update.PasswordDisabled == nil && update.PasswordResetRequired == nil &&
			update.CommunicationOptOut == nil && update.PushOptedOut == nil && update.IsAdmin == nil) {
		return AdminUserUpdate{}, ErrInvalidUserUpdate
	}
	if update.Username != nil {
		value := strings.TrimSpace(*update.Username)
		if value == "" || utf8.RuneCountInString(value) > 255 || strings.Contains(value, "@") {
			return AdminUserUpdate{}, ErrInvalidUserUpdate
		}
		update.Username = &value
	}
	if update.Email != nil {
		value := strings.TrimSpace(*update.Email)
		parsed, err := mail.ParseAddress(value)
		if err != nil || parsed.Address != value || utf8.RuneCountInString(value) > 255 {
			return AdminUserUpdate{}, ErrInvalidUserUpdate
		}
		update.Email = &value
	}
	if update.SecurityState != nil {
		value := strings.TrimSpace(*update.SecurityState)
		if value != "normal" && value != "password_disabled" && value != "compromised" && value != "secured_manual_recovery_required" {
			return AdminUserUpdate{}, ErrInvalidUserUpdate
		}
		update.SecurityState = &value
	}
	return update, nil
}

func adminUserSecurityValues(state string, now time.Time) (passwordDisabled, passwordResetRequired bool, compromisedAt *time.Time) {
	switch state {
	case "password_disabled", "compromised", "secured_manual_recovery_required":
		passwordDisabled, passwordResetRequired = true, true
		if state == "compromised" {
			compromisedAt = &now
		}
	}
	return passwordDisabled, passwordResetRequired, compromisedAt
}

func (s *AdminUserService) VerifyEmail(ctx context.Context, id uuid.UUID) (*AdminUser, error) {
	if s == nil || s.store == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	if id == uuid.Nil {
		return nil, ErrInvalidUserQuery
	}
	user, err := s.store.VerifyUserEmail(ctx, id)
	if err != nil {
		return nil, err
	}
	if user == nil {
		return nil, ErrUserNotFound
	}
	clean := sanitizeUser(*user)
	return &clean, nil
}

func normalizeUserQuery(request AdminUserQuery) (AdminUserQuery, error) {
	if request.Limit == 0 {
		request.Limit = defaultPageLimit
	}
	if request.Limit < 1 || request.Limit > maxPageLimit || len([]byte(request.Search)) > maxAdminUserSearchBytes || !hasText(request.Search, maxAdminUserSearchBytes) {
		return AdminUserQuery{}, ErrInvalidUserQuery
	}
	request.Search = strings.TrimSpace(request.Search)
	if request.SecurityState != "" && !validSecurityState(request.SecurityState) {
		return AdminUserQuery{}, ErrInvalidUserQuery
	}
	if request.CreatedAfter != nil && request.CreatedBefore != nil && request.CreatedAfter.After(*request.CreatedBefore) {
		return AdminUserQuery{}, ErrInvalidUserQuery
	}
	if request.Cursor != "" {
		if _, err := decodeUserCursor(request.Cursor); err != nil {
			return AdminUserQuery{}, err
		}
	}
	return request, nil
}

func (s *AdminUserService) List(ctx context.Context, request AdminUserQuery) (*AdminUserPage, error) {
	if s == nil || s.store == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	request, err := normalizeUserQuery(request)
	if err != nil {
		return nil, err
	}
	page, err := s.store.ListUsers(ctx, request)
	if err != nil {
		return nil, err
	}
	page.Items = sanitizeUsers(page.Items)
	return &page, nil
}

func (s *AdminUserService) Get(ctx context.Context, id uuid.UUID) (*AdminUser, error) {
	if s == nil || s.store == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	if id == uuid.Nil {
		return nil, ErrInvalidUserQuery
	}
	user, err := s.store.GetUser(ctx, id)
	if err != nil {
		return nil, err
	}
	if user == nil {
		return nil, ErrUserNotFound
	}
	clean := sanitizeUser(*user)
	return &clean, nil
}

func sanitizeUsers(users []AdminUser) []AdminUser {
	out := make([]AdminUser, 0, len(users))
	for _, user := range users {
		out = append(out, sanitizeUser(user))
	}
	return out
}

func sanitizeUser(user AdminUser) AdminUser {
	user.Username = strings.TrimSpace(user.Username)
	if user.Email != nil {
		email := strings.TrimSpace(*user.Email)
		user.Email = &email
	}
	user.CompromisedAt = cloneTime(user.CompromisedAt)
	if user.SecurityState == "" {
		user.SecurityState = "normal"
	}
	if user.AuthGeneration < 0 {
		user.AuthGeneration = 0
	}
	if user.RegisteredDeviceCount < 0 {
		user.RegisteredDeviceCount = 0
	}
	reasons := make([]string, 0, len(user.EligibilityReasons))
	seen := make(map[string]struct{}, len(user.EligibilityReasons))
	for _, reason := range user.EligibilityReasons {
		reason = safeOptionalReason(reason)
		if reason == "" {
			reason = "ineligible"
		}
		if _, ok := seen[reason]; ok {
			continue
		}
		seen[reason] = struct{}{}
		reasons = append(reasons, reason)
	}
	sort.Strings(reasons)
	user.EligibilityReasons = reasons
	return user
}

func encodeUserCursor(id uuid.UUID) string {
	return base64.RawURLEncoding.EncodeToString([]byte("u:" + id.String()))
}

func decodeUserCursor(cursor string) (uuid.UUID, error) {
	b, err := base64.RawURLEncoding.DecodeString(cursor)
	if err != nil || !strings.HasPrefix(string(b), "u:") {
		return uuid.Nil, ErrInvalidUserQuery
	}
	id, err := uuid.Parse(strings.TrimPrefix(string(b), "u:"))
	if err != nil || id == uuid.Nil {
		return uuid.Nil, ErrInvalidUserQuery
	}
	return id, nil
}
