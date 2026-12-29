package handler

import (
	"errors"
	"net/http"

	genserver "github.com/lrprojects/monaserver/internal/gen/server"
)

func WriteV3Error(w http.ResponseWriter, status int, code, message string) {
	_ = genserver.EncodeJSONResponse(genserver.ApiErrorDto{
		Code:    code,
		Message: message,
	}, &status, w)
}

func V3ErrorHandler(w http.ResponseWriter, _ *http.Request, err error, result *genserver.ImplResponse) {
	var parsingErr *genserver.ParsingError
	var requiredErr *genserver.RequiredError
	if errors.As(err, &parsingErr) || errors.As(err, &requiredErr) {
		WriteV3Error(w, http.StatusBadRequest, "invalid_request", "request is invalid")
		return
	}

	status := http.StatusInternalServerError
	if result != nil {
		status = result.Code
	}
	if status == http.StatusUnprocessableEntity {
		status = http.StatusBadRequest
	}
	if status < http.StatusBadRequest || status > 599 {
		status = http.StatusInternalServerError
	}
	code, message := v3ErrorMetadata(status)
	WriteV3Error(w, status, code, message)
}

func v3ErrorMetadata(status int) (string, string) {
	switch status {
	case http.StatusBadRequest, http.StatusUnprocessableEntity:
		return "invalid_request", "request is invalid"
	case http.StatusUnauthorized:
		return "unauthorized", "authentication is required"
	case http.StatusForbidden:
		return "forbidden", "access is forbidden"
	case http.StatusNotFound:
		return "not_found", "resource was not found"
	case http.StatusGone:
		return "recipient_unavailable", "recipient is no longer eligible"
	case http.StatusConflict:
		return "conflict", "request conflicts with current state"
	case http.StatusTooManyRequests:
		return "rate_limited", "too many requests"
	case http.StatusServiceUnavailable:
		return "feature_unavailable", "this API is not available"
	default:
		return "internal_error", "internal server error"
	}
}

func UnavailableV3Middleware(_ http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		WriteV3Error(w, http.StatusServiceUnavailable, "feature_unavailable", "this API is not available")
	})
}
