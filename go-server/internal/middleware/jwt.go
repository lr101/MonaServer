package middleware

import (
	"context"
	"net/http"
	"strings"

	"github.com/google/uuid"
	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/token"
)

type UserLookup interface {
	GetUsername(ctx context.Context, id uuid.UUID) (string, error)
}

type SecurityLookup interface {
	UserLookup
	GetSecurityState(ctx context.Context, id uuid.UUID) (*PrincipalSecurityState, error)
	IsAdmin(ctx context.Context, id uuid.UUID) (bool, error)
}

type PrincipalAuth struct {
	State   PrincipalSecurityState
	IsAdmin bool
}

type PrincipalAuthLookup interface {
	GetPrincipalAuth(ctx context.Context, id uuid.UUID) (*PrincipalAuth, error)
}

func JWT(tok *token.Helper, lookup UserLookup) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			h := r.Header.Get("Authorization")
			if !strings.HasPrefix(h, "Bearer ") {
				apperrors.WriteJSONError(w, "missing bearer token", http.StatusUnauthorized)
				return
			}
			raw := strings.TrimSpace(strings.TrimPrefix(h, "Bearer "))
			claims, err := tok.ParseAccessTokenClaims(raw)
			if err != nil {
				apperrors.WriteJSONError(w, "invalid token", http.StatusUnauthorized)
				return
			}
			uid := claims.UserID
			if fast, ok := lookup.(PrincipalAuthLookup); ok {
				auth, err := fast.GetPrincipalAuth(r.Context(), uid)
				if err != nil || auth == nil || auth.State.IsDeleted {
					apperrors.WriteJSONError(w, "user not found", http.StatusUnauthorized)
					return
				}
				if !stateAllowsBearer(&auth.State, claims.GenerationPresent, claims.AuthGeneration) {
					apperrors.WriteJSONError(w, "invalid token", http.StatusUnauthorized)
					return
				}
				if auth.State.SignupPending {
					apperrors.WriteJSONError(w, "email is not confirmed", http.StatusForbidden)
					return
				}
				role := RoleUser
				if auth.IsAdmin {
					role = RoleAdmin
				}
				ctx := WithUser(r.Context(), uid, role)
				ctx = WithSecurityState(ctx, auth.State)
				next.ServeHTTP(w, r.WithContext(ctx))
				return
			}
			_, err = lookup.GetUsername(r.Context(), uid)
			if err != nil {
				apperrors.WriteJSONError(w, "user not found", http.StatusUnauthorized)
				return
			}
			role := RoleUser
			if security, ok := lookup.(SecurityLookup); ok {
				state, err := security.GetSecurityState(r.Context(), uid)
				if err != nil || state == nil || !stateAllowsBearer(state, claims.GenerationPresent, claims.AuthGeneration) {
					apperrors.WriteJSONError(w, "invalid token", http.StatusUnauthorized)
					return
				}
				if state.SignupPending {
					apperrors.WriteJSONError(w, "email is not confirmed", http.StatusForbidden)
					return
				}
				admin, err := security.IsAdmin(r.Context(), uid)
				if err != nil {
					apperrors.WriteJSONError(w, "invalid token", http.StatusUnauthorized)
					return
				}
				if admin {
					role = RoleAdmin
				}
				ctx := WithUser(r.Context(), uid, role)
				ctx = WithSecurityState(ctx, *state)
				next.ServeHTTP(w, r.WithContext(ctx))
				return
			}
			ctx := WithUser(r.Context(), uid, role)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}

func stateAllowsBearer(state *PrincipalSecurityState, generationPresent bool, generation int64) bool {
	if state == nil || state.IsDeleted || state.SecurityState != SecurityStateNormal || state.PasswordDisabled || state.PasswordResetRequired {
		return false
	}
	if generationPresent {
		return generation == state.AuthGeneration
	}
	return state.AuthGeneration == 0
}

func RequireRole(required string) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			role := Role(r.Context())
			if role == "" {
				apperrors.WriteJSONError(w, "unauthorized", http.StatusUnauthorized)
				return
			}
			if required == RoleAdmin && role != RoleAdmin {
				apperrors.WriteJSONError(w, "forbidden", http.StatusForbidden)
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
