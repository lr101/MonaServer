package db

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"

	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

// AdminRuntimeAccount is the non-secret account projection used by the
// browser-admin read and audience adapters. All records are selected through
// bounded PostgreSQL queries below.
type AdminRuntimeAccount struct {
	ID                    uuid.UUID
	Username              string
	Email                 *string
	EmailConfirmed        bool
	AccountActivated      bool
	CreatedAt             time.Time
	SecurityState         string
	AuthGeneration        int64
	PasswordDisabled      bool
	PasswordResetRequired bool
	CompromisedAt         *time.Time
	IsAdmin               bool
	GeneralEmailEnabled   bool
	PushEnabled           bool
	DeviceCount           int32
}

type AdminRuntimeAccountQuery struct {
	AfterID        *uuid.UUID
	SelectedIDs    []uuid.UUID
	Search         string
	Username       string
	Email          string
	IDText         string
	SecurityState  string
	SecurityStates []string
	VerifiedEmail  *bool
	CreatedAfter   *time.Time
	CreatedBefore  *time.Time
	IncludeAdmins  bool
	Offset         int
	Limit          int
}

func adminRuntimeAccountFromRow(row dbgen.ListAdminRuntimeAccountsRow) AdminRuntimeAccount {
	return AdminRuntimeAccount{
		ID:                    goUUID(row.ID),
		Username:              textFromPG(row.Username),
		Email:                 textPtrFromPG(row.Email),
		EmailConfirmed:        row.EmailConfirmed,
		AccountActivated:      row.AccountActivated,
		CreatedAt:             timeFromPG(row.CreationDate),
		SecurityState:         row.SecurityState,
		AuthGeneration:        row.AuthGeneration,
		PasswordDisabled:      row.PasswordDisabled,
		PasswordResetRequired: row.PasswordResetRequired,
		CompromisedAt:         timePtrFromPG(row.CompromisedAt),
		IsAdmin:               row.IsAdmin,
		GeneralEmailEnabled:   row.GeneralEmailEnabled,
		PushEnabled:           row.PushEnabled,
		DeviceCount:           row.DeviceCount,
	}
}

func adminRuntimeAccountParams(query AdminRuntimeAccountQuery) (dbgen.ListAdminRuntimeAccountsParams, error) {
	if query.Limit <= 0 || query.Offset < 0 {
		return dbgen.ListAdminRuntimeAccountsParams{}, ErrInvalidJob
	}
	selected := make([]pgtype.UUID, 0, len(query.SelectedIDs))
	for _, id := range query.SelectedIDs {
		if id == uuid.Nil {
			return dbgen.ListAdminRuntimeAccountsParams{}, ErrInvalidJob
		}
		selected = append(selected, pgUUID(id))
	}
	return dbgen.ListAdminRuntimeAccountsParams{
		AfterID:        pgUUIDPtr(query.AfterID),
		SelectedIds:    selected,
		Search:         query.Search,
		Username:       query.Username,
		Email:          query.Email,
		IDText:         query.IDText,
		SecurityState:  query.SecurityState,
		SecurityStates: append([]string(nil), query.SecurityStates...),
		VerifiedEmail:  pgBool(query.VerifiedEmail),
		CreatedAfter:   pgTZ(query.CreatedAfter),
		CreatedBefore:  pgTZ(query.CreatedBefore),
		IncludeAdmins:  query.IncludeAdmins,
		PageOffset:     int32(query.Offset),
		PageLimit:      int32(query.Limit),
	}, nil
}

func (q *Queries) ListAdminRuntimeAccounts(ctx context.Context, query AdminRuntimeAccountQuery) ([]AdminRuntimeAccount, error) {
	params, err := adminRuntimeAccountParams(query)
	if err != nil {
		return nil, err
	}
	rows, err := q.g.ListAdminRuntimeAccounts(ctx, params)
	if err != nil {
		return nil, err
	}
	items := make([]AdminRuntimeAccount, 0, len(rows))
	for _, row := range rows {
		items = append(items, adminRuntimeAccountFromRow(row))
	}
	return items, nil
}

func (q *Queries) GetAdminRuntimeAccount(ctx context.Context, id uuid.UUID) (*AdminRuntimeAccount, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	row, err := q.g.GetAdminRuntimeAccount(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	account := AdminRuntimeAccount{
		ID:                    goUUID(row.ID),
		Username:              textFromPG(row.Username),
		Email:                 textPtrFromPG(row.Email),
		EmailConfirmed:        row.EmailConfirmed,
		AccountActivated:      row.AccountActivated,
		CreatedAt:             timeFromPG(row.CreationDate),
		SecurityState:         row.SecurityState,
		AuthGeneration:        row.AuthGeneration,
		PasswordDisabled:      row.PasswordDisabled,
		PasswordResetRequired: row.PasswordResetRequired,
		CompromisedAt:         timePtrFromPG(row.CompromisedAt),
		IsAdmin:               row.IsAdmin,
		GeneralEmailEnabled:   row.GeneralEmailEnabled,
		PushEnabled:           row.PushEnabled,
		DeviceCount:           row.DeviceCount,
	}
	return &account, nil
}

type AdminRuntimeAuditQuery struct {
	AfterID         *uuid.UUID
	TargetAccountID *uuid.UUID
	Action          string
	Limit           int
}

func (q *Queries) ListAdminRuntimeAuditEvents(ctx context.Context, query AdminRuntimeAuditQuery) ([]AuditEvent, error) {
	if query.Limit <= 0 {
		return nil, ErrInvalidJob
	}
	rows, err := q.g.ListAdminRuntimeAuditEvents(ctx, dbgen.ListAdminRuntimeAuditEventsParams{AfterID: pgUUIDPtr(query.AfterID), TargetAccountID: pgUUIDPtr(query.TargetAccountID), ActionFilter: query.Action, PageLimit: int32(query.Limit)})
	if err != nil {
		return nil, err
	}
	items := make([]AuditEvent, 0, len(rows))
	for _, row := range rows {
		items = append(items, auditEventFromRow(row))
	}
	return items, nil
}

func pgBool(value *bool) pgtype.Bool {
	if value == nil {
		return pgtype.Bool{}
	}
	return pgtype.Bool{Bool: *value, Valid: true}
}
