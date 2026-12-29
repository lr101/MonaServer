package safelog

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"testing"

	"github.com/aws/smithy-go"
	smithyhttp "github.com/aws/smithy-go/transport/http"
	"github.com/jackc/pgx/v5/pgconn"
)

const secret = "synthetic-secret"

func TestErrKeepsTheDiagnosisAndDropsTheText(t *testing.T) {
	missingColumn := &pgconn.PgError{Code: "42703", Message: secret, Detail: secret, Where: secret}
	storage := &smithy.OperationError{ServiceID: "S3", OperationName: "GetObject", Err: &smithyhttp.ResponseError{
		Response: &smithyhttp.Response{Response: &http.Response{StatusCode: http.StatusForbidden}},
		Err:      errors.New(secret),
	}}
	requestURL := "https://storage.example/photo?X-Amz-Signature=" + secret
	for _, test := range []struct {
		name string
		err  error
		want map[string]any
	}{
		{"missing column", fmt.Errorf("load %s: %w", secret, missingColumn),
			map[string]any{"category": "database", "sqlstate": "42703", "types": []any{"*fmt.wrapError", "*pgconn.PgError"}}},
		{"joined", errors.Join(errors.New(secret), missingColumn),
			map[string]any{"category": "database", "sqlstate": "42703", "types": []any{"*errors.joinError", "*errors.errorString", "*pgconn.PgError"}}},
		{"canceled", fmt.Errorf("%s: %w", secret, context.Canceled),
			map[string]any{"category": "canceled", "types": []any{"*fmt.wrapError", "*errors.errorString"}}},
		{"deadline", &url.Error{Op: "Get", URL: requestURL, Err: context.DeadlineExceeded},
			map[string]any{"category": "timeout", "types": []any{"*url.Error", "context.deadlineExceededError"}}},
		{"storage", storage,
			map[string]any{"category": "storage", "http_status": float64(403), "types": []any{"*smithy.OperationError", "*http.ResponseError", "*errors.errorString"}}},
		{"storage without a response", &smithy.OperationError{Err: &smithyhttp.ResponseError{Err: errors.New(secret)}},
			map[string]any{"category": "storage", "types": []any{"*smithy.OperationError", "*http.ResponseError", "*errors.errorString"}}},
		{"network", &url.Error{Op: "Get", URL: requestURL, Err: &net.DNSError{Name: secret}},
			map[string]any{"category": "network", "types": []any{"*url.Error", "*net.DNSError"}}},
		{"own message", fmt.Errorf("%s: %w", secret, Message("RUSTFS_ENDPOINT must be set")),
			map[string]any{"category": "other", "message": "RUSTFS_ENDPOINT must be set", "types": []any{"*fmt.wrapError", "safelog.Message"}}},
		{"unknown", errors.New(secret),
			map[string]any{"category": "other", "types": []any{"*errors.errorString"}}},
		{"missing", nil,
			map[string]any{"category": "other", "types": []any{}}},
	} {
		t.Run(test.name, func(t *testing.T) {
			var output bytes.Buffer
			slog.New(slog.NewJSONHandler(&output, nil)).Error("failed", Err(test.err))
			if strings.Contains(output.String(), secret) {
				t.Fatalf("log contains the error text: %s", &output)
			}
			var entry map[string]any
			if err := json.Unmarshal(output.Bytes(), &entry); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(entry["err"], test.want) {
				t.Fatalf("err = %v, want %v", entry["err"], test.want)
			}
		})
	}
}
