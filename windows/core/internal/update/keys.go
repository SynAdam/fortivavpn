// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package update

import (
	"crypto/ed25519"
	"encoding/base64"
)

// Keys are the public keys an update's signature is checked with, by id,
// in standard base64. The app pins the same ones (lib/services/
// desktop_update.dart, DesktopUpdate.keys). A new key gets a new id; an
// old one stays until no supported build is signed with it.
var Keys = map[int]string{
	// Key 1, made 2026-12-09. Its private half is the public copy's
	// secret UPDATE_SIGNING_KEY, in the environment "release".
	1: "ilnwyco4tWzjDPxIsNnrcmESqzJRfQRtezSLtMvNLYs=",
}

// PinnedKeys decodes Keys. One that cannot be read is left out.
func PinnedKeys() map[int]ed25519.PublicKey {
	out := map[int]ed25519.PublicKey{}
	for id, text := range Keys {
		key, err := base64.StdEncoding.DecodeString(text)
		if err == nil && len(key) == ed25519.PublicKeySize {
			out[id] = ed25519.PublicKey(key)
		}
	}
	return out
}
