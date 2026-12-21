package handler

import (
	"context"
	"net/http"

	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

// AdminAuditServicer exposes the append-only audit projection. Redaction is
// performed in the service before this adapter copies metadata into DTOs.
type AdminAuditServicer struct {
	audit *service.AdminAuditService
}

func NewAdminAuditServicer(audit *service.AdminAuditService) *AdminAuditServicer {
	return &AdminAuditServicer{audit: audit}
}

func (s *AdminAuditServicer) ListAdminAudit(ctx context.Context, cursor string, limit int32, targetUserID string, action string) (genserver.ImplResponse, error) {
	if s == nil || s.audit == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	page, err := s.audit.List(ctx, cursor, int(limit), targetUserID, action)
	if err != nil {
		return adminResponse(ctx, err)
	}
	body := genserver.AdminAuditPageDto{Items: make([]genserver.AdminAuditEventDto, 0, len(page.Items)), NextCursor: page.Next}
	for _, event := range page.Items {
		body.Items = append(body.Items, toAdminAudit(event))
	}
	return genserver.Response(http.StatusOK, body), nil
}

var _ genserver.AdminAuditAPIServicer = (*AdminAuditServicer)(nil)
