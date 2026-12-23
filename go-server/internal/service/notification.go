package service

import (
	"context"
	"log/slog"
	"regexp"

	firebase "firebase.google.com/go/v4"
	"firebase.google.com/go/v4/messaging"
	"google.golang.org/api/option"

	"github.com/lrprojects/monaserver/internal/safelog"
)

type Notification struct {
	client  *messaging.Client
	enabled bool
}

func NewNotification(ctx context.Context, configPath string) *Notification {
	app, err := firebase.NewApp(ctx, nil, firebaseOptions(configPath)...)
	if err != nil {
		slog.Warn("firebase init failed; notifications disabled", safelog.Err(err))
		return &Notification{enabled: false}
	}
	c, err := app.Messaging(ctx)
	if err != nil {
		slog.Warn("firebase messaging init failed", safelog.Err(err))
		return &Notification{enabled: false}
	}
	return &Notification{client: c, enabled: true}
}

func firebaseOptions(configPath string) []option.ClientOption {
	if configPath == "" {
		return nil
	}
	return []option.ClientOption{option.WithAuthCredentialsFile(option.ServiceAccount, configPath)}
}

// External: a Firebase Installation ID is 22 URL-safe base64 characters and starts with the bits 0111.
var firebaseInstallationID = regexp.MustCompile(`^[c-f][A-Za-z0-9_-]{21}$`)

func deviceMessage(target string, notification *messaging.Notification) *messaging.Message {
	if firebaseInstallationID.MatchString(target) {
		return &messaging.Message{Fid: target, Notification: notification}
	}
	//lint:ignore SA1019 legacy registration tokens stay deliverable until their devices re-register with an FID.
	return &messaging.Message{Token: target, Notification: notification}
}

func (n *Notification) SendToToken(ctx context.Context, token, title, body string) error {
	if !n.enabled {
		return nil
	}
	_, err := n.client.Send(ctx, deviceMessage(token, &messaging.Notification{Title: title, Body: body}))
	return err
}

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
