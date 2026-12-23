package handler

import (
	"context"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

func adminResponse(ctx context.Context, err error) (genserver.ImplResponse, error) {
	if err == nil {
		return genserver.Response(http.StatusInternalServerError, nil), nil
	}
	status := apperrors.HTTPStatus(err)
	if status < http.StatusBadRequest || status > 599 {
		status = http.StatusInternalServerError
	}
	logServerError(ctx, status, err)
	code, message := v3ErrorMetadata(status)
	return genserver.Response(status, genserver.ApiErrorDto{Code: code, Message: message}), nil
}

func parseAdminUUID(value string) (uuid.UUID, error) {
	id, err := uuid.Parse(strings.TrimSpace(value))
	if err != nil || id == uuid.Nil {
		return uuid.Nil, service.ErrInvalidAdminID
	}
	return id, nil
}

func cloneStringValue(value *string) *string {
	if value == nil {
		return nil
	}
	copy := *value
	return &copy
}

func uuidStringPtr(value *uuid.UUID) *string {
	if value == nil {
		return nil
	}
	formatted := value.String()
	return &formatted
}

func cloneTimeValue(value *time.Time) *time.Time {
	if value == nil {
		return nil
	}
	copy := value.UTC()
	return &copy
}

func toAdminUser(user service.AdminUser) genserver.AdminUserDto {
	return genserver.AdminUserDto{
		Id: user.ID.String(), Username: user.Username, Email: cloneStringValue(user.Email), EmailVerified: user.EmailVerified,
		CreatedAt: user.CreatedAt, SecurityState: genserver.AdminSecurityState(user.SecurityState), AuthGeneration: user.AuthGeneration,
		PasswordDisabled: user.PasswordDisabled, PasswordResetRequired: user.PasswordResetRequired,
		IsAdmin: user.IsAdmin, CompromisedAt: cloneTimeValue(user.CompromisedAt), EligibilityReasons: append([]string(nil), user.EligibilityReasons...),
	}
}

func toAdminUserDetails(user service.AdminUser) genserver.AdminUserDetailsDto {
	return genserver.AdminUserDetailsDto{
		Id: user.ID.String(), Username: user.Username, Email: cloneStringValue(user.Email), EmailVerified: user.EmailVerified,
		CreatedAt: user.CreatedAt, SecurityState: genserver.AdminSecurityState(user.SecurityState), AuthGeneration: user.AuthGeneration,
		PasswordDisabled: user.PasswordDisabled, PasswordResetRequired: user.PasswordResetRequired,
		IsAdmin: user.IsAdmin, CompromisedAt: cloneTimeValue(user.CompromisedAt), EligibilityReasons: append([]string(nil), user.EligibilityReasons...),
		CommunicationOptOut: user.CommunicationOptOut, PushOptedOut: user.PushOptedOut,
		RegisteredDeviceCount: user.RegisteredDeviceCount,
		AccountActivated:      user.AccountActivated,
	}
}

func toAdminAudit(event service.AdminAuditEvent) genserver.AdminAuditEventDto {
	dto := genserver.AdminAuditEventDto{Action: event.Action, Details: map[string]string{}, Id: event.ID.String(), OccurredAt: event.OccurredAt, Outcome: event.Outcome}
	for key, value := range event.Details {
		dto.Details[key] = value
	}
	if event.ActorID != nil {
		id := event.ActorID.String()
		dto.ActorUserId = &id
	}
	if event.TargetID != nil {
		id := event.TargetID.String()
		dto.TargetUserId = &id
	}
	if event.Reason != nil {
		reason := *event.Reason
		dto.Reason = &reason
	}
	return dto
}
