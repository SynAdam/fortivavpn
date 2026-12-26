#!/usr/bin/env bash
#
# Checks the Go code the iOS tunnel ships: that it builds for iOS, that it
# links into C archives Xcode accepts, and that no GPL module is in that
# build. It checks the iOS copy of the core (ios/core/stage.sh: Android's
# patched Xray-core with ios/core/patches on top), through
# ios/core/.src/go.ios.mod.
#
# The packages are the ones FortivaCore.framework is built from: the
# binding (apple, internal/binding) and everything it runs:
# internal/calls, internal/link, internal/config, internal/xray,
# internal/engine, internal/control and internal/nat64, with every package
# they import. That includes the Xray-core features the engine imports
# (internal/engine/features.go); the binding imports no main/distro
# package.
#
# Steps:
#   1. Stage the iOS copy of the core (ios/core/stage.sh).
#   2. Compile the packages for GOOS=ios GOARCH=arm64 three times: with cgo
#      off (the binding, which is cgo, left out), with cgo and the iPhone
#      SDK, and with cgo and the simulator SDK. Each package that does not
#      compile is listed with the compiler's errors.
#   3. Link the binding into a C archive for the device and for the
#      simulator, and print the platform each object in it is marked with
#      (2 is iOS, 7 is the iOS simulator). Xcode refuses an archive whose
#      objects are marked for different platforms.
#   4. Fail when the binding links a main/distro package of Xray-core, which
#      registers every feature, or net/http/pprof, whose profile writer calls
#      functions the iOS SDK does not declare
#      (ios/core/patches/xray-metrics-no-pprof.patch).
#   5. Fail when a file of our own packages is built for iOS only because
#      GOOS=ios also matches the darwin build tag: macOS code, which must
#      be marked darwin && !ios (design section 2.2 item 7). A file meant
#      for both names ios in its constraint: ios || darwin.
#   6. List every module in the iOS build graph with its licence, and fail
#      when a GPL or AGPL module is in it, with the chain of imports that
#      pulls it in.
#
#   GOFLAGS=-tags=fortiva_nogpl,http2legacy ./check_ios_build.sh   the build the framework is made from
#
# Without fortiva_nogpl, step 6 finds no GPL module either. Since Xray-core
# v26.9.30 the tag leaves out only Shadowsocks 2022, which is now Xray-core's
# own code (MPL-2.0). Before v26.9.30, Shadowsocks 2022 was built on sing and
# sing-shadowsocks (GPL-3.0), and step 6 failed on them without the tag.
#
# Exits 1 when a package does not compile or link, the binding links a
# distro or net/http/pprof, a macOS file reaches the iOS build, or a GPL
# module is in the build. Steps 2 (with cgo) and 3 need
# Xcode, and are skipped without it. GOFLAGS is passed through, with
# -modfile added.
#
set -euo pipefail

cd "$(dirname "$0")"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v go >/dev/null || die "go not found"

# Same toolchain as go.mod, so a manual run does not fetch another one.
if [[ -z "${GOTOOLCHAIN:-}" ]]; then
  toolchain_pin=$(awk '$1=="toolchain"{print $2}' go.mod)
  [[ -z "$toolchain_pin" ]] || export GOTOOLCHAIN="$toolchain_pin"
fi

readonly MIN_IOS="17.0"
# The binding is cgo, so it is listed apart: a build with cgo off has no
# file of it.
readonly BINDING=./apple
readonly PKGS=(
  ./internal/binding
  ./internal/calls
  ./internal/link
  ./internal/config
  ./internal/xray
  ./internal/engine
  ./internal/control
  ./internal/nat64
)

failed=0
fail() { failed=1; printf '  \033[1;31mFAIL\033[0m %s\n' "$*"; }
ok() { printf '  ok   %s\n' "$*"; }
skip() { printf '  skip %s\n' "$*"; }

# --- 1. the core --------------------------------------------------------------
log "staging the iOS copy of the patched xray-core"
../../ios/core/stage.sh
export GOFLAGS="${GOFLAGS:+$GOFLAGS }-modfile=$PWD/../../ios/core/.src/go.ios.mod"
printf '  GOFLAGS=%s\n' "$GOFLAGS"

export GOOS=ios GOARCH=arm64

xcode=1
if ! command -v xcrun >/dev/null || ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  xcode=0
fi

# cgo_env NAME: the cgo settings for the iPhone ("device") or the simulator.
cgo_env() {
  local sdk target
  if [[ "$1" == "device" ]]; then
    sdk=$(xcrun --sdk iphoneos --show-sdk-path)
    target="arm64-apple-ios$MIN_IOS"
  else
    sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
    target="arm64-apple-ios$MIN_IOS-simulator"
  fi
  local clang
  clang=$(xcrun --sdk iphoneos --find clang)
  local flags="-isysroot $sdk -target $target"
  printf 'CGO_ENABLED=1\nCC=%s %s\nCGO_CFLAGS=%s\nCGO_LDFLAGS=%s\n' "$clang" "$flags" "$flags" "$flags"
}

# with_env NAME CMD...: runs CMD with cgo off ("cgo-off") or with the cgo
# settings of NAME.
with_env() {
  local name=$1
  shift
  if [[ "$name" == "cgo-off" ]]; then
    CGO_ENABLED=0 "$@"
    return
  fi
  local -a vars=()
  while IFS= read -r line; do vars+=("$line"); done < <(cgo_env "$name")
  env "${vars[@]}" "$@"
}

# report_build OUTPUT: lists each package the go command printed errors for,
# with its first errors. go build prints "# <package>" above them.
report_build() {
  awk '
    /^# / { if (pkg != "") flush(); pkg = substr($0, 3); n = 0; next }
    { if (pkg == "") { other = other "      " $0 "\n" } else if (n < 12) { errs = errs "      " $0 "\n"; n++ } }
    function flush() { printf "    package %s:\n%s", pkg, errs; errs = "" }
    END { if (pkg != "") flush(); if (other != "") printf "    %s", other }
  ' <<<"$1"
}

# --- 2. compile ---------------------------------------------------------------
log "compiling for GOOS=ios GOARCH=arm64: ${PKGS[*]}"
count=$(CGO_ENABLED=0 go list -deps "${PKGS[@]}" | wc -l | tr -d ' ')
printf '  %s packages, the standard library included\n' "$count"
for name in cgo-off device simulator; do
  if [[ "$name" != "cgo-off" && $xcode == 0 ]]; then
    skip "$name: Xcode's iPhone SDK not found"
    continue
  fi
  pkgs=("${PKGS[@]}")
  [[ "$name" == "cgo-off" ]] || pkgs+=("$BINDING")
  if out=$(with_env "$name" go build "${pkgs[@]}" 2>&1); then
    ok "$name"
  else
    fail "$name"
    report_build "$out"
  fi
done
cgo=$(CGO_ENABLED=1 go list -deps -f '{{if .CgoFiles}}{{.ImportPath}}{{end}}' "${PKGS[@]}" "$BINDING" | sort -u | tr '\n' ' ')
printf '  packages with cgo files: %s\n' "${cgo:-none}"

# --- 3. link ------------------------------------------------------------------
log "linking the binding into a C archive (-buildmode=c-archive)"
if [[ $xcode == 0 ]]; then
  skip "Xcode's iPhone SDK not found"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  for name in device simulator; do
    if out=$(with_env "$name" go build -buildmode=c-archive -trimpath -o "$work/$name.a" "$BINDING" 2>&1); then
      mkdir -p "$work/$name"
      (cd "$work/$name" && ar -x "../$name.a")
      platforms=$(for o in "$work/$name"/*.o; do
        otool -l "$o" | awk '/cmd LC_BUILD_VERSION/ {f = 1} f && $1 == "platform" {print $2; exit}'
      done | sort | uniq -c | awk '{printf "%s object(s) on platform %s; ", $1, $2}')
      ok "$name: $(du -h "$work/$name.a" | cut -f1 | tr -d ' '), ${platforms%; }"
    else
      fail "$name: the archive does not link"
      report_build "$out"
    fi
  done
fi

main_module=$(go list -m)

# --- 4. what the binding links -------------------------------------------------
log "Xray-core distros and Go's net/http/pprof in the binding"
deps=$(CGO_ENABLED=1 go list -deps "$BINDING")
linked=$(grep -E '^(github\.com/xtls/xray-core/main/distro/.*|net/http/pprof)$' <<<"$deps" || true)
if [[ -n "$linked" ]]; then
  fail "the binding links: $(echo $linked)"
else
  printf '  none\n'
fi

# --- 5. macOS code in the iOS build ------------------------------------------
log "our files built for iOS only because ios matches the darwin build tag"
mac_files=0
while read -r dir files; do
  for f in $files; do
    # A file meant for iOS names ios in its constraint (ios || darwin).
    grep -qE '^//go:build.*\<ios\>' "$dir/$f" && continue
    if [[ "$f" == *_darwin.go || "$f" == *_darwin_*.go ]] || grep -q '^//go:build.*darwin' "$dir/$f"; then
      printf '  %s\n' "${dir#"$PWD"/}/$f"
      mac_files=$((mac_files + 1))
    fi
  done
done < <(CGO_ENABLED=1 go list -deps \
  -f "{{if .Module}}{{if eq .Module.Path \"$main_module\"}}{{.Dir}} {{join .GoFiles \" \"}} {{join .CgoFiles \" \"}}{{end}}{{end}}" "${PKGS[@]}" "$BINDING")
if [[ $mac_files -gt 0 ]]; then
  fail "$mac_files macOS file(s) reach the iOS build; mark them darwin && !ios"
else
  printf '  none\n'
fi

# --- 6. licences --------------------------------------------------------------
# licence_of DIR: the licences of the licence files at the top of DIR,
# recognised by their text.
licence_of() {
  local dir=$1 f text names=()
  while IFS= read -r f; do
    text=$(tr '[:upper:]' '[:lower:]' <"$f")
    case "$text" in
      # First: the MPL's text names the GPL family as secondary licences.
      *"mozilla public license"*) names+=("MPL-2.0") ;;
      *"gnu affero general public license"*) names+=("AGPL-3.0") ;;
      *"gnu lesser general public license"*)
        if [[ "$text" == *"special exception"* ]]; then names+=("LGPL-3.0 with a linking exception")
        else names+=("LGPL"); fi ;;
      *"gnu general public license"*)
        if [[ "$text" == *"version 3"* ]]; then names+=("GPL-3.0"); else names+=("GPL-2.0"); fi ;;
      *"apache license"*) names+=("Apache-2.0") ;;
      *"redistribution and use in source and binary forms"*)
        if [[ "$text" == *"neither the name"* ]]; then names+=("BSD-3-Clause"); else names+=("BSD-2-Clause"); fi ;;
      *"permission is hereby granted, free of charge"*) names+=("MIT") ;;
      *"permission to use, copy, modify, and/or distribute"*) names+=("ISC") ;;
      *"free and unencumbered software"*) names+=("Unlicense") ;;
      *"creative commons"*"cc0"*) names+=("CC0-1.0") ;;
      *) names+=("unrecognised ($(basename "$f"))") ;;
    esac
  done < <(find "$dir" -maxdepth 1 -type f \( -iname 'licen[cs]e*' -o -iname 'copying*' \) | sort)
  if [[ ${#names[@]} -eq 0 ]]; then
    echo "no licence file"
    return
  fi
  printf '%s\n' "${names[@]}" | sort -u | paste -sd '+' - | sed 's/+/ + /g'
}

log "modules in the iOS build graph, and their licences"
gpl=()
unknown=0
while IFS='|' read -r path version dir; do
  if [[ "$path" == "$main_module" ]]; then
    continue
  fi
  lic=$(licence_of "$dir")
  printf '  %-56s %-40s %s\n' "$path" "$version" "$lic"
  # GPL or AGPL, not LGPL: a module with several licence files counts if
  # any of them is.
  if sed 's/ + /\n/g' <<<"$lic" | grep -qE '^A?GPL-'; then
    gpl+=("$path")
  fi
  [[ "$lic" != *unrecognised* && "$lic" != "no licence file" ]] || unknown=1
done < <(CGO_ENABLED=0 go list -deps -f '{{with .Module}}{{.Path}}|{{.Version}}|{{if .Replace}}{{.Replace.Dir}}{{else}}{{.Dir}}{{end}}{{end}}' "${PKGS[@]}" | sort -u)
printf '  plus the Go standard library (BSD-3-Clause) and this repository (%s), whose\n' "$main_module"
printf '  terms for the iOS build are in LICENSING.md, "The shared code"\n'
if [[ $unknown == 1 ]]; then
  fail "a module's licence was not recognised; read its licence file and extend licence_of"
fi

log "GPL modules in the iOS build"
if [[ ${#gpl[@]} -eq 0 ]]; then
  ok "none"
else
  roots=$(go list "${PKGS[@]}" | tr '\n' ' ')
  graph=$(CGO_ENABLED=0 go list -deps -f '{{.ImportPath}}{{range .Imports}} {{.}}{{end}}' "${PKGS[@]}")
  for mod in "${gpl[@]}"; do
    fail "$mod is in the iOS build"
    # The shortest chain of imports from our packages to the module.
    chain=$(awk -v target="$mod" -v roots="$roots" '
      { adj[$1] = ""; for (i = 2; i <= NF; i++) adj[$1] = adj[$1] " " $i }
      END {
        n = split(roots, r, " "); head = 1; tail = 0
        for (i = 1; i <= n; i++) { q[++tail] = r[i]; seen[r[i]] = 1 }
        while (head <= tail) {
          p = q[head++]
          if (p == target || index(p, target "/") == 1) {
            chain = p
            while (p in prev) { p = prev[p]; chain = p "\n        -> " chain }
            print chain
            exit
          }
          m = split(adj[p], a, " ")
          for (j = 1; j <= m; j++) if (!(a[j] in seen)) { seen[a[j]] = 1; prev[a[j]] = p; q[++tail] = a[j] }
        }
      }' <<<"$graph")
    printf '      pulled in by:\n        %s\n' "$chain"
    # Every package outside the GPL modules that imports this one: what a
    # patch that leaves the module out has to touch.
    direct=$(awk -v target="$mod" -v all="${gpl[*]}" '
      function under(p, m) { return p == m || index(p, m "/") == 1 }
      function in_gpl(p,   k, n, mods) {
        n = split(all, mods, " ")
        for (k = 1; k <= n; k++) if (under(p, mods[k])) return 1
        return 0
      }
      !in_gpl($1) { for (i = 2; i <= NF; i++) if (under($i, target)) { print $1; break } }' <<<"$graph" | sort -u)
    printf '      imported directly by:\n'
    printf '        %s\n' $direct
  done
fi

if [[ $failed == 1 ]]; then
  printf '\n\033[1;31mThe iOS build check failed.\033[0m\n'
  exit 1
fi
printf '\nThe iOS build check passed.\n'
