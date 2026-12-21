package handler

import (
	"context"
	"net/http"
	"time"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

// AdminMetricsServicer serves the aggregate counts on the admin dashboard.
type AdminMetricsServicer struct {
	q   *db.Queries
	now func() time.Time
}

func NewAdminMetricsServicer(q *db.Queries) *AdminMetricsServicer {
	return &AdminMetricsServicer{q: q, now: time.Now}
}

func (s *AdminMetricsServicer) GetAdminMetrics(ctx context.Context) (genserver.ImplResponse, error) {
	if s == nil || s.q == nil {
		return adminResponse(ctx, service.ErrAdminRepositoryAbsent)
	}
	now := s.now().UTC()
	metrics, err := s.q.GetAdminMetrics(ctx, now)
	if err != nil {
		return adminResponse(ctx, err)
	}
	body := genserver.AdminMetricsDto{
		GeneratedAt: now,
		TotalUsers:  metrics.TotalUsers, VerifiedUsers: metrics.VerifiedUsers,
		NewUsers: metrics.NewUsers, NewUsersPrevious: metrics.NewUsersPrevious,
		DailyActiveUsers: metrics.DailyActiveUsers, WeeklyActiveUsers: metrics.WeeklyActiveUsers,
		MonthlyActiveUsers: metrics.MonthlyActiveUsers,
		TotalGroups:        metrics.TotalGroups, NewGroups: metrics.NewGroups, NewGroupsPrevious: metrics.NewGroupsPrevious,
		TotalPins: metrics.TotalPins, NewPins: metrics.NewPins, NewPinsPrevious: metrics.NewPinsPrevious,
		TotalPhotos: metrics.TotalPhotos, NewPhotos: metrics.NewPhotos, NewPhotosPrevious: metrics.NewPhotosPrevious,
		TotalLikes: metrics.TotalLikes, NewLikes: metrics.NewLikes, NewLikesPrevious: metrics.NewLikesPrevious,
		OpenReports: metrics.OpenReports,
		EmailsSent:  metrics.EmailsSent, EmailsPending: metrics.EmailsPending, EmailsFailed: metrics.EmailsFailed,
		Daily: make([]genserver.AdminMetricsDayDto, 0, len(metrics.Days)),
	}
	for _, day := range metrics.Days {
		body.Daily = append(body.Daily, genserver.AdminMetricsDayDto{Date: day.Date, NewUsers: day.NewUsers, NewPins: day.NewPins})
	}
	return genserver.Response(http.StatusOK, body), nil
}

var _ genserver.AdminMetricsAPIServicer = (*AdminMetricsServicer)(nil)
