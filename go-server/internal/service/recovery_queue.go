package service

import (
	"context"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
)

type RecoveryReason string

const (
	RecoveryReasonCompromise RecoveryReason = "compromise"
)

type RecoveryEnqueueRequest struct {
	AccountID      uuid.UUID
	ActorID        *uuid.UUID
	AuthGeneration int64
	Reason         RecoveryReason
	VerifiedEmail  *string
}

type RecoveryEnqueueStatus string

const (
	RecoveryEnqueueQueued                 RecoveryEnqueueStatus = "queued"
	RecoveryEnqueueManualRecoveryRequired RecoveryEnqueueStatus = "manual_recovery_required"
)

type RecoveryEnqueueResult struct {
	AttemptID *uuid.UUID
	Status    RecoveryEnqueueStatus
}

type RecoveryEnqueuer interface {
	EnqueueRecovery(context.Context, *db.Queries, RecoveryEnqueueRequest) (RecoveryEnqueueResult, error)
}
