// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Package update checks an update of the desktop app before anything runs
// it: the Windows installer, or the Mac disk image.
//
// A release's update is described by a manifest, the file's .sig next to it
// on the release page: which platform and version it is, the file's name,
// size and SHA-256, and an Ed25519 signature over all of that. Only the
// release workflow holds the private key (README, "Automatic updates on
// Windows and macOS"); the public keys are pinned here, in Keys, and in the
// app (lib/services/desktop_update.dart).
//
// The Windows service runs the installer as SYSTEM, and every signed-in user
// can call the service, so the service checks everything itself: the
// signature, that the version is newer than its own, and the file's size
// and digest, on a copy in a folder only administrators can write. The app
// checks the same before it asks, so a bad download is not handed over at
// all.
package update

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"regexp"
	"strconv"
	"strings"
)

// Context starts every signed message, so a signature made for anything
// else cannot pass as an update's.
const Context = "fortiva-update/1"

// Format is the manifest's own version.
const Format = 1

// MaxSize is the largest file an update may be. The installer was 33 MB at
// 1.6.14 and the disk image 64 MB at 2.4.2; the website takes 150 MB.
const MaxSize = 150 << 20

// The platforms an update is made for.
const (
	Windows = "windows"
	MacOS   = "macos"
)

// Suffixes is what follows the version in each platform's file name, as
// the release page and the website name them.
var Suffixes = map[string]string{
	Windows: "-windows-setup.exe",
	MacOS:   "-macos.dmg",
}

// Manifest describes one update. It is the JSON of the .sig file.
type Manifest struct {
	Format   int    `json:"format"`
	Platform string `json:"platform"`
	Version  string `json:"version"`
	File     string `json:"file"`
	Size     int64  `json:"size"`
	SHA256   string `json:"sha256"`
	// Key is the id of the key that signed it, in Keys.
	Key int `json:"key"`
	// Ed25519 is the signature over Message, in standard base64.
	Ed25519 string `json:"ed25519"`
}

var (
	versionRE = regexp.MustCompile(`^\d{1,4}(\.\d{1,4}){1,3}$`)
	digestRE  = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

// FileName is the name a platform's file has for a version.
func FileName(platform, version string) string {
	return "FortivaVPN-" + version + Suffixes[platform]
}

// Message is what the signature covers: every field but the signature, one
// per line, after Context.
func (m Manifest) Message() []byte {
	return []byte(fmt.Sprintf("%s\n%s\n%s\n%s\n%d\n%s\n%d\n",
		Context, m.Platform, m.Version, m.File, m.Size, m.SHA256, m.Key))
}

// Parse reads a manifest. Fields it does not know are left alone, so a
// later manifest can carry more, such as a second signature.
func Parse(data []byte) (Manifest, error) {
	var m Manifest
	if err := json.Unmarshal(data, &m); err != nil {
		return Manifest{}, fmt.Errorf("the manifest is not JSON: %w", err)
	}
	return m, nil
}

// Check says whether m is well formed: a known format and platform, a
// version, the file name that platform and version have, a size in range
// and a digest.
func (m Manifest) Check() error {
	switch {
	case m.Format != Format:
		return fmt.Errorf("manifest format %d, not %d", m.Format, Format)
	case Suffixes[m.Platform] == "":
		return fmt.Errorf("unknown platform %q", m.Platform)
	case !versionRE.MatchString(m.Version):
		return fmt.Errorf("version %q cannot be read", m.Version)
	case m.File != FileName(m.Platform, m.Version):
		return fmt.Errorf("file %q is not %q", m.File, FileName(m.Platform, m.Version))
	case m.Size <= 0 || m.Size > MaxSize:
		return fmt.Errorf("size %d is out of range", m.Size)
	case !digestRE.MatchString(m.SHA256):
		return errors.New("the digest is not 64 lowercase hex digits")
	}
	return nil
}

// Verify checks m is well formed and signed by its key in keys.
func Verify(m Manifest, keys map[int]ed25519.PublicKey) error {
	if err := m.Check(); err != nil {
		return err
	}
	key, ok := keys[m.Key]
	if !ok || len(key) != ed25519.PublicKeySize {
		return fmt.Errorf("no key %d", m.Key)
	}
	sig, err := base64.StdEncoding.DecodeString(m.Ed25519)
	if err != nil || len(sig) != ed25519.SignatureSize {
		return errors.New("the signature cannot be read")
	}
	if !ed25519.Verify(key, m.Message(), sig) {
		return errors.New("the signature does not match")
	}
	return nil
}

// Sign fills in m's key id and signature with private key id.
func Sign(m *Manifest, id int, private ed25519.PrivateKey) error {
	m.Key = id
	if err := m.Check(); err != nil {
		return err
	}
	m.Ed25519 = base64.StdEncoding.EncodeToString(ed25519.Sign(private, m.Message()))
	return nil
}

// Describe makes the unsigned manifest of the file at path.
func Describe(platform, version, path string) (Manifest, error) {
	f, err := os.Open(path)
	if err != nil {
		return Manifest{}, err
	}
	defer f.Close()
	h := sha256.New()
	n, err := io.Copy(h, f)
	if err != nil {
		return Manifest{}, err
	}
	m := Manifest{
		Format:   Format,
		Platform: platform,
		Version:  version,
		File:     FileName(platform, version),
		Size:     n,
		SHA256:   hex.EncodeToString(h.Sum(nil)),
	}
	return m, m.Check()
}

// Newer says whether version a is newer than version b. Either one that
// cannot be read is an error, never a yes: a build that does not know its
// own version, such as "dev", takes no update.
func Newer(a, b string) (bool, error) {
	pa, err := parts(a)
	if err != nil {
		return false, err
	}
	pb, err := parts(b)
	if err != nil {
		return false, err
	}
	for i := 0; i < max(len(pa), len(pb)); i++ {
		var x, y int
		if i < len(pa) {
			x = pa[i]
		}
		if i < len(pb) {
			y = pb[i]
		}
		if x != y {
			return x > y, nil
		}
	}
	return false, nil
}

func parts(v string) ([]int, error) {
	// A build number is not part of the version: 2.5.0+85 is 2.5.0.
	v, _, _ = strings.Cut(strings.TrimSpace(v), "+")
	if !versionRE.MatchString(v) {
		return nil, fmt.Errorf("version %q cannot be read", v)
	}
	var out []int
	for _, p := range strings.Split(v, ".") {
		n, _ := strconv.Atoi(p)
		out = append(out, n)
	}
	return out, nil
}

// CopyChecked copies src to dst and checks the copy has m's size and
// digest. dst is written whole and checked before the call returns; on any
// failure it is removed. The check is on what was written, so a file
// changed after the copy does not matter, and one changed during it fails.
func CopyChecked(src, dst string, m Manifest) (err error) {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(dst, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	defer func() {
		if cerr := out.Close(); err == nil {
			err = cerr
		}
		if err != nil {
			_ = os.Remove(dst)
		}
	}()
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(out, h), io.LimitReader(in, m.Size+1))
	if err != nil {
		return err
	}
	if n != m.Size {
		return fmt.Errorf("the file has %d bytes, not %d", n, m.Size)
	}
	if hex.EncodeToString(h.Sum(nil)) != m.SHA256 {
		return errors.New("the file's digest does not match")
	}
	return nil
}
