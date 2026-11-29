//go:build linux || darwin

package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// mobileTestCommandsAuth returns the auth of a temporary home (14.1).
func mobileTestCommandsAuth(t *testing.T) (mobileAuth, string) {
	t.Helper()
	home := t.TempDir()
	return mobileAuthFor(home), home
}

// mobileTestCommandsDevicesFile is the devices.json of a test home (3.2).
func mobileTestCommandsDevicesFile(home string) string {
	return filepath.Join(home, ".local", "state", "unreal-agent-mobile", "devices.json")
}

// mobileTestCommandsSeedDevices stores devices in a test home (3.2).
func mobileTestCommandsSeedDevices(t *testing.T, auth mobileAuth, devices ...mobileDevice) {
	t.Helper()
	err := auth.mobileUpdateState(func(state *mobileState) error {
		state.Devices = append(state.Devices, devices...)
		return nil
	})
	if err != nil {
		t.Fatalf("seeding devices: %v", err)
	}
}

// TestMobileCommandsPair checks the four lines of mobile pair and the waiting
// code it writes (6.1).
func TestMobileCommandsPair(t *testing.T) {
	auth, _ := mobileTestCommandsAuth(t)
	now := time.Date(2026, 11, 25, 21, 37, 12, 0, time.Local)
	auth.now = func() time.Time { return now }
	auth.rand = bytes.NewReader([]byte{1, 2, 3, 4, 5})
	var output strings.Builder
	if err := mobileRunPair(auth, &output); err != nil {
		t.Fatalf("mobileRunPair: %v", err)
	}
	want := "ペアリングコード: 0410-6105\n" +
		"期限: 21:47 まで（10分）\n" +
		"iPhone のアプリに、接続先の URL とこのコードを入れてください。\n" +
		"URL は、Tailscale を動かしている側で tailscale serve status を実行すると出る https の URL です。\n"
	if output.String() != want {
		t.Fatalf("mobileRunPair output = %q, want %q", output.String(), want)
	}
	if strings.Contains(output.String(), "://") {
		t.Fatalf("mobileRunPair printed a URL: %q", output.String())
	}
	state, err := auth.mobileReadState()
	if err != nil {
		t.Fatalf("reading state: %v", err)
	}
	if state.Pairing == nil {
		t.Fatal("mobileRunPair wrote no pairing")
	}
	if got, want := state.Pairing.CodeHash, mobilePairHash("04106105"); got != want {
		t.Fatalf("pairing CodeHash = %q, want %q", got, want)
	}
	if got, want := state.Pairing.ExpiresAt, now.Add(10*time.Minute); !got.Equal(want) {
		t.Fatalf("pairing ExpiresAt = %v, want %v", got, want)
	}
	if len(state.Devices) != 0 {
		t.Fatalf("mobileRunPair changed devices: %v", state.Devices)
	}
}

// TestMobileCommandsDevices checks the lines of mobile devices: oldest pairing
// first, the ID, the safe name and the local time, with no token or hash (T10).
func TestMobileCommandsDevices(t *testing.T) {
	t.Run("oldest first", func(t *testing.T) {
		auth, _ := mobileTestCommandsAuth(t)
		token := "mobile-test-token-3f9a"
		devices := []mobileDevice{
			{ID: "7b0d5e91", Name: "iPad mini", TokenHash: mobileTokenHash("mobile-test-token-7b0d"),
				PairedAt: time.Date(2026, 11, 26, 8, 2, 0, 0, time.Local)},
			{ID: "9c2e4a10", Name: "\x07iPhone\x1b[31m", TokenHash: mobileTokenHash("mobile-test-token-9c2e"),
				PairedAt: time.Date(2026, 11, 26, 9, 15, 0, 0, time.Local)},
			{ID: "3f9a1c2e", Name: "iPhone", TokenHash: mobileTokenHash(token),
				PairedAt: time.Date(2026, 11, 25, 21, 40, 0, 0, time.Local)},
		}
		mobileTestCommandsSeedDevices(t, auth, devices...)
		var output strings.Builder
		if err := mobileRunDevices(auth, &output); err != nil {
			t.Fatalf("mobileRunDevices: %v", err)
		}
		want := "3f9a1c2e  iPhone      2026-11-25 21:40\n" +
			"7b0d5e91  iPad mini   2026-11-26 08:02\n" +
			"9c2e4a10  iPhone[31m  2026-11-26 09:15\n"
		if output.String() != want {
			t.Fatalf("mobileRunDevices output = %q, want %q", output.String(), want)
		}
		if strings.Contains(output.String(), token) {
			t.Fatalf("mobileRunDevices printed a token: %q", output.String())
		}
		for _, device := range devices {
			if strings.Contains(output.String(), device.TokenHash) {
				t.Fatalf("mobileRunDevices printed a token hash: %q", output.String())
			}
		}
		if strings.ContainsAny(output.String(), "\x07\x1b") {
			t.Fatalf("mobileRunDevices printed a control character: %q", output.String())
		}
		if !strings.Contains(output.String(), "iPhone[31m") {
			t.Fatalf("mobileRunDevices lost the safe name: %q", output.String())
		}
	})

	t.Run("no devices", func(t *testing.T) {
		auth, _ := mobileTestCommandsAuth(t)
		var output strings.Builder
		if err := mobileRunDevices(auth, &output); err != nil {
			t.Fatalf("mobileRunDevices: %v", err)
		}
		if want := "ペアリングした端末はありません\n"; output.String() != want {
			t.Fatalf("mobileRunDevices output = %q, want %q", output.String(), want)
		}
	})
}

// TestMobileCommandsRevoke checks the two lines of mobile revoke and the state
// it leaves (6.3, T11).
func TestMobileCommandsRevoke(t *testing.T) {
	t.Run("removes the device", func(t *testing.T) {
		auth, home := mobileTestCommandsAuth(t)
		revoked := mobileDevice{ID: "3f9a1c2e", Name: "iPhone",
			TokenHash: mobileTokenHash("mobile-test-token-3f9a"),
			PairedAt:  time.Date(2026, 11, 25, 21, 40, 0, 0, time.Local)}
		kept := mobileDevice{ID: "7b0d5e91", Name: "iPad mini",
			TokenHash: mobileTokenHash("mobile-test-token-7b0d"),
			PairedAt:  time.Date(2026, 11, 26, 8, 2, 0, 0, time.Local)}
		mobileTestCommandsSeedDevices(t, auth, kept, revoked)
		var output strings.Builder
		if err := mobileRunRevoke(auth, revoked.ID, &output); err != nil {
			t.Fatalf("mobileRunRevoke: %v", err)
		}
		want := "3f9a1c2e（iPhone）を無効にしました。\n" +
			"開いているストリームは切れません。すぐに切るには、ブリッジを起動し直してください。\n"
		if output.String() != want {
			t.Fatalf("mobileRunRevoke output = %q, want %q", output.String(), want)
		}
		if strings.Contains(output.String(), revoked.TokenHash) {
			t.Fatalf("mobileRunRevoke printed a token hash: %q", output.String())
		}
		state, err := auth.mobileReadState()
		if err != nil {
			t.Fatalf("reading state: %v", err)
		}
		if len(state.Devices) != 1 || state.Devices[0].ID != kept.ID {
			t.Fatalf("devices after revoke = %v, want only %s", state.Devices, kept.ID)
		}
		data, err := os.ReadFile(mobileTestCommandsDevicesFile(home))
		if err != nil {
			t.Fatalf("reading devices.json: %v", err)
		}
		if strings.Contains(string(data), revoked.ID) {
			t.Fatalf("devices.json still holds the revoked device: %s", data)
		}
		if strings.Contains(string(data), revoked.TokenHash) {
			t.Fatalf("devices.json still holds the revoked token hash: %s", data)
		}
		if !strings.Contains(string(data), kept.ID) {
			t.Fatalf("devices.json lost the kept device: %s", data)
		}
	})

	t.Run("control characters in the name", func(t *testing.T) {
		auth, _ := mobileTestCommandsAuth(t)
		device := mobileDevice{ID: "9c2e4a10", Name: "\x07iPad\x1b[2m",
			TokenHash: mobileTokenHash("mobile-test-token-9c2e"),
			PairedAt:  time.Date(2026, 11, 26, 9, 15, 0, 0, time.Local)}
		mobileTestCommandsSeedDevices(t, auth, device)
		var output strings.Builder
		if err := mobileRunRevoke(auth, device.ID, &output); err != nil {
			t.Fatalf("mobileRunRevoke: %v", err)
		}
		want := "9c2e4a10（iPad[2m）を無効にしました。\n" +
			"開いているストリームは切れません。すぐに切るには、ブリッジを起動し直してください。\n"
		if output.String() != want {
			t.Fatalf("mobileRunRevoke output = %q, want %q", output.String(), want)
		}
		if strings.ContainsAny(output.String(), "\x07\x1b") {
			t.Fatalf("mobileRunRevoke printed a control character: %q", output.String())
		}
	})

	t.Run("unknown ID", func(t *testing.T) {
		auth, home := mobileTestCommandsAuth(t)
		kept := mobileDevice{ID: "7b0d5e91", Name: "iPad mini",
			TokenHash: mobileTokenHash("mobile-test-token-7b0d"),
			PairedAt:  time.Date(2026, 11, 26, 8, 2, 0, 0, time.Local)}
		mobileTestCommandsSeedDevices(t, auth, kept)
		path := mobileTestCommandsDevicesFile(home)
		before, err := os.ReadFile(path)
		if err != nil {
			t.Fatalf("reading devices.json: %v", err)
		}
		var output strings.Builder
		err = mobileRunRevoke(auth, "00000000", &output)
		if err == nil {
			t.Fatal("mobileRunRevoke accepted an unknown ID")
		}
		if want := "端末 00000000 はありません。unreal-agent mobile devices で ID を確かめてください"; err.Error() != want {
			t.Fatalf("mobileRunRevoke error = %q, want %q", err.Error(), want)
		}
		if output.Len() != 0 {
			t.Fatalf("mobileRunRevoke printed %q for an unknown ID", output.String())
		}
		after, err := os.ReadFile(path)
		if err != nil {
			t.Fatalf("reading devices.json: %v", err)
		}
		if !bytes.Equal(before, after) {
			t.Fatalf("devices.json changed: %s, want %s", after, before)
		}
		state, err := auth.mobileReadState()
		if err != nil {
			t.Fatalf("reading state: %v", err)
		}
		if len(state.Devices) != 1 || state.Devices[0].ID != kept.ID {
			t.Fatalf("devices after an unknown revoke = %v, want only %s", state.Devices, kept.ID)
		}
	})
}
