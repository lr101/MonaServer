package service

import (
	"context"
	"encoding/base64"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
)

var (
	ErrInvalidAuditQuery = apperrors.New(http.StatusBadRequest, "invalid audit query")
	ErrAuditNotFound     = apperrors.New(http.StatusNotFound, "audit event was not found")
)

// AdminAuditEvent is the secret-free audit projection. Details are always
// copied and redacted before crossing this service boundary.
type AdminAuditEvent struct {
	ID         uuid.UUID
	ActorID    *uuid.UUID
	TargetID   *uuid.UUID
	Action     string
	Outcome    string
	Reason     *string
	Details    map[string]string
	OccurredAt time.Time
}

type AdminAuditQuery struct {
	Cursor   string
	Limit    int
	TargetID *uuid.UUID
	Action   string
}

type AdminAuditPage struct {
	Items []AdminAuditEvent
	Next  *string
}

type AdminAuditStore interface {
	ListAudit(context.Context, AdminAuditQuery) (AdminAuditPage, error)
}

type AdminAuditService struct {
	store AdminAuditStore
}

func NewAdminAuditService(store AdminAuditStore) *AdminAuditService {
	return &AdminAuditService{store: store}
}

func normalizeAuditQuery(query AdminAuditQuery) (AdminAuditQuery, error) {
	if query.Limit == 0 {
		query.Limit = defaultPageLimit
	}
	if query.Limit < 1 || query.Limit > maxPageLimit || len([]byte(query.Action)) > 64 || !utf8OrEmpty(query.Action) {
		return AdminAuditQuery{}, ErrInvalidAuditQuery
	}
	query.Action = strings.TrimSpace(query.Action)
	if query.Cursor != "" {
		if _, err := decodeAuditCursor(query.Cursor); err != nil {
			return AdminAuditQuery{}, err
		}
	}
	return query, nil
}

func utf8OrEmpty(value string) bool {
	return value == "" || validUTF8(value)
}

func (s *AdminAuditService) List(ctx context.Context, cursor string, limit int, targetID, action string) (*AdminAuditPage, error) {
	if s == nil || s.store == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	var target *uuid.UUID
	if strings.TrimSpace(targetID) != "" {
		id, err := uuid.Parse(strings.TrimSpace(targetID))
		if err != nil || id == uuid.Nil {
			return nil, ErrInvalidAuditQuery
		}
		target = &id
	}
	query, err := normalizeAuditQuery(AdminAuditQuery{Cursor: cursor, Limit: limit, TargetID: target, Action: action})
	if err != nil {
		return nil, err
	}
	page, err := s.store.ListAudit(ctx, query)
	if err != nil {
		return nil, err
	}
	for i := range page.Items {
		page.Items[i] = redactAuditEvent(page.Items[i])
	}
	return &page, nil
}

func redactAuditEvent(event AdminAuditEvent) AdminAuditEvent {
	event.Action = safeOptionalReason(event.Action)
	event.Outcome = safeOptionalReason(event.Outcome)
	if event.Action == "" {
		event.Action = "unknown"
	}
	if event.Outcome == "" {
		event.Outcome = "unknown"
	}
	if event.ActorID != nil {
		actorID := *event.ActorID
		event.ActorID = &actorID
	}
	if event.TargetID != nil {
		targetID := *event.TargetID
		event.TargetID = &targetID
	}
	event.Details = redactAuditDetails(event.Details)
	event.Reason = boundedAuditString(event.Reason, 2_000)
	return event
}

func boundedAuditString(value *string, max int) *string {
	if value == nil || !validUTF8(*value) || len([]byte(*value)) > max || strings.ContainsAny(*value, "\r\n\x00") {
		return nil
	}
	copy := strings.TrimSpace(*value)
	return &copy
}

func redactAuditDetails(details map[string]string) map[string]string {
	if len(details) == 0 {
		return map[string]string{}
	}
	keys := make([]string, 0, len(details))
	for key := range details {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	out := make(map[string]string, len(keys))
	for _, key := range keys {
		if len(out) >= 50 {
			break
		}
		cleanKey := strings.TrimSpace(key)
		if cleanKey == "" || len([]byte(cleanKey)) > 64 || !validUTF8(cleanKey) || strings.ContainsAny(cleanKey, "\r\n\x00") {
			continue
		}
		value := details[key]
		if isSecretAuditField(cleanKey) || looksLikeSecret(value) {
			out[cleanKey] = "[redacted]"
			continue
		}
		if !validUTF8(value) || strings.ContainsAny(value, "\r\n\x00") {
			out[cleanKey] = "[redacted]"
			continue
		}
		if len([]byte(value)) > 256 {
			value = truncateAuditUTF8(value, 256)
		}
		out[cleanKey] = value
	}
	return out
}

func truncateAuditUTF8(value string, maxBytes int) string {
	if maxBytes <= 0 || len([]byte(value)) <= maxBytes {
		return value
	}
	value = value[:maxBytes]
	for len(value) > 0 && !validUTF8(value) {
		value = value[:len(value)-1]
	}
	return value
}

func isSecretAuditField(key string) bool {
	key = strings.ToLower(strings.TrimSpace(key))
	for _, word := range []string{"token", "password", "secret", "credential", "authorization", "bearer", "cookie", "payload", "html"} {
		if strings.Contains(key, word) {
			return true
		}
	}
	return false
}

func looksLikeSecret(value string) bool {
	lower := strings.ToLower(value)
	for _, marker := range []string{"bearer ", "password=", "token=", "secret=", "-----begin ", "eyj"} {
		if strings.Contains(lower, marker) {
			return true
		}
	}
	return false
}

func encodeAuditCursor(id uuid.UUID) string {
	return base64.RawURLEncoding.EncodeToString([]byte("a:" + id.String()))
}

func decodeAuditCursor(cursor string) (uuid.UUID, error) {
	b, err := base64.RawURLEncoding.DecodeString(cursor)
	if err != nil || !strings.HasPrefix(string(b), "a:") {
		return uuid.Nil, ErrInvalidAuditQuery
	}
	id, err := uuid.Parse(strings.TrimPrefix(string(b), "a:"))
	if err != nil || id == uuid.Nil {
		return uuid.Nil, ErrInvalidAuditQuery
	}
	return id, nil
}
