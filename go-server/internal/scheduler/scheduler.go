package scheduler

import (
	"context"
	"log/slog"

	"github.com/robfig/cron/v3"
)

type Scheduler struct {
	c *cron.Cron
}

func New() *Scheduler {
	return &Scheduler{c: cron.New(cron.WithSeconds())}
}

func (s *Scheduler) AddWeeklyNotification(fn func(ctx context.Context)) error {
	_, err := s.c.AddFunc("0 0 14 * * SUN", func() { fn(context.Background()) })
	return err
}

// External: robfig/cron has no specifier for the last day of a month.
func (s *Scheduler) AddMonthlySeason(fn func(ctx context.Context)) error {
	_, err := s.c.AddFunc("0 59 23 * * *", func() { fn(context.Background()) })
	return err
}

func (s *Scheduler) Start() {
	s.c.Start()
	slog.Info("scheduler started")
}

func (s *Scheduler) Stop() { _ = s.c.Stop() }
