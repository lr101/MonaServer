package safelog

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"runtime"

	"github.com/aws/smithy-go"
	smithyhttp "github.com/aws/smithy-go/transport/http"
	"github.com/go-chi/chi/v5"
	chimw "github.com/go-chi/chi/v5/middleware"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	unmatchedRoute = "unmatched"
	maxErrorTypes  = 16
	maxPanicFrames = 32
)

type Message string

func (m Message) Error() string { return string(m) }

func Err(err error) slog.Attr {
	attrs := []any{
		slog.String("category", category(err)),
		slog.Any("types", errorTypes(err)),
	}
	var message Message
	if errors.As(err, &message) {
		attrs = append(attrs, slog.String("message", string(message)))
	}
	var database *pgconn.PgError
	if errors.As(err, &database) {
		attrs = append(attrs, slog.String("sqlstate", database.Code))
	}
	var storage *smithyhttp.ResponseError
	if errors.As(err, &storage) && storage.Response != nil && storage.Response.Response != nil {
		attrs = append(attrs, slog.Int("http_status", storage.HTTPStatusCode()))
	}
	return slog.Group("err", attrs...)
}

func Request(ctx context.Context) slog.Attr {
	operation := unmatchedRoute
	if route := chi.RouteContext(ctx); route != nil && route.RoutePattern() != "" {
		operation = route.RouteMethod + " " + route.RoutePattern()
	}
	return slog.Attr{Value: slog.GroupValue(
		slog.String("operation", operation),
		slog.String("request_id", chimw.GetReqID(ctx)),
	)}
}

func RequestID(next http.Handler) http.Handler {
	assign := chimw.RequestID(next)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Header.Del(chimw.RequestIDHeader)
		assign.ServeHTTP(w, r)
	})
}

func Panic(recovered any) slog.Attr {
	programCounters := make([]uintptr, maxPanicFrames)
	frames := runtime.CallersFrames(programCounters[:runtime.Callers(3, programCounters)])
	stack := make([]string, 0, maxPanicFrames)
	for {
		frame, more := frames.Next()
		stack = append(stack, fmt.Sprintf("%s:%d", frame.Function, frame.Line))
		if !more {
			break
		}
	}
	attrs := []any{slog.String("type", fmt.Sprintf("%T", recovered)), slog.Any("stack", stack)}
	if err, ok := recovered.(error); ok {
		attrs = append(attrs, Err(err))
	}
	return slog.Group("panic", attrs...)
}

func category(err error) string {
	var (
		timeout    interface{ Timeout() bool }
		database   *pgconn.PgError
		connection *pgconn.ConnectError
		storage    *smithy.OperationError
		network    net.Error
	)
	switch {
	case errors.Is(err, context.Canceled):
		return "canceled"
	case errors.Is(err, context.DeadlineExceeded), errors.As(err, &timeout) && timeout.Timeout():
		return "timeout"
	case errors.As(err, &database), errors.As(err, &connection):
		return "database"
	case errors.As(err, &storage):
		return "storage"
	case errors.As(err, &network):
		return "network"
	default:
		return "other"
	}
}

func errorTypes(err error) []string {
	types := make([]string, 0, maxErrorTypes)
	pending := []error{err}
	for len(pending) > 0 && len(types) < maxErrorTypes {
		current := pending[0]
		pending = pending[1:]
		if current == nil {
			continue
		}
		types = append(types, fmt.Sprintf("%T", current))
		switch wrapper := current.(type) {
		case interface{ Unwrap() error }:
			pending = append(pending, wrapper.Unwrap())
		case interface{ Unwrap() []error }:
			pending = append(pending, wrapper.Unwrap()...)
		}
	}
	return types
}
