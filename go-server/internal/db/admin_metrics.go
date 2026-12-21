package db

import (
	"context"
	"time"

	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

// AdminMetrics holds aggregate dashboard counts and a 30-day daily series.
type AdminMetrics struct {
	dbgen.GetAdminMetricsRow
	Days []AdminMetricsDay
}

type AdminMetricsDay struct {
	Date     time.Time
	NewUsers int64
	NewPins  int64
}

func (q *Queries) GetAdminMetrics(ctx context.Context, now time.Time) (*AdminMetrics, error) {
	row, err := q.g.GetAdminMetrics(ctx, pgTZ(&now))
	if err != nil {
		return nil, err
	}
	days, err := q.g.ListAdminMetricsDays(ctx, pgTZ(&now))
	if err != nil {
		return nil, err
	}
	metrics := &AdminMetrics{GetAdminMetricsRow: row, Days: make([]AdminMetricsDay, 0, len(days))}
	for _, day := range days {
		metrics.Days = append(metrics.Days, AdminMetricsDay{Date: day.Day.Time.UTC(), NewUsers: day.NewUsers, NewPins: day.NewPins})
	}
	return metrics, nil
}
