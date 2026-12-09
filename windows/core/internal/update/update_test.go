// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package update

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The test key's seed is fixed, so the app's tests can check the same
// manifest (test/desktop_update_test.dart, testManifest).
var testSeed = bytes.Repeat([]byte{7}, ed25519.SeedSize)

func testKeys() (ed25519.PrivateKey, map[int]ed25519.PublicKey) {
	private := ed25519.NewKeyFromSeed(testSeed)
	return private, map[int]ed25519.PublicKey{9: private.Public().(ed25519.PublicKey)}
}

func writeFile(t *testing.T, dir, name string, data []byte) string {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

func signed(t *testing.T, platform, version string, data []byte) (Manifest, string) {
	t.Helper()
	private, _ := testKeys()
	path := writeFile(t, t.TempDir(), FileName(platform, version), data)
	m, err := Describe(platform, version, path)
	if err != nil {
		t.Fatal(err)
	}
	if err := Sign(&m, 9, private); err != nil {
		t.Fatal(err)
	}
	return m, path
}

func TestSignedManifestVerifies(t *testing.T) {
	_, keys := testKeys()
	m, _ := signed(t, Windows, "2.6.0", []byte("MZ installer"))
	if err := Verify(m, keys); err != nil {
		t.Fatalf("Verify: %v", err)
	}
	sum := sha256.Sum256([]byte("MZ installer"))
	if m.SHA256 != hex.EncodeToString(sum[:]) || m.Size != 12 || m.File != "FortivaVPN-2.6.0-windows-setup.exe" {
		t.Fatalf("Describe: %+v", m)
	}
}

func TestAnyChangedFieldFails(t *testing.T) {
	_, keys := testKeys()
	m, _ := signed(t, Windows, "2.6.0", []byte("MZ installer"))
	changes := map[string]func(*Manifest){
		"platform": func(m *Manifest) { m.Platform = MacOS; m.File = FileName(MacOS, m.Version) },
		"version":  func(m *Manifest) { m.Version = "2.6.1"; m.File = FileName(Windows, "2.6.1") },
		"size":     func(m *Manifest) { m.Size++ },
		"digest":   func(m *Manifest) { m.SHA256 = strings.Repeat("0", 64) },
		"key":      func(m *Manifest) { m.Key = 1 },
		"sig":      func(m *Manifest) { m.Ed25519 = "AAAA" + m.Ed25519[4:] },
	}
	for name, change := range changes {
		c := m
		change(&c)
		if err := Verify(c, keys); err == nil {
			t.Errorf("a changed %s still verifies", name)
		}
	}
}

func TestWrongKeyFails(t *testing.T) {
	m, _ := signed(t, Windows, "2.6.0", []byte("MZ installer"))
	other := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{8}, ed25519.SeedSize))
	if err := Verify(m, map[int]ed25519.PublicKey{9: other.Public().(ed25519.PublicKey)}); err == nil {
		t.Fatal("another key's check passed")
	}
	if err := Verify(m, PinnedKeys()); err == nil {
		t.Fatal("the production keys passed a test signature")
	}
}

func TestCheckRefusesMalformed(t *testing.T) {
	good := Manifest{Format: 1, Platform: Windows, Version: "2.6.0", File: "FortivaVPN-2.6.0-windows-setup.exe", Size: 10, SHA256: strings.Repeat("a", 64)}
	if err := good.Check(); err != nil {
		t.Fatalf("good: %v", err)
	}
	bad := []func(*Manifest){
		func(m *Manifest) { m.Format = 2 },
		func(m *Manifest) { m.Platform = "linux" },
		func(m *Manifest) { m.Version = "2.6" + "\n" },
		func(m *Manifest) { m.Version = "dev" },
		func(m *Manifest) { m.File = "..\\Fortiva.exe" },
		func(m *Manifest) { m.File = "FortivaVPN-2.6.0-macos.dmg" },
		func(m *Manifest) { m.Size = 0 },
		func(m *Manifest) { m.Size = MaxSize + 1 },
		func(m *Manifest) { m.SHA256 = strings.Repeat("A", 64) },
	}
	for i, change := range bad {
		m := good
		change(&m)
		if err := m.Check(); err == nil {
			t.Errorf("case %d passed: %+v", i, m)
		}
	}
}

func TestNewer(t *testing.T) {
	cases := []struct {
		a, b string
		want bool
	}{
		{"2.6.0", "2.5.0", true},
		{"2.10.0", "2.9.9", true},
		{"2.5.0", "2.5.0", false},
		{"2.5", "2.5.0", false},
		{"2.6.0.999", "2.6.0", true},
		{"2.4.9", "2.5.0", false},
		{"2.6.0", "2.5.0+85", true},
	}
	for _, c := range cases {
		got, err := Newer(c.a, c.b)
		if err != nil || got != c.want {
			t.Errorf("Newer(%q, %q) = %v, %v; want %v", c.a, c.b, got, err, c.want)
		}
	}
	if _, err := Newer("2.6.0", "dev"); err == nil {
		t.Error("a build without a version took an update")
	}
}

func TestCopyChecked(t *testing.T) {
	m, path := signed(t, Windows, "2.6.0", []byte("MZ installer"))
	dir := t.TempDir()
	dst := filepath.Join(dir, m.File)
	if err := CopyChecked(path, dst, m); err != nil {
		t.Fatalf("CopyChecked: %v", err)
	}
	if got, _ := os.ReadFile(dst); string(got) != "MZ installer" {
		t.Fatalf("copy holds %q", got)
	}

	for name, data := range map[string][]byte{
		"changed": []byte("MZ installeR"),
		"longer":  []byte("MZ installer and more"),
		"shorter": []byte("MZ"),
	} {
		src := writeFile(t, t.TempDir(), m.File, data)
		dst := filepath.Join(dir, name)
		if err := CopyChecked(src, dst, m); err == nil {
			t.Errorf("%s file passed", name)
		}
		if _, err := os.Stat(dst); !os.IsNotExist(err) {
			t.Errorf("%s file's copy was left behind", name)
		}
	}
}

func TestParseKeepsUnknownFieldsOut(t *testing.T) {
	m, err := Parse([]byte(`{"format":1,"platform":"windows","version":"2.6.0","file":"FortivaVPN-2.6.0-windows-setup.exe","size":1,"sha256":"` + strings.Repeat("a", 64) + `","key":1,"ed25519":"x","mldsa65":"later"}`))
	if err != nil || m.Version != "2.6.0" {
		t.Fatalf("Parse: %+v, %v", m, err)
	}
	if _, err := Parse([]byte("not json")); err == nil {
		t.Fatal("Parse took text")
	}
}

func TestPinnedKeysHasKeyOne(t *testing.T) {
	if len(PinnedKeys()[1]) != ed25519.PublicKeySize {
		t.Fatal("key 1 cannot be read")
	}
}

// The app's tests check the same manifest with the same key
// (test/fixtures/desktop_update), so the Go and Dart messages cannot drift
// apart. UPDATE_FIXTURE=write go test ./internal/update writes it again.
const fixtureDir = "../../../../test/fixtures/desktop_update"

func TestAppFixture(t *testing.T) {
	_, keys := testKeys()
	data := []byte("MZ installer")
	manifestPath := filepath.Join(fixtureDir, "manifest.json")
	if os.Getenv("UPDATE_FIXTURE") == "write" {
		m, _ := signed(t, Windows, "2.6.0", data)
		out, _ := json.MarshalIndent(m, "", "  ")
		if err := os.MkdirAll(fixtureDir, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(manifestPath, append(out, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(fixtureDir, m.File), data, 0o644); err != nil {
			t.Fatal(err)
		}
		pub := keys[9]
		if err := os.WriteFile(filepath.Join(fixtureDir, "public_key.txt"), []byte(base64.StdEncoding.EncodeToString(pub)+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	text, err := os.ReadFile(manifestPath)
	if err != nil {
		t.Fatal(err)
	}
	m, err := Parse(text)
	if err != nil {
		t.Fatal(err)
	}
	if err := Verify(m, keys); err != nil {
		t.Fatalf("the fixture does not verify: %v", err)
	}
	if err := CopyChecked(filepath.Join(fixtureDir, m.File), filepath.Join(t.TempDir(), m.File), m); err != nil {
		t.Fatalf("the fixture's file: %v", err)
	}
}
