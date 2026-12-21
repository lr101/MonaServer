package handler

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"time"

	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

// AdminUsersServicer exposes the bounded account projection. The service
// performs filtering at its persistence boundary and this adapter only maps
// the generated query values into that typed request.
type AdminUsersServicer struct {
	users            *service.AdminUserService
	emailLogin       *service.EmailLogin
	passwordRecovery *service.AdminPasswordRecovery
}

type adminUsersQueryKey struct{}

// WithAdminUsersVerifiedEmailPresence carries the generated parser's query
// presence bit across the frozen bool-only service signature. The value is
// deliberately request-scoped and never enters a durable model.
func WithAdminUsersVerifiedEmailPresence(ctx context.Context, verified bool) context.Context {
	return context.WithValue(ctx, adminUsersQueryKey{}, verified)
}

func adminUsersVerifiedEmailPresence(ctx context.Context) (bool, bool) {
	value, ok := ctx.Value(adminUsersQueryKey{}).(bool)
	return value, ok
}

// CaptureAdminUsersQuery must wrap the generated users controller route. The
// generated controller parses optional booleans into a plain bool, so this
// adapter records presence before invoking it and preserves an explicit
// verifiedEmail=false for the service layer.
func CaptureAdminUsersQuery(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if raw, ok := r.URL.Query()["verifiedEmail"]; ok && len(raw) > 0 {
			if value, err := strconv.ParseBool(raw[0]); err == nil {
				r = r.WithContext(WithAdminUsersVerifiedEmailPresence(r.Context(), value))
			}
		}
		next.ServeHTTP(w, r)
	})
}

func NewAdminUsersServicer(users *service.AdminUserService, login *service.EmailLogin, recovery *service.AdminPasswordRecovery) *AdminUsersServicer {
	return &AdminUsersServicer{users: users, emailLogin: login, passwordRecovery: recovery}
}

func (s *AdminUsersServicer) ListAdminUsers(ctx context.Context, cursor string, limit int32, search string, securityState genserver.AdminSecurityState, verifiedEmail bool, createdAfter, createdBefore time.Time) (genserver.ImplResponse, error) {
	if s == nil || s.users == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	query := service.AdminUserQuery{Cursor: cursor, Limit: int(limit), Search: search, SecurityState: string(securityState)}
	if value, present := adminUsersVerifiedEmailPresence(ctx); present {
		query.VerifiedEmail = &value
	} else if verifiedEmail {
		// Direct generated callers can still express true without the
		// presence middleware; false remains the omitted default in that
		// compatibility path.
		query.VerifiedEmail = &verifiedEmail
	}
	if !createdAfter.IsZero() {
		query.CreatedAfter = &createdAfter
	}
	if !createdBefore.IsZero() {
		query.CreatedBefore = &createdBefore
	}
	page, err := s.users.List(ctx, query)
	if err != nil {
		return adminResponse(ctx, err)
	}
	body := genserver.AdminUserPageDto{Items: make([]genserver.AdminUserDto, 0, len(page.Items)), NextCursor: page.Next}
	for _, user := range page.Items {
		body.Items = append(body.Items, toAdminUser(user))
	}
	return genserver.Response(http.StatusOK, body), nil
}

func (s *AdminUsersServicer) GetAdminUser(ctx context.Context, userID string) (genserver.ImplResponse, error) {
	if s == nil || s.users == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	id, err := parseAdminUUID(userID)
	if err != nil {
		return adminResponse(ctx, err)
	}
	user, err := s.users.Get(ctx, id)
	if err != nil {
		return adminResponse(ctx, err)
	}
	return genserver.Response(http.StatusOK, toAdminUserDetails(*user)), nil
}

func (s *AdminUsersServicer) UpdateAdminUser(ctx context.Context, userID string, request genserver.AdminUserUpdateDto) (genserver.ImplResponse, error) {
	if s == nil || s.users == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	id, err := parseAdminUUID(userID)
	if err != nil {
		return adminResponse(ctx, err)
	}
	update := service.AdminUserUpdate{
		ExpectedAuthGeneration: request.ExpectedAuthGeneration,
		Username:               request.Username, Email: request.Email, SecurityState: request.SecurityState,
		PasswordDisabled: request.PasswordDisabled, PasswordResetRequired: request.PasswordResetRequired,
		CommunicationOptOut: request.CommunicationOptOut, PushOptedOut: request.PushOptedOut,
		IsAdmin: request.IsAdmin,
	}
	user, err := s.users.Update(ctx, id, update)
	if err != nil {
		return adminResponse(ctx, err)
	}
	return genserver.Response(http.StatusOK, toAdminUserDetails(*user)), nil
}

func (s *AdminUsersServicer) VerifyAdminUserEmail(ctx context.Context, userID string) (genserver.ImplResponse, error) {
	if s == nil || s.users == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	id, err := parseAdminUUID(userID)
	if err != nil {
		return adminResponse(ctx, err)
	}
	user, err := s.users.VerifyEmail(ctx, id)
	if err != nil {
		return adminResponse(ctx, err)
	}
	return genserver.Response(http.StatusOK, toAdminUserDetails(*user)), nil
}

func (s *AdminUsersServicer) SendAdminUserLoginLink(ctx context.Context, userID string, request genserver.AdminLoginLinkCampaignRequestDto) (genserver.ImplResponse, error) {
	if s == nil || s.emailLogin == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	id, err := parseAdminUUID(userID)
	if err != nil {
		return adminResponse(ctx, err)
	}
	issueRequest := service.LoginLinkIssueRequest{AccountID: id, ByAdmin: true}
	hasCampaignContext := request.CampaignId != "" || request.CampaignRevision != 0 || request.SendId != ""
	if hasCampaignContext {
		if request.CampaignId == "" || request.CampaignRevision < 1 || request.SendId == "" {
			return adminResponse(ctx, service.ErrInvalidCampaign)
		}
		campaignID, err := parseAdminUUID(request.CampaignId)
		if err != nil {
			return adminResponse(ctx, err)
		}
		sendID, err := parseAdminUUID(request.SendId)
		if err != nil {
			return adminResponse(ctx, err)
		}
		issueRequest.CampaignID = campaignID
		issueRequest.CampaignRevision = request.CampaignRevision
		issueRequest.CampaignSendID = sendID
	}
	result, err := s.emailLogin.IssueLoginLink(ctx, issueRequest)
	if err != nil {
		if errors.Is(err, service.ErrInvalidEmailLink) {
			return adminResponse(ctx, service.ErrLoginRecipientUnavailable)
		}
		return adminResponse(ctx, err)
	}
	if result == nil || (!result.Issued && !result.AlreadyQueued) {
		return adminResponse(ctx, service.ErrLoginRecipientUnavailable)
	}
	return genserver.Response(http.StatusAccepted, nil), nil
}

func (s *AdminUsersServicer) SendAdminUserPasswordResetLink(ctx context.Context, userID string) (genserver.ImplResponse, error) {
	if s == nil || s.passwordRecovery == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	id, err := parseAdminUUID(userID)
	if err != nil {
		return adminResponse(ctx, err)
	}
	if err := s.passwordRecovery.SendPasswordResetLink(ctx, id); err != nil {
		return adminResponse(ctx, err)
	}
	return genserver.Response(http.StatusAccepted, nil), nil
}

var _ genserver.AdminUsersAPIServicer = (*AdminUsersServicer)(nil)
