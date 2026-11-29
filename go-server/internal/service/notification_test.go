package service

import (
	"testing"

	"firebase.google.com/go/v4/messaging"
)

func TestFirebaseOptionsUseApplicationDefaultCredentialsWithoutPath(t *testing.T) {
	if got := firebaseOptions(""); len(got) != 0 {
		t.Fatalf("empty config path produced %d explicit credential options, want ADC", len(got))
	}
	if got := firebaseOptions("service-account.json"); len(got) != 1 {
		t.Fatalf("credential path produced %d options, want 1", len(got))
	}
}

func TestDeviceMessageAddressesInstallationIDsAndLegacyTokens(t *testing.T) {
	notification := &messaging.Notification{Title: "title", Body: "body"}
	for _, tc := range []struct {
		name, target string
		fid          bool
	}{
		{name: "installation id", target: "cR4nDoMiNsTaLlAtIoN_-1", fid: true},
		{name: "legacy registration token", target: "dGVzdA:APA91bH-legacy-registration-token-value", fid: false},
		{name: "wrong fid prefix", target: "aR4nDoMiNsTaLlAtIoN_-1", fid: false},
		{name: "short value", target: "cShort", fid: false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := deviceMessage(tc.target, notification)
			if got.Notification != notification {
				t.Fatalf("notification not attached")
			}
			//lint:ignore SA1019 asserting the legacy fallback target.
			legacy := got.Token
			if tc.fid && (got.Fid != tc.target || legacy != "") {
				t.Fatalf("want Fid %q, got Fid %q Token %q", tc.target, got.Fid, legacy)
			}
			if !tc.fid && (legacy != tc.target || got.Fid != "") {
				t.Fatalf("want Token %q, got Fid %q Token %q", tc.target, got.Fid, legacy)
			}
		})
	}
}
