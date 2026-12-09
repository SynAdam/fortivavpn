// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Command fortiva-update-sign makes and checks the .sig file of a desktop
// update (internal/update). The public copy's Windows workflow runs it with
// the private key in the secret UPDATE_SIGNING_KEY.
//
//	fortiva-update-sign keygen KEYFILE
//	    make a key pair: the private key goes to KEYFILE (a new file, only
//	    its owner can read it), the public key is printed
//	fortiva-update-sign sign -platform windows|macos -version X.Y.Z [-key KEYFILE] [-id N] FILE
//	    write FILE.sig; the private key comes from KEYFILE, or else from
//	    the environment variable UPDATE_SIGNING_KEY
//	fortiva-update-sign verify FILE.sig FILE
//	    check FILE.sig with the keys pinned in internal/update, and FILE
//	    against it
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/update"
)

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	var err error
	switch os.Args[1] {
	case "keygen":
		err = keygen(os.Args[2:])
	case "sign":
		err = sign(os.Args[2:])
	case "verify":
		err = verify(os.Args[2:])
	default:
		usage()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "fortiva-update-sign:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: fortiva-update-sign keygen KEYFILE | sign -platform P -version V [-key KEYFILE] [-id N] FILE | verify FILE.sig FILE")
	os.Exit(2)
}

func keygen(args []string) error {
	if len(args) != 1 {
		usage()
	}
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(args[0], os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	if _, err := fmt.Fprintln(f, base64.StdEncoding.EncodeToString(private.Seed())); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	fmt.Println(base64.StdEncoding.EncodeToString(public))
	return nil
}

// privateKey reads a private key: the base64 of its 32-byte seed.
func privateKey(text string) (ed25519.PrivateKey, error) {
	seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(text))
	if err != nil || len(seed) != ed25519.SeedSize {
		return nil, errors.New("the private key is not the base64 of a 32-byte seed")
	}
	return ed25519.NewKeyFromSeed(seed), nil
}

func sign(args []string) error {
	flags := flag.NewFlagSet("sign", flag.ExitOnError)
	platform := flags.String("platform", "", "windows or macos")
	version := flags.String("version", "", "the release's version, such as 2.6.0")
	keyFile := flags.String("key", "", "the private key's file (default: $UPDATE_SIGNING_KEY)")
	id := flags.Int("id", 1, "the key's id in internal/update Keys")
	_ = flags.Parse(args)
	if flags.NArg() != 1 {
		usage()
	}
	file := flags.Arg(0)

	text := os.Getenv("UPDATE_SIGNING_KEY")
	if *keyFile != "" {
		data, err := os.ReadFile(*keyFile)
		if err != nil {
			return err
		}
		text = string(data)
	}
	if strings.TrimSpace(text) == "" {
		return errors.New("no private key: pass -key or set UPDATE_SIGNING_KEY")
	}
	private, err := privateKey(text)
	if err != nil {
		return err
	}
	m, err := update.Describe(*platform, *version, file)
	if err != nil {
		return err
	}
	if filepath.Base(file) != m.File {
		return fmt.Errorf("the file is named %q; a %s update of %s is %q", filepath.Base(file), *platform, *version, m.File)
	}
	if err := update.Sign(&m, *id, private); err != nil {
		return err
	}
	// The pinned key must take it, or the apps would refuse it.
	if err := update.Verify(m, update.PinnedKeys()); err != nil {
		return fmt.Errorf("signed, but the keys the apps pin refuse it: %w", err)
	}
	out, err := json.MarshalIndent(m, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(file+".sig", append(out, '\n'), 0o644); err != nil {
		return err
	}
	fmt.Printf("%s.sig: %s %s, %d bytes, sha256 %s, key %d\n", m.File, m.Platform, m.Version, m.Size, m.SHA256, m.Key)
	return nil
}

func verify(args []string) error {
	if len(args) != 2 {
		usage()
	}
	data, err := os.ReadFile(args[0])
	if err != nil {
		return err
	}
	m, err := update.Parse(data)
	if err != nil {
		return err
	}
	if err := update.Verify(m, update.PinnedKeys()); err != nil {
		return err
	}
	if filepath.Base(args[1]) != m.File {
		return fmt.Errorf("the file is named %q, the manifest names %q", filepath.Base(args[1]), m.File)
	}
	dir, err := os.MkdirTemp("", "fortiva-update-verify")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	if err := update.CopyChecked(args[1], filepath.Join(dir, m.File), m); err != nil {
		return err
	}
	fmt.Printf("%s: signed by key %d, %d bytes, sha256 %s\n", m.File, m.Key, m.Size, m.SHA256)
	return nil
}
