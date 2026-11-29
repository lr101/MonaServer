package service

import (
	"context"
	"log/slog"
	"regexp"

	firebase "firebase.google.com/go/v4"
	"firebase.google.com/go/v4/messaging"
	"google.golang.org/api/option"
)

// Notification wraps Firebase Cloud Messaging. If explicit credentials are not
// configured, Firebase uses Application Default Credentials.
type Notification struct {
	client  *messaging.Client
	enabled bool
}

func NewNotification(ctx context.Context, configPath string) *Notification {
	app, err := firebase.NewApp(ctx, nil, firebaseOptions(configPath)...)
	if err != nil {
		slog.Warn("firebase init failed; notifications disabled", "err", err)
		return &Notification{enabled: false}
	}
	c, err := app.Messaging(ctx)
	if err != nil {
		slog.Warn("firebase messaging init failed", "err", err)
		return &Notification{enabled: false}
	}
	return &Notification{client: c, enabled: true}
}

func firebaseOptions(configPath string) []option.ClientOption {
	if configPath == "" {
		return nil
	}
	// The configured file is the Firebase Admin service-account key.
	return []option.ClientOption{option.WithAuthCredentialsFile(option.ServiceAccount, configPath)}
}

// firebaseInstallationID matches a Firebase Installation ID: 22 URL-safe
// base64 characters whose first character encodes the 0111 FID prefix.
var firebaseInstallationID = regexp.MustCompile(`^[c-f][A-Za-z0-9_-]{21}$`)

// deviceMessage addresses one app instance. Current clients register a
// Firebase Installation ID; rows written by older clients still hold an FCM
// registration token until that device registers again.
func deviceMessage(target string, notification *messaging.Notification) *messaging.Message {
	if firebaseInstallationID.MatchString(target) {
		return &messaging.Message{Fid: target, Notification: notification}
	}
	//lint:ignore SA1019 legacy registration tokens stay deliverable until their devices re-register with an FID.
	return &messaging.Message{Token: target, Notification: notification}
}

// SendToToken sends a push to a single device (installation ID or legacy token).
func (n *Notification) SendToToken(ctx context.Context, token, title, body string) error {
	if !n.enabled {
		return nil
	}
	_, err := n.client.Send(ctx, deviceMessage(token, &messaging.Notification{Title: title, Body: body}))
	return err
}

// SendToTopic sends a push to all subscribers of a topic (used by AdminController).
func (n *Notification) SendToTopic(ctx context.Context, topic, title, body string) error {
	if !n.enabled {
		return nil
	}
	_, err := n.client.Send(ctx, &messaging.Message{
		Topic:        topic,
		Notification: &messaging.Notification{Title: title, Body: body},
	})
	return err
}
