package jobs

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
)

var (
	ErrInvalidEnqueueRequest = errors.New("invalid enqueue request")
	ErrInvalidPayload        = errors.New("invalid durable job payload")
	ErrIdempotencyConflict   = errors.New("idempotency key belongs to a different operation")
)

type EnqueueRequest struct {
	ID             uuid.UUID
	Kind           string
	IdempotencyKey string
	Payload        []byte
	Priority       int32
	AvailableAt    time.Time
	MaxAttempts    int32
}

type DurableJobEnqueuer interface {
	CreateDurableJob(context.Context, db.DurableJobParams) error
	GetDurableJob(context.Context, uuid.UUID) (*db.DurableJob, error)
}

type DurableJobIdempotencyLookup interface {
	GetDurableJobByIdempotencyKey(context.Context, string, string) (*db.DurableJob, error)
}

func DeterministicJobID(kind, idempotencyKey string) uuid.UUID {
	sum := sha256.Sum256([]byte(kind + "\x00" + idempotencyKey))
	var id uuid.UUID
	copy(id[:], sum[:16])
	id[6] = (id[6] & 0x0f) | 0x50
	id[8] = (id[8] & 0x3f) | 0x80
	return id
}

func EnqueueDurableJob(ctx context.Context, store DurableJobEnqueuer, request EnqueueRequest) (uuid.UUID, error) {
	if store == nil || strings.TrimSpace(request.Kind) == "" || strings.TrimSpace(request.IdempotencyKey) == "" {
		return uuid.Nil, ErrInvalidEnqueueRequest
	}
	request.Kind = strings.TrimSpace(request.Kind)
	request.IdempotencyKey = strings.TrimSpace(request.IdempotencyKey)
	explicitID := request.ID != uuid.Nil
	if request.ID == uuid.Nil {
		request.ID = DeterministicJobID(request.Kind, request.IdempotencyKey)
	}
	if request.AvailableAt.IsZero() {
		request.AvailableAt = time.Now()
	}
	if request.MaxAttempts <= 0 {
		request.MaxAttempts = 5
	}
	payload, err := normalizedJSON(request.Payload)
	if err != nil {
		return uuid.Nil, err
	}

	err = store.CreateDurableJob(ctx, db.DurableJobParams{
		ID:             request.ID,
		Kind:           request.Kind,
		IdempotencyKey: request.IdempotencyKey,
		Payload:        payload,
		Priority:       request.Priority,
		AvailableAt:    request.AvailableAt,
		MaxAttempts:    request.MaxAttempts,
	})
	if err != nil {
		return uuid.Nil, err
	}
	var existing *db.DurableJob
	if keyed, ok := store.(DurableJobIdempotencyLookup); ok {
		existing, err = keyed.GetDurableJobByIdempotencyKey(ctx, request.Kind, request.IdempotencyKey)
	} else {
		existing, err = store.GetDurableJob(ctx, request.ID)
	}
	if err != nil {
		return uuid.Nil, err
	}
	if existing == nil {
		if explicitID {
			return uuid.Nil, ErrIdempotencyConflict
		}
		return request.ID, nil
	}
	if existing.ID != request.ID || existing.Kind != request.Kind || existing.IdempotencyKey != request.IdempotencyKey ||
		!bytes.Equal(existing.Payload, payload) || existing.Priority != request.Priority ||
		existing.MaxAttempts != request.MaxAttempts {
		return uuid.Nil, ErrIdempotencyConflict
	}
	return existing.ID, nil
}

func normalizedJSON(payload []byte) ([]byte, error) {
	if len(bytes.TrimSpace(payload)) == 0 {
		return []byte(`{}`), nil
	}
	if !json.Valid(payload) {
		return nil, ErrInvalidPayload
	}
	return append([]byte(nil), payload...), nil
}
