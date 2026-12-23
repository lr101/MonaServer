package jobs

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math/rand"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
)

type Job = db.DurableJob

type DurableJobStore interface {
	ClaimDurableJobsByKinds(context.Context, string, []string, int, time.Duration) ([]db.DurableJob, error)
	ExtendDurableJobLease(context.Context, uuid.UUID, string, uuid.UUID, time.Duration) (bool, error)
	FinishDurableJob(context.Context, uuid.UUID, string, uuid.UUID, string) (bool, error)
	ReleaseDurableJobLease(context.Context, uuid.UUID, string, uuid.UUID, time.Time) (bool, error)
}

const (
	StatusCompleted = db.DurableJobCompleted
	StatusFailed    = db.DurableJobFailed
	StatusCancelled = db.DurableJobCancelled
)

type Outcome string

const (
	OutcomeProviderAccepted Outcome = "provider_accepted"
	OutcomeFailed           Outcome = "failed"
	OutcomeUnknownDelivery  Outcome = "unknown_delivery"
)

type Result struct {
	Status     string
	Outcome    Outcome
	Retry      bool
	RetryAfter time.Duration
	ErrorCode  string
	Err        error
}

func Success() Result { return Result{Status: StatusCompleted} }

func Retry(err error) Result { return Result{Retry: true, Outcome: OutcomeUnknownDelivery, Err: err} }

func Failed(err error) Result { return Result{Status: StatusFailed, Outcome: OutcomeFailed, Err: err} }

func Cancelled() Result { return Result{Status: StatusCancelled, Retry: true} }

type Handler interface {
	Handle(context.Context, Job) Result
}

type HandlerFunc func(context.Context, Job) Result

func (f HandlerFunc) Handle(ctx context.Context, job Job) Result { return f(ctx, job) }

type TypedHandler[T any] func(context.Context, Job, T) Result

type Config struct {
	WorkerID      string
	Concurrency   int
	PollInterval  time.Duration
	LeaseDuration time.Duration
	BackoffBase   time.Duration
	BackoffMax    time.Duration
	Jitter        float64
	DisableJitter bool
	Kinds         []string
	Clock         func() time.Time
	Rand          *rand.Rand
	Logger        *slog.Logger
}

const (
	defaultPollInterval  = time.Second
	defaultLeaseDuration = 30 * time.Second
	defaultBackoffBase   = time.Second
	defaultBackoffMax    = 5 * time.Minute
	defaultJitter        = 0.2
)

type Worker struct {
	store DurableJobStore
	cfg   Config

	mu       sync.RWMutex
	handlers map[string]Handler
	started  bool
	cancel   context.CancelFunc
	done     chan struct{}
	runErr   error

	handlersWG sync.WaitGroup
	randMu     sync.Mutex
}

func NewWorker(store DurableJobStore, cfg Config) *Worker {
	if cfg.WorkerID == "" {
		cfg.WorkerID = "worker-" + uuid.NewString()
	}
	if cfg.Concurrency <= 0 {
		cfg.Concurrency = 1
	}
	if cfg.PollInterval <= 0 {
		cfg.PollInterval = defaultPollInterval
	}
	if cfg.LeaseDuration <= 0 {
		cfg.LeaseDuration = defaultLeaseDuration
	}
	if cfg.BackoffBase <= 0 {
		cfg.BackoffBase = defaultBackoffBase
	}
	if cfg.BackoffMax <= 0 {
		cfg.BackoffMax = defaultBackoffMax
	}
	if cfg.BackoffMax < cfg.BackoffBase {
		cfg.BackoffMax = cfg.BackoffBase
	}
	if cfg.Jitter < 0 {
		cfg.Jitter = 0
	}
	if cfg.Jitter > 1 {
		cfg.Jitter = 1
	}
	if cfg.Jitter == 0 && !cfg.DisableJitter {
		cfg.Jitter = defaultJitter
	}
	if cfg.Clock == nil {
		cfg.Clock = time.Now
	}
	if cfg.Rand == nil {
		cfg.Rand = rand.New(rand.NewSource(time.Now().UnixNano()))
	}
	if cfg.Logger == nil {
		cfg.Logger = slog.Default()
	}

	kinds := make([]string, 0, len(cfg.Kinds))
	seen := make(map[string]struct{}, len(cfg.Kinds))
	for _, kind := range cfg.Kinds {
		kind = strings.TrimSpace(kind)
		if kind == "" {
			continue
		}
		if _, ok := seen[kind]; ok {
			continue
		}
		seen[kind] = struct{}{}
		kinds = append(kinds, kind)
	}
	cfg.Kinds = kinds

	return &Worker{store: store, cfg: cfg, handlers: make(map[string]Handler)}
}

func (w *Worker) Register(kind string, handler Handler) error {
	kind = strings.TrimSpace(kind)
	if kind == "" {
		return errors.New("job kind is required")
	}
	if handler == nil {
		return errors.New("job handler is required")
	}
	w.mu.Lock()
	w.handlers[kind] = handler
	w.mu.Unlock()
	return nil
}

func RegisterTyped[T any](w *Worker, kind string, handler TypedHandler[T]) error {
	if handler == nil {
		return errors.New("job handler is required")
	}
	return w.Register(kind, HandlerFunc(func(ctx context.Context, job Job) Result {
		var payload T
		if err := json.Unmarshal(job.Payload, &payload); err != nil {
			return Failed(fmt.Errorf("invalid job payload: %w", err))
		}
		return handler(ctx, job, payload)
	}))
}

func (w *Worker) handler(kind string) (Handler, bool) {
	w.mu.RLock()
	h, ok := w.handlers[kind]
	w.mu.RUnlock()
	return h, ok
}

func (w *Worker) handlesKind(kind string) bool {
	if len(w.cfg.Kinds) == 0 {
		return true
	}
	for _, allowed := range w.cfg.Kinds {
		if allowed == kind {
			return true
		}
	}
	return false
}

func (w *Worker) Process(ctx context.Context, job Job) error {
	if ctx == nil {
		ctx = context.Background()
	}
	if w.store == nil {
		return errors.New("job store is required")
	}
	if job.ID == uuid.Nil || job.LeaseToken == uuid.Nil || job.LeaseOwner == nil || *job.LeaseOwner == "" {
		return errors.New("claimed job lease is required")
	}

	handler, ok := w.handler(job.Kind)
	if !ok || !w.handlesKind(job.Kind) {
		return w.finish(ctx, job, StatusFailed)
	}

	handlerCtx, cancelHandler := context.WithCancel(ctx)
	heartbeatCtx, stopHeartbeat := context.WithCancel(ctx)
	heartbeatDone := make(chan bool, 1)
	go w.monitorLease(heartbeatCtx, job, cancelHandler, heartbeatDone)
	result := handler.Handle(handlerCtx, job)
	cancelHandler()
	stopHeartbeat()
	if <-heartbeatDone {
		return ErrLeaseLost
	}
	if ctx.Err() != nil {
		result = Cancelled()
	}

	if result.Retry || result.Status == StatusCancelled {
		if job.MaxAttempts > 0 && job.AttemptCount >= job.MaxAttempts {
			return w.finish(ctx, job, StatusFailed)
		}
		delay := w.retryDelay(job.AttemptCount, result.RetryAfter)
		availableAt := w.cfg.Clock().Add(delay)
		cleanupCtx, cleanupCancel := leaseCleanupContext(ctx)
		ok, err := w.store.ReleaseDurableJobLease(cleanupCtx, job.ID, *job.LeaseOwner, job.LeaseToken, availableAt)
		cleanupCancel()
		if err != nil {
			return err
		}
		if !ok {
			return ErrLeaseLost
		}
		return nil
	}

	status := result.Status
	if status == "" {
		if result.Err != nil {
			status = StatusFailed
		} else {
			status = StatusCompleted
		}
	}
	if status != StatusCompleted && status != StatusFailed && status != StatusCancelled {
		status = StatusFailed
	}
	return w.finish(ctx, job, status)
}

var ErrLeaseLost = errors.New("durable job lease lost")

const leaseCleanupTimeout = 5 * time.Second

func (w *Worker) monitorLease(ctx context.Context, job Job, cancelHandler context.CancelFunc, done chan<- bool) {
	lost := false
	interval := w.cfg.LeaseDuration / 3
	if interval <= 0 {
		interval = time.Nanosecond
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	defer func() { done <- lost }()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if ctx.Err() != nil {
				return
			}
			owner := ""
			if job.LeaseOwner != nil {
				owner = *job.LeaseOwner
			}
			ok, err := w.store.ExtendDurableJobLease(ctx, job.ID, owner, job.LeaseToken, w.cfg.LeaseDuration)
			if ctx.Err() != nil {
				return
			}
			if err != nil || !ok {
				lost = true
				cancelHandler()
				return
			}
		}
	}
}

func leaseCleanupContext(ctx context.Context) (context.Context, context.CancelFunc) {
	if ctx == nil {
		ctx = context.Background()
	}
	return context.WithTimeout(context.WithoutCancel(ctx), leaseCleanupTimeout)
}

func (w *Worker) finish(ctx context.Context, job Job, status string) error {
	owner := ""
	if job.LeaseOwner != nil {
		owner = *job.LeaseOwner
	}
	cleanupCtx, cleanupCancel := leaseCleanupContext(ctx)
	defer cleanupCancel()
	ok, err := w.store.FinishDurableJob(cleanupCtx, job.ID, owner, job.LeaseToken, status)
	if err != nil {
		return err
	}
	if !ok {
		return ErrLeaseLost
	}
	return nil
}

func (w *Worker) retryDelay(attempt int32, override time.Duration) time.Duration {
	if override > 0 {
		if override > w.cfg.BackoffMax {
			return w.cfg.BackoffMax
		}
		return override
	}
	if attempt < 1 {
		attempt = 1
	}
	delay := w.cfg.BackoffBase
	for i := int32(1); i < attempt && delay < w.cfg.BackoffMax; i++ {
		if delay > w.cfg.BackoffMax/2 {
			delay = w.cfg.BackoffMax
			break
		}
		delay *= 2
	}
	if delay > w.cfg.BackoffMax {
		delay = w.cfg.BackoffMax
	}
	if w.cfg.Jitter == 0 {
		return delay
	}
	w.randMu.Lock()
	factor := 1 + ((w.cfg.Rand.Float64()*2)-1)*w.cfg.Jitter
	w.randMu.Unlock()
	withJitter := time.Duration(float64(delay) * factor)
	if withJitter < 0 {
		return 0
	}
	if withJitter > w.cfg.BackoffMax {
		return w.cfg.BackoffMax
	}
	return withJitter
}

func (w *Worker) Run(ctx context.Context) error {
	if ctx == nil {
		ctx = context.Background()
	}
	if w.store == nil {
		return errors.New("job store is required")
	}
	semaphore := make(chan struct{}, w.cfg.Concurrency)

	for {
		if ctx.Err() != nil {
			w.handlersWG.Wait()
			return ctx.Err()
		}

		available := cap(semaphore) - len(semaphore)
		if available > 0 {
			claimed, err := w.store.ClaimDurableJobsByKinds(ctx, w.cfg.WorkerID, w.cfg.Kinds, available, w.cfg.LeaseDuration)
			if err != nil {
				if ctx.Err() != nil {
					w.handlersWG.Wait()
					return ctx.Err()
				}
				w.cfg.Logger.Warn("durable job claim failed", "worker", w.cfg.WorkerID, "err", safeError(err))
			} else {
				for _, job := range claimed {
					select {
					case semaphore <- struct{}{}:
					case <-ctx.Done():
						_ = w.releaseUnowned(context.Background(), job)
						continue
					}
					w.handlersWG.Add(1)
					go func(job Job) {
						defer w.handlersWG.Done()
						defer func() { <-semaphore }()
						if err := w.Process(ctx, job); err != nil && !errors.Is(err, ErrLeaseLost) && ctx.Err() == nil {
							w.cfg.Logger.Warn("durable job processing failed", "worker", w.cfg.WorkerID, "job_id", job.ID, "kind", job.Kind, "err", safeError(err))
						}
					}(job)
				}
			}
		}

		timer := time.NewTimer(w.cfg.PollInterval)
		select {
		case <-ctx.Done():
			if !timer.Stop() {
				<-timer.C
			}
			w.handlersWG.Wait()
			return ctx.Err()
		case <-timer.C:
		}
	}
}

func (w *Worker) releaseUnowned(ctx context.Context, job Job) error {
	if job.LeaseOwner == nil || job.LeaseToken == uuid.Nil {
		return nil
	}
	cleanupCtx, cleanupCancel := leaseCleanupContext(ctx)
	defer cleanupCancel()
	ok, err := w.store.ReleaseDurableJobLease(cleanupCtx, job.ID, *job.LeaseOwner, job.LeaseToken, w.cfg.Clock())
	if err == nil && !ok {
		return ErrLeaseLost
	}
	return err
}

func (w *Worker) Start(ctx context.Context) {
	if ctx == nil {
		ctx = context.Background()
	}
	w.mu.Lock()
	if w.started {
		w.mu.Unlock()
		return
	}
	w.started = true
	w.done = make(chan struct{})
	workerCtx, cancel := context.WithCancel(ctx)
	w.cancel = cancel
	done := w.done
	w.mu.Unlock()
	go func() {
		err := w.Run(workerCtx)
		w.mu.Lock()
		w.runErr = err
		close(done)
		w.mu.Unlock()
	}()
}

func (w *Worker) Shutdown(ctx context.Context) error {
	if ctx == nil {
		ctx = context.Background()
	}
	w.mu.RLock()
	cancel := w.cancel
	done := w.done
	started := w.started
	w.mu.RUnlock()
	if !started || cancel == nil || done == nil {
		return nil
	}
	cancel()
	select {
	case <-done:
		w.mu.RLock()
		err := w.runErr
		w.mu.RUnlock()
		if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
			return nil
		}
		return err
	case <-ctx.Done():
		return ctx.Err()
	}
}

func safeError(err error) string {
	if err == nil {
		return ""
	}
	value := strings.ToLower(strings.Join(strings.Fields(err.Error()), " "))
	switch {
	case strings.Contains(value, "deadline"), strings.Contains(value, "timeout"):
		return "timeout"
	case strings.Contains(value, "deadlock"), strings.Contains(value, "serialization"):
		return "database_conflict"
	case strings.Contains(value, "connection"), strings.Contains(value, "unavailable"), strings.Contains(value, "temporary"), strings.Contains(value, "try again"):
		return "transient"
	case strings.Contains(value, "invalid"):
		return "invalid_request"
	default:
		return "worker_error"
	}
}
