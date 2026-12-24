#!/usr/bin/env python3
"""The device test kit: collects the results of the team's iPhone and iPad
tests from a device connected to this Mac, with no private data in anything
it prints or writes. The checklist and the results template are in the
team's notes (research/2026-12-02-ios-device-tests/), which the public copy
leaves out; without them `start` writes a results file with no test rows.

    python3 ios/device-kit/kit.py devices      the iPhones and iPads this Mac sees
    python3 ios/device-kit/kit.py start        a results folder with results.md
    python3 ios/device-kit/kit.py footprint    the tunnel extension's memory over time
    python3 ios/device-kit/kit.py collect      the extension's record, crash and memory
                                               reports, and a privacy scan of the logs
    python3 ios/device-kit/kit.py diag         the app's diagnostics, copied on the phone
    python3 ios/device-kit/kit.py link         the shape of a link copied on the phone,
                                               from Copy link in a test build
    python3 ios/device-kit/kit.py traffic HOST packets between the phone and HOST on this
                                               Mac's shared network
    python3 ios/device-kit/kit.py block        stop this Mac's shared network from
                                               passing the phone's busiest endpoint
    python3 ios/device-kit/kit.py cut          stop this Mac's shared network from
                                               passing anything beyond it
    python3 ios/device-kit/kit.py unblock      undo block or cut
    python3 ios/device-kit/kit.py scan FILE    a privacy scan of any text file

Copy link, which `link` reads, is in Your servers on iOS only in a build
made with --dart-define=FORTIVA_TEST_COPY_LINK=true. The App Store build
never has it.

What it never prints or writes: a link, an address, a host name, a UUID, a
device id, the device's name, a user id or a key. Raw material that holds
them (an Instruments trace, a log archive, crash reports, a packet capture,
the clipboard) is read in a folder of its own, mode 700, and deleted before
the command ends. The results folder holds words and numbers only.

Standard library only, so macOS's own python3 runs it. It writes nothing to
the device and nothing to Apple.
"""

from __future__ import annotations

import argparse
import base64
import binascii
import collections
import contextlib
import datetime as dt
import functools
import ipaddress
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Callable, Iterable, Iterator

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
# The team's checklist (README.md) and results template, which the public
# copy leaves out.
TEAM_NOTES = REPO / "research" / "2026-12-02-ios-device-tests"
CHECKLIST = TEAM_NOTES / "README.md"
TEMPLATE = TEAM_NOTES / "results-template.md"
# What results.md starts with when the template is not there.
PLAIN_TEMPLATE = """# iOS device test results

| | |
|---|---|
| Date | {date} |
| App commit | {commit} |
| Xcode | {xcode}, configuration {configuration} |
| Device | {model} ({kind}), iOS {ios} |
"""
DEFAULT_OUT = Path.home() / "Desktop" / "fortiva-ios-device-tests"

APP_PROCESS = "Runner"
EXTENSION_PROCESS = "tunnel-ext"
OUR_PROCESSES = (EXTENSION_PROCESS, APP_PROCESS)
APP_GROUP = "group.com.example.fortivavpn"
OUR_SUBSYSTEM = "com.example.fortivavpn"
# The binaries that are ours inside our two processes. Flutter carries the
# app's own Dart lines ("flutter: ..."), so it counts as ours.
OUR_SENDERS = {APP_PROCESS, EXTENSION_PROCESS, "FortivaCore", "App", "Flutter", "Runner.debug.dylib"}

# iOS ends a packet tunnel extension above 50 MiB. The design's pass mark for
# 30 minutes of use is a peak under 40 MiB (design section 2.19).
EXTENSION_LIMIT_MIB = 50.0
PASS_MARK_MIB = 40.0

# The predicate for every log read: our two processes, nothing else.
LOG_PREDICATE = f'process == "{EXTENSION_PROCESS}" OR process == "{APP_PROCESS}"'


# ---------------------------------------------------------------------------
# Private data: find it, and take it out
# ---------------------------------------------------------------------------

# A share link. The :// may be written :\/\/, as JSON from Apple's
# frameworks writes a /.
LINK = re.compile(r"\b(?:vless|vmess|trojan|ss|ssr|hysteria2?|hy2|tuic|wireguard|wg|socks5?|anytls)"
                  r":(?:\\?/){2}\S+", re.I)
# Any other scheme://, http and https among them, so a subscription URL
# goes whole.
URL = re.compile(r"\b[A-Za-z][A-Za-z0-9+.-]{0,31}:(?:\\?/){2}\S+")
EMAIL = re.compile(r"(?<![\w.+-])[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
# The value after a key's name, as in key=..., token: ..., "password": "..."
# or password hunter2, whatever its length: a 128-bit key in base64 has 24
# characters and a short id 8 to 16, too short to tell from a word by its
# shape. After = or : the value goes whatever it is. "pass" counts only
# with = or as a quoted name ("pass": ...), because the kit's own verdicts
# say "pass: peak ...". After a space alone the name must be one of
# SPACED_KEY_NAMES and the value must look like a secret: a digit in it, or
# 16 characters or more. So "password changed" and "token refreshed" stay.
KEY_NAMES = ("pbk", "sid", "shortids", "shortid", "short_id", "password", "passwd", "psk", "presharedkey",
             "preshared_key", "privatekey", "private_key", "publickey", "public_key", "secretkey", "secret_key",
             "secret", "token", "key", "auth", "seed", "pass")
SPACED_KEY_NAMES = {"pbk", "shortids", "shortid", "short_id", "password", "passwd", "psk", "presharedkey",
                    "preshared_key", "privatekey", "private_key", "publickey", "public_key", "secretkey",
                    "secret_key", "secret", "auth", "seed"}
KEY_VALUE = re.compile(r"(?<![A-Za-z0-9])(?P<name>" + "|".join(KEY_NAMES) + r")(?P<quote>[\"']?)"
                       r"(?P<sep>[ \t]*[=:][ \t]*|[ \t]+)\[?[ \t]*[\"']?"
                       r"(?P<value>[^\s\"'&#,;\[\]{}()<>]+)", re.I)
UUID = re.compile(r"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b")
# An iPhone's or iPad's UDID: 8-16 hex digits since 2018, with or without
# its hyphen, and 40 before.
UDID = re.compile(r"\b[0-9A-Fa-f]{8}-?[0-9A-Fa-f]{16}\b|\b[0-9A-Fa-f]{40}\b")
# A run of hex groups and two or more colons, with numbers after a dot (an
# IPv4 address inside, or the port in the address.port form that tcpdump
# and netstat write), then a port after a colon and a colon at the end, as
# in ::ffff:198.51.100.7:443: i/o timeout, and a zone. It may follow a
# letter or a dot, as in addr2001:db8::1 and x.2001:db8::1, and a letter or
# _ may follow it, as in 2001:db8::1_443 (_ipv6_run says when). It ends at
# anything that cannot go on an address.
IPV6_RUN = re.compile(r"(?<![0-9A-Fa-f:])[0-9A-Fa-f]*(?::[0-9A-Fa-f]*){2,}(?:(?:\.\d+)+(?::\d+)?:?)?"
                      r"(?:%[\w.-]+(?![\w.-])|(?![0-9A-Fa-f:]))")
# Every run of numbers and dots, with a / and a number after it: a prefix
# length, or a port as in 198.51.100.7/443. Only a digit, or a dot right
# after a digit, before it keeps it from being an address, so
# ip198.51.100.7 and x.198.51.100.7 are one.
IPV4_RUN = re.compile(r"(?<!\d)(?<!\d\.)\d+(?:\.\d+)+(?:/\d+)?")
# The kit's own placeholders, which stand for a value it took out.
PLACEHOLDER = re.compile(r"<(?:link|url|email|key|uuid|device-id|ipv4|ipv6|host|token|device|cut)>")
_WORD = r"(?:" + PLACEHOLDER.pattern + r"|[^\s'\"`()\[\]{}<>,;=])+"
# The last word of a value that was cut short (scrub's [cut]): everything
# after the last space, quote, bracket, comma, semicolon or =. The
# placeholders in it are part of it, so in door.<ipv4>. the door. goes too.
CUT_TAIL = re.compile(r"(?P<tail>" + _WORD + r")(?P<end>\s*)$")
# The first word of a text Dart cut at its start (scrub's [cut_start]): the
# word glued to the ... that Dart puts where it cut.
CUT_HEAD = re.compile(r"(?:^|flutter: )\.\.\.(?P<head>" + _WORD + r")")
# Every maximal run of dotted labels, whatever comes before it: after @,
# after a / of a path, after -, _ or dots. A label may be in any script
# (\w is Unicode).
HOST_RUN = re.compile(r"[\w-]+(?:\.[\w-]+)+\.?")
# The label separators IDNA reads as a dot: the ideographic full stop, the
# fullwidth full stop and the halfwidth ideographic full stop. One counts
# as a dot when no Chinese, Japanese or Korean character is next to it, so
# door\uff0eexample\uff0ecom is a host and a Chinese sentence stays as it is.
_CJK = "\u2e80-\u2fff\u3000-\u30ff\u3100-\u31ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af\uf900-\ufaff\uff65-\uff9f"
IDN_DOT = re.compile(rf"(?<![{_CJK}])[\u3002\uff0e\uff61](?![{_CJK}])")
# A key or a token: base64 or hex with a digit and a letter in it, 32 or
# more characters, or 16 or more with base64's = at the end. The standard
# alphabet has "/", so about half of all 32-byte keys have one.
TOKEN = re.compile(r"(?<![\w+/-])(?=[A-Za-z0-9+/_-]*\d)(?=[A-Za-z0-9+/_-]*[A-Za-z])[A-Za-z0-9+/_-]{16,}={0,2}"
                   r"(?![\w+/=-])")
# A short id on its own: 16 hex characters with a digit and a letter.
# Not after 0x, so a memory address stays.
SHORT_ID = re.compile(r"(?<![0-9A-Za-z])(?=[0-9A-Fa-f]*\d)(?=[0-9A-Fa-f]*[A-Fa-f])[0-9A-Fa-f]{16}"
                      r"(?![0-9A-Za-z])")
# CFNetwork names each request by a random UUID ("Task <UUID>.<1>"). It
# names no one, so the scan does not count it.
CFNETWORK_TASK = re.compile(r"Task <[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}>")
# The Flutter engine's own tag on its lines, which names a file of the
# engine's source: [ERROR:flutter/runtime/dart_vm_initializer.cc(40)]. Only
# a path of plain folder names that ends in a C, C++ or Objective-C source
# file is a tag; anything else in that shape is scanned like other text.
ENGINE_TAG = re.compile(r"(\[(?:VERBOSE-\d+|INFO|WARNING|ERROR|FATAL|IMPORTANT):flutter/(?:[\w+-]+/)*[\w+-]+"
                        r"\.(?:cc|cpp|cxx|c|h|hpp|mm|m)\(\d+\)\])")

# What looks like a host and is not one. Each rule is here because the
# app's or Apple's own lines would otherwise fail the privacy scan:
#
# 1. A file. Only endings that are not top-level domains (IANA's list of
#    2026-12-01), so no host can end in one. A file such as notes.md or
#    kit.py is taken out, because .md and .py are country domains.
FILE_ENDINGS = {
    "swift", "dart", "go", "json", "plist", "dat", "txt", "log", "html", "css", "js", "png", "jpg",
    "jpeg", "dylib", "framework", "xcframework", "appex", "bundle", "strings", "nib", "xcprivacy",
    "ips", "db", "sqlite", "xml", "yaml", "yml", "gz", "tar", "trace", "logarchive", "lproj", "arb",
    "ipa", "kt", "cpp", "csv", "pcap", "conf", "ndjson", "xcarchive", "mobileprovision", "entitlements",
    "dsym", "xcworkspace", "xcodeproj", "pbxproj", "storyboardc", "metallib",
}
# 2. The app's own names, exactly: its bundle, extension, app group, log
#    subsystem, queue labels and channel names, and a few of Apple's
#    identifiers. A name is kept only when it is one of these whole, so
#    com.apple.example.net is taken out.
OWN_NAMES = {
    "runner.app", "com.example.fortivavpn", "com.example.fortivavpn.tunnel-ext",
    "group.com.example.fortivavpn", "com.example.fortivavpn.path",
    "com.example.fortivavpn.channel",
    "com.apple.network", "com.apple.networkextension", "com.apple.cfnetwork", "com.apple.runningboard",
    "com.apple.developer.networking.networkextension", "com.apple.security.application-groups",
}
# 3. A Dart or Swift value, as in VpnStatus.connected or NEVPNStatus.denied:
#    a type the app logs and a member that starts with a small letter. The
#    types are the enums of lib/ and these.
FRAMEWORK_TYPES = (
    "AppLifecycleState", "ConnectionState", "ConnectivityResult", "TargetPlatform", "Brightness",
    "NEVPNStatus", "NEVPNError", "NEProviderStopReason",
)
ENUM_DECLARATION = re.compile(r"^\s*enum\s+(\w+)", re.M)


@functools.lru_cache(maxsize=None)
def type_names() -> frozenset[str]:
    """The types whose values the app logs as Type.member: every enum
    declared in lib/, read once, and FRAMEWORK_TYPES."""
    names = set(FRAMEWORK_TYPES)
    lib = REPO / "lib"
    if lib.is_dir():
        for path in lib.rglob("*.dart"):
            with contextlib.suppress(OSError):
                names.update(ENUM_DECLARATION.findall(path.read_text(errors="replace")))
    return frozenset(names)


def _member(labels: list[str]) -> bool:
    if len(labels) != 2:
        return False
    kind, member = labels
    return kind in type_names() and member[:1].islower()


def _host(text: str) -> bool:
    """Whether a dotted run is a host: any name whose last label is letters
    or punycode is one, except the three kinds above."""
    name = text.rstrip(".")
    labels = name.split(".")
    if len(labels) < 2:
        return False
    last = labels[-1]
    if not (re.fullmatch(r"[^\W\d_]{2,63}", last) or re.fullmatch(r"[Xx][Nn]-{2}[^\W_][\w-]{0,58}", last)):
        return False
    if last.lower() in FILE_ENDINGS:
        return False
    if name.lower() in OWN_NAMES:
        return False
    return not _member(labels)


def _host_run(m: re.Match) -> str | None:
    """A host in a dotted run, also with something glued to its end: a port
    in the dotted form (door.example.com.443, as tcpdump and netstat write
    it), or _ or - and more, or digits (door.example.com_443,
    door.example.com-1, door.example.com1). The port or number after _ or -
    stays; anything else glued on goes with the host."""
    run = m.group(0)
    if run.rstrip(".").lower() in OWN_NAMES:
        return None
    if _host(run):
        return "<host>"
    dotted = re.fullmatch(r"(.+?)((?:\.\d+)+)(\.?)", run)
    if dotted and _host(dotted.group(1)):
        return "<host>" + dotted.group(2)
    name, _, last = run.rstrip(".").rpartition(".")
    glued = re.fullmatch(r"([^\W\d_]{2,63})([_-][\w-]*|\d+)", last)
    if name and glued and _host(f"{name}.{glued.group(1)}"):
        tail = glued.group(2)
        return "<host>" + tail if re.fullmatch(r"[_-]\d+", tail) else "<host>"
    return None


def _octet(text: str) -> bool:
    return text.isdigit() and len(text) <= 3 and int(text) <= 255


def _port(text: str) -> bool:
    return text.isdigit() and len(text) <= 5 and int(text) <= 65535


def _ipv6_like(text: str) -> bool:
    """A whole IPv6 address, or the start of one cut short: hex groups of up
    to four characters, at most one ::, at most eight groups, and a :: or
    three groups or more with one of three or four characters. So a time
    (10:41:12), a MAC address (aa:bb:cc:dd:ee:ff), the port and colon after
    an address (7:443: in 198.51.100.7:443: i/o timeout) and a Dart or
    Swift line and column (vpn_service.dart:3205:7) are not one. A start of
    two groups is taken out only where the text may be cut (_cut_word)."""
    with contextlib.suppress(ValueError):
        ipaddress.IPv6Address(text)
        return True
    if text.count("::") > 1 or ":::" in text or "." in text:
        return False
    body = text[:-1] if text.endswith(":") and not text.endswith("::") else text
    groups = body.split(":")
    if len(groups) > 8 or not all(re.fullmatch(r"[0-9A-Fa-f]{0,4}", g) for g in groups):
        return False
    return "::" in body or (sum(1 for g in groups if g) >= 3 and any(len(g) >= 3 for g in groups))


def _ipv6_run(m: re.Match) -> str | None:
    run = m.group(0).split("%", 1)[0]
    lead = ""
    first, colon, rest = run.partition(":")
    if len(first) > 4:
        # Glued to a word, as in add2001:db8::1: the address starts at the
        # group's last four characters.
        lead, run = first[:-4], first[-4:] + colon + rest
    while run.startswith(":") and (run[1:2] != ":" or run.startswith(":::")):
        # A colon before the address, as in x:2001:db8::1 or x:::1.
        lead, run = lead + ":", run[1:]
    if run in HARMLESS:
        return None
    after = m.string[m.end():m.end() + 1]
    if after and (after.isalnum() or after == "_"):
        # A letter or _ follows, as in 2001:db8::1_443. It takes two groups
        # or more, and three when a letter or _ is glued on before it too,
        # so a C++ name, with :: between words and an _ before the next
        # one, is not one.
        before = m.string[m.start() - 1:m.start()] if m.start() else ""
        glued = bool(lead.strip(":")) or before.isalnum() or before == "_"
        if sum(1 for g in run.split(":") if g) < (3 if glued else 2):
            return None
    if _ipv6_like(run):
        return lead + "<ipv6>"
    # A colon at the end, as Go's dial errors write after the port, stays.
    end = ""
    if run.endswith(":") and not run.endswith("::"):
        run, end = run[:-1], ":"
    if _ipv6_like(run):
        return lead + "<ipv6>" + end
    base, _, port = run.rpartition(":")
    if _port(port) and _ipv6_like(base) and ("." in base or len(port) == 5
                                             or (run.count(":") == 8 and "::" not in run)):
        # A port after a colon, with no brackets, after eight groups, after
        # an IPv4 address inside (::ffff:198.51.100.7:443), or of five
        # digits, which no hex group has (2001:db8::1:51000). A shorter
        # port after a :: reads as a group, and the run goes whole above.
        return lead + "<ipv6>:" + port + end
    # Numbers after a dot: the port in the address.port form, which stays,
    # or more numbers (2001:db8::1.53.1), which go with the address.
    base, numbers = run, []
    while "." in base:
        base, _, number = base.rpartition(".")
        numbers.append(number)
        if _ipv6_like(base):
            return lead + ("<ipv6>." + number if len(numbers) == 1 and _port(number) else "<ipv6>") + end
    return None


def _glued(m: re.Match) -> bool:
    """Whether a run of numbers is glued to a label on its left, as the 7 of
    door7.198.51.100.7 is."""
    return m.start() > 0 and bool(re.match(r"[\w-]", m.string[m.start() - 1]))


def _inside_host(m: re.Match) -> bool:
    """Whether a run of numbers sits among the labels of a host name, as in
    door.198.51.100.7.example.com or door7.198.51.100.7.example.com, which
    the host rule takes out whole."""
    text, start, end = m.string, m.start(), m.end()
    if not start or not (text[start - 1] == "." or _glued(m)):
        return False
    left = re.search(r"[\w.-]*\Z", text[max(0, start - 300):start])
    right = re.match(r"[\w.-]*", text[end:end + 300])
    lo, hi = start - len(left.group(0)), end + len(right.group(0))
    for host in HOST_RUN.finditer(text, lo, hi):
        if host.start() < start and host.end() > end:
            return _host(host.group(0))
    return False


def _ipv4_run(m: re.Match) -> str | None:
    """An address in a run of numbers and dots: four numbers, four and a
    port (198.51.100.7.443), four numbers among more (198.51.100.7.53.1),
    or the start of one: three numbers with one of three digits, or two or
    three numbers and a dot at the end of the text, where a value cut short
    ends. A / and a number after four numbers is a prefix length when it is
    32 or less, and stays otherwise, as the port in 198.51.100.7/443 does.
    When a label is glued on the left, its digits may be the run's first
    number (door7.198.51.100.7), so five numbers go whole."""
    run = m.group(0)
    address, slash, prefix = run.partition("/")
    numbers = address.split(".")
    if address in HARMLESS or _inside_host(m):
        return None
    octets = [_octet(n) for n in numbers]
    if len(numbers) == 4 and all(octets):
        return "<ipv4>/" + prefix if slash and int(prefix) > 32 else "<ipv4>"
    if len(numbers) == 5 and all(octets[:4]) and _port(numbers[4]) and not (_glued(m) and all(octets[1:])):
        return "<ipv4>." + numbers[4]
    if any(all(octets[i:i + 4]) for i in range(len(numbers) - 3)):
        return "<ipv4>"
    if any(all(octets[i:i + 3]) and any(len(n) == 3 for n in numbers[i:i + 3]) for i in range(len(numbers) - 2)):
        return "<ipv4>"
    if slash or len(numbers) > 3 or not all(octets):
        return None
    if m.string[m.end():].strip() == "." and (len(numbers) == 3 or any(len(n) == 3 for n in numbers)):
        return "<ipv4>"
    return None


def _token(m: re.Match) -> str | None:
    value = m.group(0)
    core = value.rstrip("=")
    if len(core) < 32 and not (value.endswith("=") and len(core) >= 16):
        return None
    if "/" in core:
        # A path such as package:app/services/core2/config has a / and is
        # not a key. The standard alphabet that has / has no - or _, and
        # 32 random characters of it have both cases and a digit.
        if "_" in core or "-" in core or core.lower() == core or core.upper() == core:
            return None
    return "<token>"


def _key_value(m: re.Match) -> str | None:
    name, value = m.group("name").lower(), m.group("value")
    spaced = not any(c in m.group("sep") for c in "=:")
    if spaced and not (name in SPACED_KEY_NAMES and (any(c.isdigit() for c in value) or len(value) >= 16)):
        return None
    if name == "pass" and not (m.group("quote") or "=" in m.group("sep")):
        return None
    return m.group(0)[: m.start("value") - m.start()] + "<key>"


def _always(placeholder: str) -> Callable[[re.Match], str]:
    return lambda m: placeholder


# (kind, pattern, replacement), in the order they are applied. A
# replacement that answers None leaves the text as it is. A link is taken
# out before the address inside it is seen.
_DETECTORS: list[tuple[str, re.Pattern, Callable[[re.Match], str | None]]] = [
    ("link", LINK, _always("<link>")),
    ("url", URL, _always("<url>")),
    ("email", EMAIL, _always("<email>")),
    ("key or token", KEY_VALUE, _key_value),
    ("uuid", UUID, _always("<uuid>")),
    ("device id", UDID, _always("<device-id>")),
    ("address", IPV6_RUN, _ipv6_run),
    ("address", IPV4_RUN, _ipv4_run),
    ("host", HOST_RUN, _host_run),
    ("key or token", TOKEN, _token),
    ("key or token", SHORT_ID, _always("<key>")),
]

# Addresses that tell nothing about anyone.
HARMLESS = {"0.0.0.0", "127.0.0.1", "::", "::1"}
# The zone of an address already taken out, which a URL writes as %25en0:
# the first pass takes the address and leaves %25en0, which decodes to
# %en0. It names an interface of the phone and goes with the address,
# with no count of its own.
ZONE_AFTER = re.compile(r"(?<=<ipv6>)%[A-Za-z][\w.-]*")


def _detect(text: str, found: collections.Counter) -> str:
    text = ZONE_AFTER.sub("", text)
    for kind, pattern, replacement in _DETECTORS:
        def replace(m: re.Match, kind=kind, replacement=replacement) -> str:
            out = replacement(m)
            if out is None:
                return m.group(0)
            found[kind] += 1
            return out
        text = pattern.sub(replace, text)
    return text


def _readable(text: str) -> bool:
    return bool(re.search(r"[^\W_]", text))


def _cut_word(word: str, found: collections.Counter, end: bool) -> str:
    """A word cut short at its end ([end]) or at its start, whatever it is,
    because the start or the end of an address, a host, an id or a key
    cannot be told from a word. A placeholder in it stands for a value
    already taken out; when the rest of the word is around it, the whole
    word goes, as in door.<ipv4>. Only what is glued after a placeholder
    at the end (<ipv4>.53, <ipv6>.51) is the rest of that value, and goes
    with no count."""
    parts = PLACEHOLDER.split(word)
    if not any(_readable(p) for p in parts):
        return word
    if len(parts) > 1:
        if end and not any(_readable(p) for p in parts[:-1]):
            return word[:len(word) - len(parts[-1])]
        found["word cut short"] += 1
        return "<cut>"
    bare = word.strip(".")
    numbers = bare.split(".")
    if len(numbers) <= 4 and all(_octet(n) for n in numbers):
        kind, placeholder = "address", "<ipv4>"
    elif ":" in bare and re.fullmatch(r"[0-9A-Fa-f:]*(?:\d+(?:\.\d*)*)?(?:%[\w.-]*)?", bare):
        kind, placeholder = "address", "<ipv6>"
    else:
        kind, placeholder = "word cut short", "<cut>"
    found[kind] += 1
    return placeholder


def _cut_end(text: str, found: collections.Counter) -> str:
    """The last word of a value cut short: "dial tcp 198", "address =
    2001:db8", "lookup: 'door.", "address = door.<ipv4>.". The start of an
    address is named as one. Punctuation before the word stays."""
    m = CUT_TAIL.search(text)
    if not m:
        return text
    tail = m.group("tail")
    lead = re.match(r"[^\w:%<]*", tail).group(0)
    word = _cut_word(tail[len(lead):], found, end=True)
    return text[:m.start()] + lead + word + m.group("end")


def _cut_start(text: str, found: collections.Counter) -> str:
    """The first word of a text Dart cut at its start, after its ...:
    "...k", "...0.7", "...e.n"."""
    m = CUT_HEAD.search(text)
    if not m:
        return text
    return text[:m.start("head")] + _cut_word(m.group("head"), found, end=False) + text[m.end("head"):]


# A % escape, with the %25 of each encoding over it (%252F is %2F encoded
# again).
ESCAPE = re.compile(r"%(?:25)*[0-9A-Fa-f]{2}")
# Characters of the Supplementary Private Use Area-A, one for each %
# escape while a pass runs (_shield). No detector reads one as part of a
# value.
SHIELDS = re.compile("[\U000F0000-\U000FFFFD]")


def _shield(text: str) -> tuple[str, dict[str, str]]:
    """[text] with each % escape replaced by a character of its own, and the
    map back. Without it, the escape's two hex digits would run into the
    value after them (%2F0f1e... is not a UUID, and %3Dabc... is a longer
    token), and a value the pass takes out would take an escape's digits
    with it, so the decoded text would lose the shape of what it holds."""
    if "%" not in text or SHIELDS.search(text):
        return text, {}
    back: dict[str, str] = {}

    def swap(m: re.Match) -> str:
        if len(back) > 0xFFFD:
            return m.group(0)
        shield = chr(0xF0000 + len(back))
        back[shield] = m.group(0)
        return shield
    return ESCAPE.sub(swap, text), back


def _scrub_once(text: str, known: list[str], cut: bool, cut_start: bool) -> tuple[str, collections.Counter]:
    found: collections.Counter = collections.Counter()
    for value in sorted(known, key=len, reverse=True):
        if value in text:
            found["device name or id"] += text.count(value)
            text = text.replace(value, "<device>")
    text = IDN_DOT.sub(".", text)
    text, back = _shield(text)
    # The engine's tags stay as they are; the text around them is scanned.
    parts = ENGINE_TAG.split(text)
    for i in range(0, len(parts), 2):
        parts[i] = _detect(parts[i], found)
    text = "".join(parts)
    if back:
        text = SHIELDS.sub(lambda m: back.get(m.group(0), m.group(0)), text)
    if cut:
        text = _cut_end(text, found)
    if cut_start:
        text = _cut_start(text, found)
    return text, found


def scrub(text: str, known: Iterable[str] = (), cut: bool = False,
          cut_start: bool = False) -> tuple[str, collections.Counter]:
    """[text] with every private value replaced by a placeholder, and how
    many of each kind were found. [known] are values this run already holds,
    such as the device's name and ids, which are replaced first. With [cut],
    the text may end inside a value, so its last word goes whatever it is
    (_cut_end); a version number or a plain word there goes too. With
    [cut_start], the text may start inside a value after Dart's ..., and the
    word glued to it goes the same way (_cut_start).

    The text as it is is scrubbed first. Then the scrubbed text is
    percent-decoded and scrubbed again, up to three times, so a value
    written with % escapes (%40198.51.100.7%3A443, a link inside a URL's
    query) goes too, and every placeholder of the first pass stays. Each
    pass counts only what the passes before it left, so the counts add up."""
    known = [v for v in known if v]
    out, found = _scrub_once(text, known, cut, cut_start)
    for _ in range(3):
        if "%" not in out:
            break
        decoded = urllib.parse.unquote(out, errors="replace")
        if decoded == out:
            break
        out, more = _scrub_once(decoded, known, cut, cut_start)
        found.update(more)
    return out, found


def findings(text: str, known: Iterable[str] = ()) -> collections.Counter:
    """How many private values of each kind [text] holds."""
    return scrub(text, known)[1]


def describe(found: collections.Counter) -> str:
    if not found:
        return "nothing private"
    return ", ".join(f"{n} {kind}" for kind, n in sorted(found.items()))


# ---------------------------------------------------------------------------
# Running tools, without showing their output unscrubbed
# ---------------------------------------------------------------------------


class KitError(Exception):
    """A step that cannot go on. The message is safe to print."""


class Tools:
    """The commands the kit runs. A test replaces [run]."""

    def __init__(self, known: Iterable[str] = ()):
        self.known = list(known)

    def run(self, cmd: list[str], *, stdin: str | None = None, timeout: float | None = None,
            check: bool = True) -> subprocess.CompletedProcess:
        try:
            done = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=timeout)
        except FileNotFoundError:
            raise KitError(f"{cmd[0]} is not installed on this Mac")
        except subprocess.TimeoutExpired:
            raise KitError(f"{self.name(cmd)} did not finish in {int(timeout or 0)} s")
        if check and done.returncode != 0:
            raise KitError(f"{self.name(cmd)} failed (exit {done.returncode}): {self.safe(done.stderr or done.stdout)}")
        return done

    def name(self, cmd: list[str]) -> str:
        words = [w for w in cmd[:3] if not w.startswith("-")]
        return " ".join(words[:3])

    def safe(self, text: str, limit: int = 400) -> str:
        """Tool output as it may be shown: scrubbed, one line, short."""
        clean, _ = scrub(" ".join((text or "").split()), self.known)
        return clean[:limit] or "no message"


@contextlib.contextmanager
def private_folder() -> Iterator[Path]:
    """A folder only this user can read, deleted at the end whatever
    happens, for raw material that holds private data."""
    path = Path(tempfile.mkdtemp(prefix="fortiva-kit-"))
    os.chmod(path, 0o700)
    try:
        yield path
    finally:
        _remove(path)


def _remove(path: Path) -> None:
    if not path.exists():
        return
    try:
        shutil.rmtree(path)
    except PermissionError:
        # A log archive written by sudo: give it back to this user first.
        subprocess.run(["sudo", "chown", "-R", str(os.getuid()), str(path)], check=False)
        shutil.rmtree(path, ignore_errors=True)


# ---------------------------------------------------------------------------
# Devices
# ---------------------------------------------------------------------------


class Device:
    """One iPhone or iPad. Its ids and name stay in this object: the kit uses
    them to run tools and never prints or writes them."""

    def __init__(self, identifier: str, udid: str, names: list[str], kind: str, model: str, ios: str,
                 transport: str, tunnel: str, paired: bool, developer_mode: str):
        self.identifier = identifier
        self.udid = udid
        self.names = [n for n in names if n]
        self.kind = kind
        self.model = model
        self.ios = ios
        self.transport = transport
        self.tunnel = tunnel
        self.paired = paired
        self.developer_mode = developer_mode

    @property
    def secrets(self) -> list[str]:
        """The values the scrubber replaces first. The name counts only when
        it is not a plain name such as "iPad", which would otherwise take
        every "iPad" out of the results."""
        out = [v for v in (self.identifier, self.udid) if v]
        plain = {"iphone", "ipad", "ipod", self.kind.lower(), self.model.lower()}
        for name in self.names:
            name = name.strip()
            if len(name) >= 4 and name.lower() not in plain and name not in out:
                out.append(name)
        return out

    @property
    def reachable(self) -> bool:
        return self.paired and self.tunnel != "unavailable"

    @property
    def connection(self) -> str:
        if not self.reachable:
            return "not reachable"
        return {"wired": "cable", "localNetwork": "network"}.get(self.transport, self.transport or "unknown")

    @property
    def slug(self) -> str:
        return re.sub(r"[^a-z0-9]+", "-", self.model.lower()).strip("-") or "device"

    def label(self) -> str:
        mode = f", Developer Mode {self.developer_mode}" if self.developer_mode else ""
        return f"{self.model}, iOS {self.ios}, {self.connection}{mode}"


def _get(d: dict, *path: str):
    for key in path:
        if not isinstance(d, dict):
            return None
        d = d.get(key)
    return d


def parse_devices(listing: dict) -> list[Device]:
    """The physical iPhones and iPads in `devicectl list devices` JSON."""
    out = []
    for d in _get(listing, "result", "devices") or []:
        hw = _get(d, "properties", "hardware") or d.get("hardwareProperties") or {}
        dev = d.get("deviceProperties") or {}
        conn = d.get("connectionProperties") or {}
        new_conn = _get(d, "properties", "connection") or {}
        if hw.get("reality") != "physical" or hw.get("platform") not in ("iOS", "iPadOS"):
            continue
        ios = (_get(d, "properties", "software", "osVersionNumber", "stringValue")
               or dev.get("osVersionNumber") or "unknown")
        out.append(Device(
            identifier=d.get("identifier") or "",
            udid=hw.get("udid") or _get(d, "hardwareProperties", "udid") or "",
            names=[dev.get("name") or "", _get(d, "properties", "state", "name") or ""],
            kind=hw.get("deviceType") or "device",
            model=hw.get("marketingName") or hw.get("productType") or "unknown model",
            ios=str(ios),
            transport=new_conn.get("transportType") or conn.get("transportType") or "",
            tunnel=conn.get("tunnelState") or new_conn.get("state") or "",
            paired=(conn.get("pairingState") or new_conn.get("pairingState")) == "paired",
            developer_mode=dev.get("developerModeStatus") or "",
        ))
    return sorted(out, key=lambda x: (x.kind, x.model, x.ios))


def list_devices(tools: Tools) -> list[Device]:
    with private_folder() as tmp:
        target = tmp / "devices.json"
        tools.run(["xcrun", "devicectl", "list", "devices", "--quiet", "--json-output", str(target)], timeout=60)
        return parse_devices(json.loads(target.read_text()))


def pick_device(devices: list[Device], pick: int | None) -> Device:
    if pick is not None:
        if not 1 <= pick <= len(devices):
            raise KitError(f"--pick {pick}: this Mac sees {len(devices)} iPhones and iPads")
        device = devices[pick - 1]
        if not device.reachable:
            raise KitError(f"{device.label()}: connect it by cable and unlock it")
        return device
    reachable = [d for d in devices if d.reachable]
    if len(reachable) == 1:
        return reachable[0]
    if not reachable:
        raise KitError("no iPhone or iPad is reachable: connect one by cable, unlock it and tap Trust")
    raise KitError("more than one device is reachable; choose one with --pick (see: kit.py devices)")


def device_table(devices: list[Device]) -> str:
    if not devices:
        return "No iPhone or iPad. Connect one by cable, unlock it and tap Trust."
    return "\n".join(f"  {i}. {d.label()}" for i, d in enumerate(devices, 1))


# ---------------------------------------------------------------------------
# The results folder
# ---------------------------------------------------------------------------


def results_folder(out: Path, device: Device, today: dt.date | None = None) -> Path:
    """The day's folder for this device, readable by this user only. A
    folder given with --out that exists already keeps its own mode."""
    if not out.exists():
        out.mkdir(parents=True, mode=0o700)
    folder = out / f"{(today or dt.date.today()).isoformat()}-{device.slug}"
    folder.mkdir(exist_ok=True)
    os.chmod(folder, 0o700)
    return folder


def fill_template(template: str, values: dict[str, str]) -> str:
    for key, value in values.items():
        template = template.replace("{" + key + "}", value)
    return template


def ensure_results(tools: Tools, folder: Path, device: Device, configuration: str) -> Path:
    results = folder / "results.md"
    if results.exists():
        return results
    commit = tools.run(["git", "-C", str(REPO), "rev-parse", "--short=12", "HEAD"], check=False).stdout.strip()
    xcode = tools.run(["xcodebuild", "-version"], check=False).stdout.strip().splitlines()
    template = TEMPLATE.read_text() if TEMPLATE.exists() else PLAIN_TEMPLATE
    text = fill_template(template, {
        "date": dt.date.today().isoformat(),
        "commit": commit or "unknown",
        "xcode": xcode[0].replace("Xcode ", "") if xcode else "unknown",
        "configuration": configuration,
        "model": device.model,
        "kind": device.kind,
        "ios": device.ios,
    })
    clean, _ = scrub(text, device.secrets)
    results.write_text(clean)
    os.chmod(results, 0o600)
    return results


def append_results(results: Path, title: str, lines: list[str], known: Iterable[str]) -> None:
    """Adds a block under "Collected by the kit", scrubbed once more."""
    stamp = dt.datetime.now().strftime("%Y-%m-%d %H:%M")
    block = "\n".join([f"### {title}, {stamp}", ""] + [f"- {line}" for line in lines]) + "\n"
    block, _ = scrub(block, known)
    text = results.read_text()
    if "## Collected by the kit" not in text:
        text = text.rstrip() + "\n\n## Collected by the kit\n"
    results.write_text(text.rstrip() + "\n\n" + block)


def write_private(path: Path, text: str) -> None:
    path.write_text(text)
    os.chmod(path, 0o600)


# ---------------------------------------------------------------------------
# Footprint over time
# ---------------------------------------------------------------------------


class Sample:
    """One memory reading of a process: its footprint, or the Go heap inside
    the extension. A pid below 0 is a reading the app passed on."""

    __slots__ = ("seconds", "process", "pid", "mib", "kind")

    def __init__(self, seconds: float, process: str, pid: int, mib: float, kind: str = "footprint"):
        self.seconds = seconds
        self.process = process
        self.pid = pid
        self.mib = mib
        self.kind = kind


def parse_activity_export(stream, wanted: Iterable[str] = OUR_PROCESSES) -> list[Sample]:
    """The Memory column (phys_footprint) of [wanted] processes from an
    `xctrace export` of the activity-monitor-process-live table, read as a
    stream so a 30 minute trace of every process does not fill memory.

    The export writes a value once with an id and refers to it later with
    ref, so every id is kept as (text, fmt)."""
    wanted = set(wanted)
    ids: dict[str, tuple[str | None, str | None]] = {}
    columns: list[str] = []
    samples: list[Sample] = []
    node = None
    for event, el in ET.iterparse(stream, events=("start", "end")):
        if event == "start":
            if el.tag == "node":
                node = el
            continue
        ident = el.get("id")
        if ident is not None:
            ids[ident] = (el.text, el.get("fmt"))
        if el.tag == "schema":
            columns = [c.findtext("mnemonic") or "" for c in el.findall("col")]
        elif el.tag == "row":
            cells = list(el)
            row: dict[str, tuple[str | None, str | None]] = {}
            for column, cell in zip(columns, cells):
                ref = cell.get("ref")
                if cell.tag == "sentinel":
                    continue
                row[column] = ids.get(ref, (None, None)) if ref else (cell.text, cell.get("fmt"))
            process_fmt = (row.get("process") or (None, None))[1] or ""
            name, _, rest = process_fmt.rpartition(" (")
            if name in wanted:
                start = (row.get("start") or (None, None))[0]
                memory = (row.get("memory-physical-footprint") or (None, None))[0]
                pid_text = rest.rstrip(")")
                if start is not None and memory is not None:
                    samples.append(Sample(int(start) / 1e9, name, int(pid_text) if pid_text.isdigit() else 0,
                                          round(int(memory) / 1048576, 1)))
            el.clear()
            if node is not None:
                with contextlib.suppress(ValueError):
                    node.remove(el)
    return samples


# The memory lines of the checks-and-memory change (design PR 14). The
# extension writes its Go heap every 10 seconds while connected; the
# footprint itself is what Instruments reads, and its peak since the start
# is in the extension's record. The app writes the footprint, its peak and
# the Go heap once a heartbeat while it is open.
GO_HEAP_LINE = re.compile(r"^go heap (\d+(?:\.\d+)?) MiB, peak (\d+(?:\.\d+)?) MiB, goroutines (\d+)$")
_MIB = r"(\d+(?:\.\d+)?|\?)"
APP_MEMORY_LINE = re.compile(rf"tunnel memory: footprint {_MIB} MiB, peak {_MIB} MiB; Go heap {_MIB} MiB")
LOG_TIME_FORMATS = ("%Y-%m-%d %H:%M:%S.%f%z", "%Y-%m-%d %H:%M:%S%z")


def parse_log_time(text: str) -> dt.datetime | None:
    for fmt in LOG_TIME_FORMATS:
        with contextlib.suppress(ValueError):
            return dt.datetime.strptime(text, fmt)
    return None


def log_events(ndjson: Iterable[str]) -> Iterator[dict]:
    """The log events in `log show --style ndjson` output."""
    for line in ndjson:
        line = line.strip()
        if not line.startswith("{"):
            continue
        with contextlib.suppress(ValueError):
            event = json.loads(line)
            if event.get("eventType", "logEvent") == "logEvent":
                yield event


def process_of(event: dict) -> str:
    return Path(event.get("processImagePath") or "").name or str(event.get("process") or "")


def sender_of(event: dict) -> str:
    return Path(event.get("senderImagePath") or "").name


class Memory:
    """What the log says about the extension's memory, in seconds from
    [origin], the time of the first line."""

    def __init__(self) -> None:
        self.origin: dt.datetime | None = None
        self.heap: list[Sample] = []
        self.footprint: list[Sample] = []
        self.footprint_peak: float | None = None
        self.asleep: list[tuple[float, float]] = []


def timed(events: Iterable[dict]) -> list[tuple[dt.datetime, dict]]:
    out = []
    for event in events:
        when = parse_log_time(event.get("timestamp") or "")
        if when is not None:
            out.append((when, event))
    out.sort(key=lambda pair: pair[0])
    return out


def sleep_spans(events: Iterable[dict], origin: dt.datetime) -> list[tuple[float, float]]:
    """When the phone slept, from the extension's "sleep" and "wake" lines,
    in seconds from [origin]. A sleep with no wake lasts to the end."""
    spans = []
    since = None
    for when, event in timed(events):
        if process_of(event) != EXTENSION_PROCESS:
            continue
        message = (event.get("eventMessage") or "").strip()
        seconds = (when - origin).total_seconds()
        if message == "sleep" and since is None:
            since = seconds
        elif message == "wake" and since is not None:
            spans.append((since, seconds))
            since = None
    if since is not None:
        spans.append((since, float("inf")))
    return spans


def memory_from_log(events: list[dict]) -> Memory:
    """The extension's Go heap lines, the app's memory lines and the
    phone's sleeps."""
    mem = Memory()
    lines = timed(events)
    if not lines:
        return mem
    mem.origin = lines[0][0]
    for when, event in lines:
        seconds = (when - mem.origin).total_seconds()
        message = (event.get("eventMessage") or "").strip()
        process = process_of(event)
        if process == EXTENSION_PROCESS:
            m = GO_HEAP_LINE.match(message)
            if m:
                mem.heap.append(Sample(seconds, EXTENSION_PROCESS, int(event.get("processID") or 0),
                                       float(m.group(1)), "go heap"))
        elif process == APP_PROCESS:
            m = APP_MEMORY_LINE.search(message)
            if m and m.group(1) != "?":
                mem.footprint.append(Sample(seconds, EXTENSION_PROCESS, -1, float(m.group(1))))
            if m and m.group(2) != "?":
                mem.footprint_peak = max(mem.footprint_peak or 0.0, float(m.group(2)))
    mem.asleep = sleep_spans(events, mem.origin)
    return mem


def slept_through(start: float, end: float, asleep: Iterable[tuple[float, float]], allowed: float) -> bool:
    """Whether sleep explains a stretch with no reading: each part of it
    while the phone was awake is [allowed] seconds or shorter. The readings
    stop at a sleep, and the next one comes up to 10 s after the wake."""
    awake_from = start
    for sleep, wake in sorted(asleep):
        if wake <= start or sleep >= end:
            continue
        if sleep - awake_from > allowed:
            return False
        awake_from = max(awake_from, wake)
    return end - awake_from <= allowed


def summarise(samples: list[Sample], process: str, gap_seconds: float = 30.0,
              recorded_seconds: float | None = None, asleep: Iterable[tuple[float, float]] = ()) -> dict:
    """What a series says: peak, mean, last, how often the process started
    again, how long it was missing while the phone was awake, and how long
    the phone slept between readings."""
    mine = [s for s in samples if s.process == process and s.pid >= 0]
    if not mine:
        return {"process": process, "samples": 0}
    mine.sort(key=lambda s: s.seconds)
    asleep = list(asleep)
    runs = []
    for s in mine:
        if not runs or runs[-1] != s.pid:
            runs.append(s.pid)
    peak = max(mine, key=lambda s: s.mib)
    missing = slept = 0.0
    for a, b in zip(mine, mine[1:]):
        gap = b.seconds - a.seconds
        if gap <= gap_seconds:
            continue
        if slept_through(a.seconds, b.seconds, asleep, gap_seconds):
            slept += gap
        else:
            missing += gap
    span = mine[-1].seconds - mine[0].seconds
    out = {
        "process": process,
        "reading": mine[0].kind,
        "samples": len(mine),
        "minutes": round(span / 60, 1),
        "peak_mib": peak.mib,
        "peak_minute": round(peak.seconds / 60, 1),
        "mean_mib": round(sum(s.mib for s in mine) / len(mine), 1),
        "last_mib": mine[-1].mib,
        "runs": len(runs),
        "missing_minutes": round(missing / 60, 1),
        "asleep_minutes": round(slept / 60, 1),
    }
    if recorded_seconds:
        out["recorded_minutes"] = round(recorded_seconds / 60, 1)
    return out


def log_summary(mem: Memory, record: dict) -> dict:
    """The verdict's input from the log and the record. The Go heap lines
    give the runs and the stretches with no reading; the footprint peak is
    the highest of the record's and of the app's lines."""
    summary = summarise(mem.heap, EXTENSION_PROCESS, asleep=mem.asleep)
    if not summary.get("samples"):
        summary["why"] = ("the extension wrote no memory line. Its lines come with design PR 14 (checks and "
                          "memory); until that is in the build, run footprint with Instruments")
        return summary
    summary["heap_peak_mib"] = summary["peak_mib"]
    peaks, sources = [], []
    if mem.footprint_peak is not None:
        peaks.append(mem.footprint_peak)
        sources.append("the app's lines")
    if isinstance(record.get("footprint_peak_mib"), (int, float)):
        peaks.append(float(record["footprint_peak_mib"]))
        sources.append("the extension's record")
    summary["peak_mib"] = max(peaks) if peaks else None
    summary["peak_source"] = " and ".join(sources) or "no source"
    return summary


def verdict(summary: dict) -> str:
    """Pass or fail against design section 2.19, for the extension."""
    if not summary.get("samples"):
        return "no reading: " + summary.get("why", "the extension was not running, or the source has no lines")
    reasons = []
    peak = summary.get("peak_mib")
    if peak is None:
        reasons.append("no footprint reading: the extension's record could not be read")
    elif peak >= PASS_MARK_MIB:
        reasons.append(f"peak {peak} MiB is not under {PASS_MARK_MIB:g}")
    if summary["runs"] > 1:
        reasons.append(f"the extension started {summary['runs'] - 1} more time(s): iOS may have ended it")
    if summary["missing_minutes"] > 0:
        reasons.append(f"no reading for {summary['missing_minutes']} min while the phone was awake")
    recorded = summary.get("recorded_minutes")
    if recorded and summary["minutes"] < recorded - 1:
        reasons.append(f"readings cover {summary['minutes']} of {recorded} min: was the tunnel connected throughout?")
    if reasons:
        return "FAIL: " + "; ".join(reasons)
    slept = f", asleep {summary['asleep_minutes']} min" if summary.get("asleep_minutes") else ""
    return f"pass: peak {peak} MiB, under {PASS_MARK_MIB:g}, one run{slept}"


def summary_line(summary: dict) -> str:
    if not summary.get("samples"):
        return f"{summary['process']}: no reading"
    heap = summary.get("reading") == "go heap"
    peak = summary.get("heap_peak_mib", summary["peak_mib"]) if heap else summary["peak_mib"]
    line = (f"{summary['process']}: {summary['samples']} {'Go heap' if heap else 'footprint'} readings over "
            f"{summary['minutes']} min, peak {peak} MiB at minute {summary['peak_minute']}, "
            f"mean {summary['mean_mib']}, last {summary['last_mib']}, runs {summary['runs']}, "
            f"missing {summary['missing_minutes']} min")
    if summary.get("asleep_minutes"):
        line += f", asleep {summary['asleep_minutes']} min"
    if heap and "peak_source" in summary:
        footprint = summary.get("peak_mib")
        line += f"; footprint peak {'unknown' if footprint is None else footprint} MiB ({summary['peak_source']})"
    return line


def samples_csv(samples: list[Sample]) -> str:
    lines = ["seconds,minute,process,run,reading,mib"]
    run_of: dict[tuple[str, int], int] = {}
    for s in sorted(samples, key=lambda s: (s.process, s.seconds)):
        run = ""
        if s.pid >= 0:
            if (s.process, s.pid) not in run_of:
                run_of[(s.process, s.pid)] = sum(1 for k in run_of if k[0] == s.process) + 1
            run = str(run_of[(s.process, s.pid)])
        lines.append(f"{s.seconds:.1f},{s.seconds / 60:.1f},{s.process},{run},{s.kind},{s.mib}")
    return "\n".join(lines) + "\n"


def record_instruments(tools: Tools, device: Device, minutes: float,
                       tmp: Path) -> tuple[list[Sample], float, dt.datetime]:
    """Records every process with Instruments' Activity Monitor, then keeps
    only our two. The trace holds the device's name, its id and every
    process on it, so it stays in [tmp]."""
    trace = tmp / "footprint.trace"
    cmd = ["xcrun", "xctrace", "record", "--template", "Activity Monitor", "--device", device.udid,
           "--all-processes", "--time-limit", f"{int(minutes * 60)}s", "--output", str(trace), "--no-prompt"]
    print(f"Recording {minutes:g} min with Instruments (Activity Monitor). Ctrl-C ends it early and keeps what it has.")
    started = dt.datetime.now(dt.timezone.utc)
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        for line in proc.stdout:  # type: ignore[union-attr]
            print("  " + tools.safe(line, 200))
        proc.wait()
    except KeyboardInterrupt:
        print("  stopping; Instruments saves the trace")
        proc.wait()
    recorded = (dt.datetime.now(dt.timezone.utc) - started).total_seconds()
    if not trace.exists():
        raise KitError("Instruments saved no trace (is the device unlocked, with Developer Mode on?)")
    print("Reading the trace (a few minutes for 30 min of every process)")
    errors = tmp / "export.err"
    with errors.open("wb") as err:
        export = subprocess.Popen(
            ["xcrun", "xctrace", "export", "--input", str(trace), "--xpath",
             '/trace-toc/run[@number="1"]/data/table[@schema="activity-monitor-process-live"]'],
            stdout=subprocess.PIPE, stderr=err)
        try:
            samples = parse_activity_export(export.stdout)
        except ET.ParseError:
            samples = []
        export.wait()
    if export.returncode != 0:
        raise KitError(f"xctrace export failed: {tools.safe(errors.read_text(errors='replace'))}")
    return samples, recorded, started


def log_archive(tools: Tools, device: Device, minutes: float, tmp: Path) -> Path:
    """The device's unified log of our two processes for the last [minutes],
    as a log archive in [tmp]. `log collect` asks for this Mac's password
    (it needs sudo). libimobiledevice's idevicesyslog is the fallback."""
    archive = tmp / "device.logarchive"
    last = f"{max(1, int(minutes + 0.999))}m"
    print("Reading the device's log for our two processes. macOS asks for this Mac's password (sudo log collect).")
    first = subprocess.run(["sudo", "/usr/bin/log", "collect", "--device-udid", device.udid, "--last", last,
                            "--predicate", LOG_PREDICATE, "--output", str(archive)],
                           capture_output=True, text=True)
    subprocess.run(["sudo", "chown", "-R", str(os.getuid()), str(tmp)], capture_output=True)
    if first.returncode == 0 and archive.exists():
        return archive
    reason = tools.safe(first.stderr or first.stdout, 200)
    print(f"  log collect did not work ({reason}); trying idevicesyslog")
    tar_path = tmp / "device-log.tar"
    tools.run(["idevicesyslog", "-u", device.udid, "archive", str(tar_path), "--age-limit", str(int(minutes * 60))],
              timeout=600)
    archive.mkdir()
    with tarfile.open(tar_path) as tar:
        for member in tar.getmembers():
            target = (archive / member.name).resolve()
            if not str(target).startswith(str(archive.resolve())) or member.issym() or member.islnk():
                raise KitError("the log archive holds a path outside its folder; not read")
        tar.extractall(archive)
    tar_path.unlink()
    return archive


def show_log(tools: Tools, archive: Path) -> list[dict]:
    done = tools.run(["/usr/bin/log", "show", "--archive", str(archive), "--style", "ndjson", "--info",
                      "--predicate", LOG_PREDICATE], timeout=600)
    return list(log_events(done.stdout.splitlines()))


def cmd_footprint(args, tools: Tools) -> int:
    device = pick_device(list_devices(tools), args.pick)
    tools.known = device.secrets
    folder = results_folder(args.out, device)
    results = ensure_results(tools, folder, device, args.configuration)
    notes: list[str] = []
    with private_folder() as tmp:
        if args.via == "instruments":
            samples, recorded, started = record_instruments(tools, device, args.minutes, tmp)
            source = "Instruments, Activity Monitor (phys_footprint)"
            # Instruments records while the test runs, so the extension
            # should be there throughout.
            ext = summarise(samples, EXTENSION_PROCESS, recorded_seconds=recorded)
            if ext.get("missing_minutes") and not args.no_logs:
                # A locked phone sleeps, and nothing is read while it does.
                # The extension's sleep and wake lines tell such a stretch.
                print("Some minutes have no reading. Reading the extension's sleep and wake lines from the device's log.")
                try:
                    events = show_log(tools, log_archive(tools, device, recorded / 60 + 2, tmp))
                    ext = summarise(samples, EXTENSION_PROCESS, recorded_seconds=recorded,
                                    asleep=sleep_spans(events, started))
                except KitError as e:
                    notes.append(f"Sleep and wake: could not read the log ({e})")
        else:
            # A log window can start before the test did, so the readings
            # need not cover all of it.
            mem = memory_from_log(show_log(tools, log_archive(tools, device, args.minutes, tmp)))
            record = fetch_record(tools, device, tmp)
            samples = mem.heap + mem.footprint
            recorded = args.minutes * 60
            source = "the extension's memory lines in the unified log, and its record"
            ext = log_summary(mem, record)
    stamp = dt.datetime.now().strftime("%H%M")
    csv_path = folder / f"footprint-{args.label or stamp}.csv"
    write_private(csv_path, samples_csv(samples))
    lines = [f"Source: {source}, about {recorded / 60:.0f} min", summary_line(ext), f"Verdict: {verdict(ext)}"]
    lines += notes
    if args.via == "instruments":
        lines.append(summary_line(summarise(samples, APP_PROCESS)))
    lines.append(f"Every reading: {csv_path.name}")
    append_results(results, f"{args.label or 'M1'} footprint", lines, device.secrets)
    print("\n".join(lines))
    print(f"Written to {results}")
    return 0 if verdict(ext).startswith("pass") else 1


# ---------------------------------------------------------------------------
# The extension's record (state.json in the app group)
# ---------------------------------------------------------------------------

RECORD_WORDS = ("state", "step", "reason", "stop_reason", "self_check")
# The Go heap fields come with design PR 14 (checks and memory), the
# tunnel's own check with design PR 19 (Shared/SelfCheck.swift), and the
# trims and the core's TCP counts with issue #524.
RECORD_NUMBERS = ("v", "start_id", "stop_code", "footprint_mib", "footprint_peak_mib", "go_heap_mib",
                  "go_heap_peak_mib", "goroutines", "self_checks", "self_stalls", "self_check_ms",
                  "trims", "trim_closed", "tcp_open", "syn_refused", "limit_closed", "updated_ms")
WORD = re.compile(r"^[a-z][a-z0-9_]{0,31}$")
STOP_CODES = {
    0: "none", 1: "the person stopped it", 2: "the provider failed", 3: "no network",
    4: "the network changed for good", 5: "the provider was turned off", 6: "authentication cancelled",
    7: "configuration failed", 8: "idle timeout", 9: "configuration turned off",
    10: "configuration removed", 11: "another configuration took over", 12: "the user logged out",
    13: "the user switched", 14: "connection failed", 15: "sleep", 16: "app update",
    17: "internal error",
}


def read_record(text: str) -> dict:
    """Only the fields TunnelRecord writes, and only words and numbers."""
    try:
        raw = json.loads(text)
    except ValueError:
        return {"error": "state.json is not JSON"}
    if not isinstance(raw, dict):
        return {"error": "state.json is not an object"}
    out: dict = {}
    for key in RECORD_WORDS:
        value = raw.get(key)
        if isinstance(value, str) and WORD.match(value):
            out[key] = value
    for key in RECORD_NUMBERS:
        value = raw.get(key)
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            out[key] = value
    if raw.get("last_crash") is True:
        out["last_crash"] = True
    return out


def record_lines(record: dict, now: dt.datetime | None = None) -> list[str]:
    if "error" in record:
        return [f"Extension record: {record['error']}"]
    if not record:
        return ["Extension record: none (the tunnel has not started on this build)"]
    now = now or dt.datetime.now(dt.timezone.utc)
    line = f"Extension record: {record.get('state', 'unknown')}"
    if record.get("step"):
        line += f", failed:{record['step']}:{record.get('reason', '')}"
    if "stop_code" in record:
        code = record["stop_code"]
        line += f", stop code {code} ({STOP_CODES.get(code, 'other')})"
        line += f", reported as {record.get('stop_reason') or 'no reason (a stop the person made)'}"
    lines = [line]
    if "footprint_peak_mib" in record:
        lines.append(f"Extension memory: now {record.get('footprint_mib', '?')} MiB, "
                     f"peak since this start {record['footprint_peak_mib']} MiB")
    if "go_heap_peak_mib" in record:
        lines.append(f"Go heap in the extension: now {record.get('go_heap_mib', '?')} MiB, "
                     f"peak since this start {record['go_heap_peak_mib']} MiB, "
                     f"goroutines {record.get('goroutines', '?')}")
    if "trims" in record:
        lines.append(f"Memory trims: {record['trims']}, which closed {record.get('trim_closed', 0)} connections")
    if "tcp_open" in record:
        lines.append(f"TCP connections through the tunnel: {record['tcp_open']} open at the last reading, "
                     f"{record.get('syn_refused', 0)} SYNs dropped at the limit (retries included), "
                     f"{record.get('limit_closed', 0)} idle ones closed near it")
    if record.get("last_crash"):
        lines.append("The core ended the extension's previous run with a crash")
    if "self_checks" in record:
        line = (f"The tunnel's own checks while the app was away: {record['self_checks']}, "
                f"stalled {record.get('self_stalls', 0)}, last {record.get('self_check', 'unknown')}")
        if isinstance(record.get("self_check_ms"), (int, float)):
            when = dt.datetime.fromtimestamp(record["self_check_ms"] / 1000, dt.timezone.utc)
            line += f" at {when.astimezone().strftime('%H:%M')} ({(now - when).total_seconds() / 60:.0f} min ago)"
        lines.append(line)
    for key, label in (("start_id", "Started"), ("updated_ms", "Last written")):
        if key in record:
            when = dt.datetime.fromtimestamp(record[key] / 1000, dt.timezone.utc)
            minutes = (now - when).total_seconds() / 60
            lines.append(f"{label}: {when.astimezone().strftime('%Y-%m-%d %H:%M')} ({minutes:.0f} min ago)")
    return lines


def fetch_record(tools: Tools, device: Device, tmp: Path) -> dict:
    target = tmp / "state.json"
    done = tools.run(["xcrun", "devicectl", "device", "copy", "from", "--device", device.identifier,
                      "--domain-type", "appGroupDataContainer", "--domain-identifier", APP_GROUP,
                      "--source", "state.json", "--destination", str(target), "--quiet"],
                     timeout=120, check=False)
    if done.returncode != 0 or not target.exists():
        return {"error": f"could not copy it ({tools.safe(done.stderr or done.stdout, 160)})"}
    return read_record(target.read_text(errors="replace"))


# ---------------------------------------------------------------------------
# Crash and memory reports
# ---------------------------------------------------------------------------

REPORT_KINDS = {"298": "memory event (jetsam)", "309": "crash"}
REPORT_TIME_FORMATS = ("%Y-%m-%d %H:%M:%S.%f %z", "%Y-%m-%d %H:%M:%S %z")


def parse_report(text: str) -> tuple[dict, dict]:
    """An .ips file: a JSON header line, then a JSON body."""
    first, _, rest = text.partition("\n")
    try:
        header = json.loads(first)
    except ValueError:
        header = {}
    try:
        body = json.loads(rest) if rest.strip() else {}
    except ValueError:
        body = {}
    return header if isinstance(header, dict) else {}, body if isinstance(body, dict) else {}


def report_time(header: dict) -> dt.datetime | None:
    for fmt in REPORT_TIME_FORMATS:
        with contextlib.suppress(ValueError, TypeError):
            return dt.datetime.strptime(header.get("timestamp", ""), fmt)
    return None


def summarise_report(text: str, since: dt.datetime | None = None) -> list[str]:
    """What a report says about our two processes, as words and numbers.
    Never its incident id, the device's key, frames or paths."""
    header, body = parse_report(text)
    when = report_time(header)
    if since and when and when < since:
        return []
    kind = REPORT_KINDS.get(str(header.get("bug_type")), f"report type {header.get('bug_type')}")
    stamp = when.astimezone().strftime("%H:%M") if when else "unknown time"
    out = []
    if str(header.get("bug_type")) == "298":
        page = (_get(body, "memoryStatus", "pageSize") or body.get("pageSize") or 16384)
        largest = body.get("largestProcess")
        for p in body.get("processes") or []:
            if p.get("name") not in OUR_PROCESSES:
                continue
            resident = round((p.get("rpages") or 0) * page / 1048576, 1)
            most = round((p.get("lifetimeMax") or 0) * page / 1048576, 1)
            reason = p.get("reason")
            line = f"{stamp} {kind}: {p['name']} resident {resident} MiB, highest {most} MiB"
            line += f", ENDED: {reason}" if reason else ", not ended"
            if largest == p.get("name"):
                line += ", the largest process"
            out.append(line)
        return out
    name = header.get("app_name") or header.get("name") or body.get("procName")
    if name not in OUR_PROCESSES:
        return []
    exception = body.get("exception") or {}
    termination = body.get("termination") or {}
    detail = ", ".join(str(x) for x in (
        exception.get("type"), exception.get("signal"),
        termination.get("namespace") and f"namespace {termination.get('namespace')}",
        termination.get("indicator"),
    ) if x)
    version = header.get("app_version") or _get(body, "bundleInfo", "CFBundleShortVersionString") or ""
    build = header.get("build_version") or _get(body, "bundleInfo", "CFBundleVersion") or ""
    release = f" {version} ({build})" if version or build else ""
    out.append(f"{stamp} {kind}: {name}{release} {detail}".rstrip())
    return out


def fetch_reports(tools: Tools, device: Device, tmp: Path, since: dt.datetime) -> list[str]:
    folder = tmp / "reports"
    folder.mkdir()
    done = tools.run(["idevicecrashreport", "-u", device.udid, "-e", "-k", str(folder)], timeout=300, check=False)
    if done.returncode != 0:
        done = tools.run(["xcrun", "devicectl", "device", "copy", "from", "--device", device.identifier,
                          "--domain-type", "systemCrashLogs", "--source", "/", "--destination", str(folder),
                          "--quiet"], timeout=300, check=False)
        if done.returncode != 0:
            return [f"Reports: could not copy them ({tools.safe(done.stderr or done.stdout, 160)})"]
    lines = []
    for path in sorted(folder.rglob("*.ips")):
        with contextlib.suppress(OSError):
            lines += summarise_report(path.read_text(errors="replace"), since)
    return lines or ["Reports: no crash and no memory event of tunnel-ext or Runner in this window"]


# ---------------------------------------------------------------------------
# Logs: the tunnel's life, and whether anything private is in them
# ---------------------------------------------------------------------------

# The extension's fixed lines (PacketTunnelProvider.swift). "kept the end of
# the last start" is a start that found the last tunnel ended with no stop, as
# when iOS ended the extension and Connect On Demand started it again. The
# "self check" lines are the tunnel's own checks that fetched while the app
# was away (design PR 19), with the counts for this tunnel, and a check that
# the phone's sleep ended. The "on demand" lines are what the extension did
# with Connect On Demand (OnDemandSwitch): at a stop the person made, turned
# it off (a stop from outside the app, such as the switch in Settings) or
# found it off already (the app's own stop); after a start the app did not
# make, turned it on (the Settings switch, Control Center, Shortcuts) or
# found it on already (Connect On Demand's own start); or could not read or
# save it, or dropped a save whose start or stop was over. "network changed
# N" is a path that did the network-change work, with what changed as a
# number (NETWORK_WORDS); older builds write it with no number. "network
# unchanged N times" counts the paths of the same network since the last
# such line. kit_test checks that these patterns match every os_log line of
# the extension except the memory lines.
LIFE_LINES = re.compile(r"^(?:start|start failed|connected|ipv6-only network|network changed(?: \d+)?"
                        r"|network unchanged \d+ times|sleep|wake"
                        r"|doors ready: \d+|stop \d+|kept the end of the last start"
                        r"|on demand off after stop \d+|on demand already off at stop \d+"
                        r"|on demand on after a start outside the app|on demand already on at start"
                        r"|on demand (?:load|save) failed, code -?\d+|on demand save took too long"
                        r"|on demand not changed: (?:no configuration|a newer start or stop)"
                        r"|self check passed, checks \d+|self check stalled, stalls \d+ of \d+"
                        r"|self check not run|self check ended at sleep)$")
# What changed in a "network changed N" line: a bit for each word, in this
# order (PathKey.words in ios/Shared/PathFacts.swift, which kit_test reads).
NETWORK_WORDS = ("first", "status", "interfaces", "addresses", "ipv4", "ipv6", "dns", "expensive",
                 "constrained", "back")
NETWORK_CHANGED = re.compile(r"^network changed(?: (\d+))?$")
NETWORK_UNCHANGED = re.compile(r"^network unchanged (\d+) times$")
# The app's fixed lines (ios/Runner): what its check for another VPN read
# (NetworkFacts.vpnInterfaceIsUp, which the channel's otherVpn answers from
# while our tunnel is down), with how many interfaces of each kind it saw,
# and each error the channel sent for a connect (TunnelErrors), with its
# code word and its NEVPNError code, and each decision about Connect On
# Demand (1 on, 0 off) with the number of the event behind it
# (OnDemand.Event.number in TunnelManager.swift). The "restart" lines are
# the app's own start after iOS stopped the tunnel for an internal error
# (stop 17): decided, connected, failed (with iOS's error code when the
# start was refused), or skipped with the number of why (RestartSkip). The
# launch or a resume writes "on demand wish N from iOS" when it takes iOS's
# switch over the wish it kept (OnDemand.launchWish), and "on demand wish 1
# after a start outside the app" when it sees a start it did not make
# connected (takeWish). A connect or account deletion
# writes "reload after stop failed" when it could not load the configuration
# again after its stop. The "status" and "start ... at the check" lines are
# the statuses the app leaves out while a start waits or the tunnel is up
# (clients PR #602). "slot taken for a tap" is a tap that chose our
# configuration while another app's VPN held the slot (takeSlot), and
# "choosing ours failed" is iOS's error code when that save failed. kit_test
# checks that these patterns match every os_log line of ios/Runner.
APP_LINES = re.compile(r"^(?:other vpn: (?:yes|no); scoped interfaces: tun \d+, ipsec \d+, ppp \d+, tap \d+, other \d+"
                       r"|other vpn: unknown|slot taken for a tap|choosing ours failed, code -?\d+"
                       r"|channel error [A-Z_]+(?: while saving)?: "
                       r"(?:NEVPNErrorDomain code=-?\d+|another domain, code -?\d+)"
                       r"|on demand [01] after event \d+|on demand save failed, code -?\d+"
                       r"|on demand wish (?:[01] from iOS|1 after a start outside the app)"
                       r"|reload after stop failed, code -?\d+"
                       r"|restart after stop \d+|restart connected|restart failed(?:, code -?\d+)?"
                       r"|restart skipped \d+"
                       r"|start (?:connected|down) at the check"
                       r"|status -?\d+ (?:before the start left to the check"
                       r"|of another connection left out (?:during a start|while ours is up)"
                       r"|the app holds already left out|the start's connection does not say left to the check))$")
# NetworkExtension's error, as the app's channel words it ("[NEVPNErrorDomain]
# code=5"), as its channel error line does ("NEVPNErrorDomain code=5"), and
# as an NSError prints it ("Domain=NEVPNErrorDomain Code=5").
VPN_ERROR = re.compile(r"NEVPNErrorDomain\W{0,3}[Cc]ode\s*=\s*(\d+)")
VPN_ERROR_NAMES = {
    1: "configurationInvalid", 2: "configurationDisabled", 3: "connectionFailed", 4: "configurationStale",
    5: "configurationReadWriteFailed", 6: "configurationUnknown",
}


# iOS keeps only the first 1024 bytes of a log line's text (os/log.h), and
# Flutter writes each Dart line as one such text. So a line of 1000 bytes
# or more may end inside a value; the room below 1024 is for a character
# of several bytes that the cut split.
LOG_LINE_CUT = 1000
# Dart's FormatException puts the text it could not read on the line after
# its own, 78 characters of it at most, with ... where it cut the text.
DART_SLICE = 78
DART_REPORT = re.compile(r"FormatException: .*\(at (?:line \d+, )?character \d+\)\s*$")


def _open_quote(line: str) -> bool:
    """Whether a line ends inside a quote it opened, as JSON cut short does
    ({"v6":"2001:db8) and a quoted name cut short does (lookup:
    'door.example.c)."""
    if len(re.findall(r'(?<!\\)(?:\\\\)*"', line)) % 2:
        return True
    return bool(re.search(r"(?:^|[\s(\[{=:,])'[^'\s]+$", line))


def _cut_sides(line: str, before: str) -> tuple[bool, bool]:
    """Whether a log line may start and end inside a value. [before] is the
    line the same binary wrote before it.

    A line that ends inside a quote it opened may end inside a value.

    A line Dart cut from a text it could not read (DART_SLICE) may start
    inside a value after its ..., and may end inside one: at its ..., or
    at the end of a text that was itself cut short. Such a line follows
    FormatException's own line, or is 78 characters long with ... at an
    end, or starts with ... glued to a word."""
    text = line.split("flutter: ", 1)[-1]
    start = bool(re.match(r"\.\.\.\S", text))
    sliced = len(text.encode("utf-16-le")) // 2 == DART_SLICE and (text.startswith("...") or text.endswith("..."))
    return start, start or sliced or bool(DART_REPORT.search(before)) or _open_quote(text)


def scrub_log_text(message: str, known: Iterable[str] = (), before: str = "",
                   limit: int | None = LOG_LINE_CUT) -> tuple[str, collections.Counter, str]:
    """A log line's text scrubbed, on one line, with how many of each kind
    were found. Each line of the text is scrubbed on its own, and a value
    it may start or end inside goes too (_cut_sides). A text of [limit]
    bytes or more may end inside a value. [before] is the line the same
    binary wrote before this text; the last line of this one is returned
    for the next."""
    known = list(known)
    lines = re.split(r"\r\n|\r|\n", message)
    capped = limit is not None and len(message.encode("utf-8", "replace")) >= limit
    found: collections.Counter = collections.Counter()
    out = []
    for i, line in enumerate(lines):
        start, end = _cut_sides(line, before)
        clean, more = scrub(line, known, cut=end or (capped and i == len(lines) - 1), cut_start=start)
        found.update(more)
        out.append(clean)
        before = line
    # Once more on one line, for a value whose parts were on two.
    text, more = scrub(" ".join(" ".join(out).split()), known)
    found.update(more)
    return text, found, before


def scan_events(events: list[dict], known: Iterable[str] = ()) -> dict:
    """Private values in our two processes' log lines, counted by process,
    by who wrote them (ours or the system's frameworks) and by kind. The
    values themselves are never kept."""
    counts: dict[tuple[str, str], collections.Counter] = collections.defaultdict(collections.Counter)
    senders: dict[tuple[str, str], collections.Counter] = collections.defaultdict(collections.Counter)
    lines: dict[str, int] = collections.Counter()
    private_marks = collections.Counter()
    before: dict[tuple[str, str], str] = {}
    for event in events:
        process = process_of(event)
        if process not in OUR_PROCESSES:
            continue
        sender = sender_of(event)
        source = "ours" if sender in OUR_SENDERS or (event.get("subsystem") or "").startswith(OUR_SUBSYSTEM) else "system"
        message = event.get("eventMessage") or ""
        lines[process] += 1
        private_marks[process] += message.count("<private>")
        if source == "system":
            message = CFNETWORK_TASK.sub("Task <task>", message)
        _, found, before[(process, sender)] = scrub_log_text(message, known, before.get((process, sender), ""))
        if found:
            counts[(process, source)].update(found)
            senders[(process, source)][sender or "unknown"] += sum(found.values())
    ours = sum(sum(c.values()) for (p, s), c in counts.items() if s == "ours")
    return {"lines": dict(lines), "private_marks": dict(private_marks), "counts": counts,
            "senders": senders, "ours": ours}


def scan_lines(scan: dict) -> list[str]:
    out = []
    for process in OUR_PROCESSES:
        n = scan["lines"].get(process, 0)
        out.append(f"{process}: {n} log lines, {scan['private_marks'].get(process, 0)} values redacted by iOS")
    for (process, source), found in sorted(scan["counts"].items()):
        who = ", ".join(f"{s} {n}" for s, n in scan["senders"][(process, source)].most_common(5))
        out.append(f"{process}, {source} lines: {describe(found)} (written by {who})")
    if scan["ours"]:
        out.append(f"Privacy: FAIL, {scan['ours']} private values in lines our code wrote")
    else:
        out.append("Privacy: pass, no link, UUID, address, host or key in lines our code wrote")
    return out


def vpn_errors(events: list[dict]) -> collections.Counter:
    """The NEVPNErrorDomain codes in the app's lines, ours and Apple's."""
    codes: collections.Counter = collections.Counter()
    for event in events:
        if process_of(event) == APP_PROCESS:
            codes.update(int(code) for code in VPN_ERROR.findall(event.get("eventMessage") or ""))
    return codes


def vpn_error_line(codes: collections.Counter) -> str:
    if not codes:
        return "NEVPNErrorDomain codes in the app's lines: none"
    said = ", ".join(f"{code} ({VPN_ERROR_NAMES.get(code, 'other')}) in {n} line(s)" for code, n in sorted(codes.items()))
    return f"NEVPNErrorDomain codes in the app's lines: {said}"


def life_lines(events: list[dict]) -> list[str]:
    """The extension's fixed lines in order, without its memory lines."""
    out = []
    for event in events:
        if process_of(event) != EXTENSION_PROCESS:
            continue
        message = (event.get("eventMessage") or "").strip()
        if LIFE_LINES.match(message):
            when = parse_log_time(event.get("timestamp") or "")
            stamp = when.strftime("%H:%M:%S") if when else "?"
            if message.startswith("stop "):
                code = int(message.split()[1])
                message += f" ({STOP_CODES.get(code, 'other')})"
            changed = NETWORK_CHANGED.match(message)
            if changed and changed.group(1):
                message += f" ({', '.join(network_words(int(changed.group(1)))) or 'nothing'})"
            out.append(f"{stamp} {message}")
    return out


def network_words(bits: int) -> list[str]:
    """The words of a "network changed N" line's number, and "other" for a
    bit the kit does not know."""
    words = [word for place, word in enumerate(NETWORK_WORDS) if bits >> place & 1]
    return words + ["other"] if bits >> len(NETWORK_WORDS) else words


def network_line(events: list[dict]) -> str:
    """How many paths did the extension's network-change work, with how
    often each word came in their lines, and how many it counted as the same
    network."""
    changed = unchanged = unchanged_lines = 0
    words: collections.Counter = collections.Counter()
    for event in events:
        if process_of(event) != EXTENSION_PROCESS:
            continue
        message = (event.get("eventMessage") or "").strip()
        m = NETWORK_CHANGED.match(message)
        if m:
            changed += 1
            words.update(network_words(int(m.group(1))) if m.group(1) else ["no words"])
        m = NETWORK_UNCHANGED.match(message)
        if m:
            unchanged += int(m.group(1))
            unchanged_lines += 1
    order = list(NETWORK_WORDS) + ["other", "no words"]
    said = ", ".join(f"{word} {words[word]}" for word in order if words[word])
    return (f"Network lines: changed {changed} time(s)" + (f" ({said})" if said else "")
            + f", unchanged {unchanged} time(s) in {unchanged_lines} line(s)")


def app_lines(events: list[dict]) -> list[str]:
    """The app's fixed lines (APP_LINES) in order, with their times. An
    NEVPNError code is named."""
    out = []
    for event in events:
        if process_of(event) != APP_PROCESS:
            continue
        message = (event.get("eventMessage") or "").strip()
        if APP_LINES.match(message):
            when = parse_log_time(event.get("timestamp") or "")
            stamp = when.strftime("%H:%M:%S") if when else "?"
            m = VPN_ERROR.search(message)
            if m:
                message += f" ({VPN_ERROR_NAMES.get(int(m.group(1)), 'other')})"
            out.append(f"{stamp} {message}")
    return out


def scrubbed_log(events: list[dict], known: Iterable[str]) -> str:
    rows = []
    before: dict[tuple[str, str], str] = {}
    for event in events:
        process = process_of(event)
        if process not in OUR_PROCESSES:
            continue
        when = parse_log_time(event.get("timestamp") or "")
        writer = (process, sender_of(event))
        message, _, before[writer] = scrub_log_text(event.get("eventMessage") or "", known, before.get(writer, ""))
        rows.append(f"{when.strftime('%H:%M:%S') if when else '?'} {process} [{sender_of(event)}] {message}")
    return "\n".join(rows) + "\n"


def cmd_collect(args, tools: Tools) -> int:
    device = pick_device(list_devices(tools), args.pick)
    tools.known = device.secrets
    folder = results_folder(args.out, device)
    results = ensure_results(tools, folder, device, args.configuration)
    since = dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=args.last)
    label = args.label or dt.datetime.now().strftime("%H%M")
    lines: list[str] = []
    failed = False
    with private_folder() as tmp:
        record = fetch_record(tools, device, tmp)
        lines += record_lines(record)
        if not args.no_reports:
            reports = fetch_reports(tools, device, tmp, since)
            failed |= any("ENDED" in r or " crash:" in r for r in reports)
            lines += reports
        events = None
        if not args.no_logs:
            try:
                events = show_log(tools, log_archive(tools, device, args.last, tmp))
            except KitError as e:
                lines.append(f"Logs: could not read them ({e})")
                failed = True
        if events is not None:
            life = life_lines(events)
            lines.append("Tunnel lines: " + ("; ".join(life[-40:]) if life else "none in this window"))
            lines.append(network_line(events))
            app = app_lines(events)
            lines.append("App lines: " + ("; ".join(app[-40:]) if app else "none in this window"))
            mem = memory_from_log(events)
            if mem.heap:
                lines.append(summary_line(log_summary(mem, record)))
            lines.append(vpn_error_line(vpn_errors(events)))
            scan = scan_events(events, device.secrets)
            lines += scan_lines(scan)
            failed |= bool(scan["ours"])
            write_private(folder / f"log-{label}.txt", scrubbed_log(events, device.secrets))
            lines.append(f"Our two processes' log lines, scrubbed: log-{label}.txt")
    append_results(results, f"{label} collect, last {args.last:g} min", lines, device.secrets)
    print("\n".join(lines))
    print(f"Written to {results}")
    return 1 if failed else 0


# ---------------------------------------------------------------------------
# The Mac's shared network (Internet Sharing): what the phone sends through
# it, and a block of one endpoint in the Mac's firewall
# ---------------------------------------------------------------------------

SHARED_INTERFACE = "bridge100"
# macOS's /etc/pf.conf reads every anchor under com.apple/.
PF_ANCHOR = "com.apple/fortiva-kit"
PF_TOKEN = ".pf-token"
TCPDUMP_LINE = re.compile(r"^IP6? (\S+) > (\S+): (.*)$")
INET = re.compile(r"\binet (\d+\.\d+\.\d+\.\d+) netmask (0x[0-9A-Fa-f]{8})")
INET6 = re.compile(r"\binet6 ([0-9A-Fa-f:.]+)(?:%\S+)? prefixlen (\d+)")

def endpoint(text: str) -> tuple | None:
    """An address and port as tcpdump writes them (192.0.2.1.443,
    2001:db8::1.443), or an address alone."""
    address, dot, port = text.rpartition(".")
    if dot and port.isdigit():
        with contextlib.suppress(ValueError):
            return ipaddress.ip_address(address), int(port)
    with contextlib.suppress(ValueError):
        return ipaddress.ip_address(text), None
    return None


def shared_networks(ifconfig: str) -> list:
    """The networks of the shared interface, from `ifconfig bridge100`."""
    nets = []
    for address, mask in INET.findall(ifconfig):
        nets.append(ipaddress.ip_network(f"{address}/{bin(int(mask, 16)).count('1')}", strict=False))
    for address, length in INET6.findall(ifconfig):
        with contextlib.suppress(ValueError):
            nets.append(ipaddress.ip_network(f"{address}/{length}", strict=False))
    return nets


def _elsewhere(address) -> bool:
    """An address beyond the shared network that a packet can be sent to."""
    return not (address.is_multicast or address.is_link_local or address.is_loopback or address.is_unspecified
                or str(address) == "255.255.255.255")


def parse_capture(lines: Iterable[str], local: list) -> collections.Counter:
    """Packets between the phone and each endpoint beyond the shared
    network, from `tcpdump -nn -q -t` lines: {(address, port, way): n},
    where way is "out" from the phone and "in" to it."""
    counts: collections.Counter = collections.Counter()
    for line in lines:
        m = TCPDUMP_LINE.match(line.strip())
        if not m:
            continue
        src, dst = endpoint(m.group(1)), endpoint(m.group(2))
        if src is None or dst is None:
            continue
        src_in = any(src[0] in net for net in local)
        dst_in = any(dst[0] in net for net in local)
        if src_in and not dst_in and _elsewhere(dst[0]):
            counts[(dst[0], dst[1], "out")] += 1
        elif dst_in and not src_in and _elsewhere(src[0]):
            counts[(src[0], src[1], "in")] += 1
    return counts


def by_endpoint(counts: collections.Counter) -> collections.Counter:
    """Both ways of each endpoint together."""
    total: collections.Counter = collections.Counter()
    for (address, port, _), n in counts.items():
        total[(address, port)] += n
    return total


def same_site(address, site: set) -> bool:
    """Whether [address] is one of the site's, or an IPv6 address that ends
    in one of its IPv4 addresses, as a NAT64 network writes them."""
    if address in site:
        return True
    if address.version == 6:
        low = ipaddress.IPv4Address(int(address) & 0xFFFFFFFF)
        return low in site
    return False


def resolve(host: str) -> set:
    try:
        answers = socket.getaddrinfo(host, None)
    except (socket.gaierror, UnicodeError):
        return set()
    out = set()
    for *_, sockaddr in answers:
        with contextlib.suppress(ValueError):
            out.add(ipaddress.ip_address(str(sockaddr[0]).split("%", 1)[0]))
    return out


def block_rules(address, port: int) -> str:
    """The firewall rules that drop the phone's packets to one endpoint and
    the endpoint's packets back."""
    family = "inet6" if address.version == 6 else "inet"
    return (f"block drop quick {family} proto {{ tcp udp }} from any to {address} port {port}\n"
            f"block drop quick {family} proto {{ tcp udp }} from {address} port {port} to any\n")


def address_kind(address) -> str:
    return "an IPv6 address" if address.version == 6 else "an IPv4 address"


def local_networks(tools: Tools, interface: str) -> list:
    done = tools.run(["ifconfig", interface], check=False)
    nets = shared_networks(done.stdout if done.returncode == 0 else "")
    if not nets:
        raise KitError(f"this Mac shares no network on {interface}: turn on Internet Sharing to Wi-Fi "
                       "and join the phone to it")
    return nets


def capture(tools: Tools, interface: str, seconds: float, tmp: Path, name: str) -> list[str]:
    """[seconds] of packet headers on the shared network, with tcpdump (it
    needs sudo). The capture holds addresses, so it stays in [tmp]."""
    pcap = tmp / f"{name}.pcap"
    tools.run(["sudo", "-v"], timeout=120)
    proc = subprocess.Popen(["sudo", "-n", "tcpdump", "-i", interface, "-nn", "-q", "-w", str(pcap)],
                            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    try:
        proc.wait(timeout=seconds)
        raise KitError(f"tcpdump stopped early: {tools.safe(proc.stderr.read() if proc.stderr else '')}")
    except subprocess.TimeoutExpired:
        proc.terminate()
        proc.wait(timeout=15)
    done = tools.run(["sudo", "-n", "tcpdump", "-nn", "-q", "-t", "-r", str(pcap)], timeout=120, check=False)
    return done.stdout.splitlines()


def cmd_traffic(args, tools: Tools) -> int:
    site = resolve(args.host)
    if not site:
        raise KitError("the name does not resolve on this Mac")
    local = local_networks(tools, args.interface)
    with private_folder() as tmp:
        print(f"Capturing {args.seconds:g} s on this Mac's shared network. Open the site on the phone now.")
        counts = by_endpoint(parse_capture(capture(tools, args.interface, args.seconds, tmp, "traffic"), local))
    total = sum(counts.values())
    to_site = sum(n for (address, _), n in counts.items() if same_site(address, site))
    print(f"Packets between the phone and the name's addresses: {to_site} of {total}")
    if counts:
        (address, _), n = counts.most_common(1)[0]
        mark = ", one of the name's addresses" if same_site(address, site) else ""
        print(f"The busiest endpoint: {n} of {total} packets{mark}")
    return 0


def load_rules(tools: Tools, rules: str, tmp: Path, out: Path) -> None:
    """Puts [rules] in the kit's anchor of this Mac's firewall, in place of
    any the kit put there before, and turns the firewall on. The token that
    undoes the turn-on is kept in [out] for `unblock`; once one is kept, a
    later block or cut does not turn it on again."""
    path = tmp / "rules.conf"
    write_private(path, rules)
    tools.run(["sudo", "pfctl", "-a", PF_ANCHOR, "-f", str(path)], timeout=60)
    if (out / PF_TOKEN).exists():
        return
    enabled = tools.run(["sudo", "pfctl", "-E"], timeout=60, check=False)
    token = re.search(r"Token\s*:\s*(\d+)", (enabled.stdout or "") + (enabled.stderr or ""))
    if token:
        out.mkdir(parents=True, exist_ok=True, mode=0o700)
        write_private(out / PF_TOKEN, token.group(1) + "\n")


def cmd_block(args, tools: Tools) -> int:
    local = local_networks(tools, args.interface)
    with private_folder() as tmp:
        print(f"Capturing {args.seconds:g} s to find the phone's busiest endpoint. Keep the video playing on the phone.")
        before = by_endpoint(parse_capture(capture(tools, args.interface, args.seconds, tmp, "before"), local))
        busiest = [(ep, n) for ep, n in before.most_common() if ep[1] is not None]
        if not busiest:
            raise KitError("no packet from the phone: is it on this Mac's shared network, with the video playing?")
        (address, port), n = busiest[0]
        load_rules(tools, block_rules(address, port), tmp, args.out)
        # A connection that is already open passes on its firewall state,
        # not on the rules, so its states go.
        anywhere = "::/0" if address.version == 6 else "0.0.0.0/0"
        tools.run(["sudo", "pfctl", "-k", anywhere, "-k", str(address)], timeout=60, check=False)
        tools.run(["sudo", "pfctl", "-k", str(address)], timeout=60, check=False)
        print(f"Blocked the busiest endpoint, {address_kind(address)} and its port: "
              f"{n} of {sum(before.values())} packets.")
        print(f"Watching {args.watch:g} s. Load a page on the phone now.")
        after = parse_capture(capture(tools, args.interface, args.watch, tmp, "after"), local)
    back = after[(address, port, "in")]
    others = collections.Counter({(a, p): n for (a, p, way), n in after.items()
                                  if way == "in" and (a, p) != (address, port)})
    print(f"Packets from the blocked endpoint to the phone since the block: {back}"
          + (" (the block holds)" if back == 0 else " (the block does not hold)"))
    if others:
        print(f"Another endpoint now carries {others.most_common(1)[0][1]} of "
              f"{sum(others.values())} packets to the phone")
    else:
        print("No other endpoint sent the phone anything")
    print("Run `kit.py unblock` when the test is done.")
    return 0 if back == 0 and others else 1


def cut_rules(local: list) -> str:
    """The firewall rules that drop every packet between the shared network
    and anywhere beyond it. The phone keeps its Wi-Fi and still reaches this
    Mac, so iOS sees a Wi-Fi network with no internet."""
    rules = []
    for net in local:
        if net.is_link_local:
            continue
        family = "inet6" if net.version == 6 else "inet"
        rules.append(f"block drop quick {family} from {net} to ! {net}\n")
        rules.append(f"block drop quick {family} from ! {net} to {net}\n")
    return "".join(rules)


def cmd_cut(args, tools: Tools) -> int:
    local = local_networks(tools, args.interface)
    with private_folder() as tmp:
        load_rules(tools, cut_rules(local), tmp, args.out)
        # A connection that is already open passes on its firewall state,
        # not on the rules, so its states go.
        for net in local:
            if not net.is_link_local:
                anywhere = "::/0" if net.version == 6 else "0.0.0.0/0"
                tools.run(["sudo", "pfctl", "-k", str(net)], timeout=60, check=False)
                tools.run(["sudo", "pfctl", "-k", anywhere, "-k", str(net)], timeout=60, check=False)
        print("Cut: this Mac's shared network passes nothing beyond itself. The phone keeps its Wi-Fi.")
        print(f"Watching {args.watch:g} s. Open a site in Safari on the phone now.")
        after = parse_capture(capture(tools, args.interface, args.watch, tmp, "cut"), local)
    sent = sum(n for (_, _, way), n in after.items() if way == "out")
    back = sum(n for (_, _, way), n in after.items() if way == "in")
    print("Run `kit.py unblock` to end the cut.")
    if not sent:
        print("No packet from the phone since the cut: open a site on the phone, then run `kit.py cut` again")
        return 1
    print(f"Packets from beyond this Mac to the phone since the cut: {back} of {sent + back}"
          + (" (the cut holds)" if back == 0 else " (the cut does not hold)"))
    return 0 if back == 0 else 1


def cmd_unblock(args, tools: Tools) -> int:
    tools.run(["sudo", "pfctl", "-a", PF_ANCHOR, "-F", "rules"], timeout=60, check=False)
    token = args.out / PF_TOKEN
    if token.exists():
        tools.run(["sudo", "pfctl", "-X", token.read_text().strip()], timeout=60, check=False)
        token.unlink()
    print("Unblocked: the kit's rules are gone from this Mac's firewall.")
    return 0


# ---------------------------------------------------------------------------
# What the tester copies on the phone
# ---------------------------------------------------------------------------


def clipboard(tools: Tools) -> str:
    return tools.run(["pbpaste"], check=False).stdout


def clear_clipboard(tools: Tools) -> None:
    tools.run(["pbcopy"], stdin="", check=False)


# The app cuts an error's text in the Details at 160 characters
# (lib/services/connect_diagnostics.dart), maybe inside an address. Spaces
# at the cut are lost in the copy, so a value a little shorter counts too.
DETAILS_CUT = 160


def parse_details(text: str) -> dict[str, str]:
    """The error bar's Details text: one "key: value" per line, sorted."""
    out = {}
    for line in text.splitlines():
        key, sep, value = line.partition(": ")
        key = key.strip()
        if sep and re.fullmatch(r"[a-z][a-z0-9_]{0,40}", key):
            out[key] = value.strip()
    return out


def cmd_diag(args, tools: Tools) -> int:
    text = Path(args.file).read_text(errors="replace") if args.file else clipboard(tools)
    if not args.file:
        clear_clipboard(tools)
    details = parse_details(text)
    if not details:
        print("No diagnostics found. On the phone, open Details on the error bar, select all of it, Copy, then run this again.")
        return 2
    lines = []
    total = collections.Counter()
    for key, value in sorted(details.items()):
        # A value as long as the app's cut may end inside an address.
        clean, found = scrub(value, cut=len(value) >= DETAILS_CUT - 10)
        total.update(found)
        lines.append(f"{key}: {clean}")
    lines.append(f"Taken out: {describe(total)}")
    print("\n".join(lines))
    if args.out_results:
        device = pick_device(list_devices(tools), args.pick)
        results = ensure_results(tools, results_folder(args.out, device), device, args.configuration)
        append_results(results, f"{args.label or 'diag'} diagnostics from the phone", lines, device.secrets)
        print(f"Written to {results}")
    return 0


# The cipher methods `link` names. Any other text where a method goes is
# not printed.
SS_METHODS = {
    "aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "chacha20-poly1305",
    "xchacha20-ietf-poly1305", "xchacha20-poly1305", "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm",
    "2022-blake3-chacha20-poly1305", "aes-128-cfb", "aes-192-cfb", "aes-256-cfb", "aes-128-ctr",
    "aes-192-ctr", "aes-256-ctr", "chacha20", "chacha20-ietf", "xchacha20", "rc4-md5", "salsa20", "none",
    "plain",
}


def _b64(text: str) -> str:
    text = text.strip()
    padded = text + "=" * (-len(text) % 4)
    for decode in (base64.urlsafe_b64decode, base64.b64decode):
        with contextlib.suppress(binascii.Error, ValueError):
            return decode(padded).decode("utf-8", errors="replace")
    return ""


def _address_kind(host: str) -> str:
    host = host.strip("[]")
    try:
        return "an IPv6 address" if ipaddress.ip_address(host).version == 6 else "an IPv4 address"
    except ValueError:
        return "a host name" if host else "no address"


def link_shape(link: str) -> dict:
    """The shape of a link: scheme, transport, security and which options
    it sets. Never its address, port, id, password, path or names."""
    link = link.strip()
    scheme = link.split("://", 1)[0].lower() if "://" in link else ""
    shape: dict = {"scheme": scheme or "not a link"}
    if scheme == "vmess" and "@" not in link:
        raw = _b64(link.split("://", 1)[1].split("#", 1)[0])
        try:
            j = json.loads(raw)
        except ValueError:
            return {**shape, "error": "the vmess text is not JSON"}
        shape.update({
            "transport": j.get("net") or "tcp",
            "security": j.get("tls") or "none",
            "header": j.get("type") or "none",
            "address": _address_kind(str(j.get("add") or "")),
            "sni": "set" if j.get("sni") else "not set",
            "alpn": j.get("alpn") or "not set",
            "fingerprint": j.get("fp") or "not set",
            "form": "base64 JSON",
        })
        return shape
    try:
        parts = urllib.parse.urlsplit(link)
        host = parts.hostname or ""
        query = {k: v[0] for k, v in urllib.parse.parse_qs(parts.query).items()}
    except ValueError:
        return {**shape, "error": "the link could not be read"}
    if scheme == "ss":
        method = ""
        body = link.split("://", 1)[1].split("#", 1)[0].split("?", 1)[0]
        sip002 = "@" in body
        if sip002:
            user = urllib.parse.unquote(body.rsplit("@", 1)[0])
            user = user if ":" in user else _b64(user)
            method = user.split(":", 1)[0] if ":" in user else ""
        else:
            # The legacy form: base64 of method:password@host:port, which
            # may hold a "/" that ends a URL's host part.
            decoded = _b64(body.rstrip("/"))
            method = decoded.split(":", 1)[0] if ":" in decoded else ""
            host = decoded.rsplit("@", 1)[-1].rsplit(":", 1)[0] if "@" in decoded else ""
        plugin = query.get("plugin", "")
        shape.update({
            # Only a method's own name: a user part with no ":" holds no
            # method, and its text may be the password.
            "method": method.lower() if method.lower() in SS_METHODS else "not a known method",
            "plugin": plugin.split(";", 1)[0] if plugin else "none",
            "address": _address_kind(host),
            "form": "SIP002" if sip002 else "legacy base64",
        })
        return shape
    security = query.get("security") or ("tls" if scheme == "trojan" else "none")
    shape.update({
        "transport": query.get("type") or "tcp",
        "security": security,
        "flow": query.get("flow") or "none",
        "encryption": query.get("encryption") or "none",
        "header": query.get("headerType") or "none",
        "mode": query.get("mode") or "not set",
        "address": _address_kind(host),
        "sni": "set" if query.get("sni") else "not set",
        "alpn": query.get("alpn") or "not set",
        "fingerprint": query.get("fp") or "not set",
    })
    for option in ("fragment", "ech", "fm", "extra", "allowInsecure"):
        if option in query:
            shape[option] = "set"
    return shape


def cmd_link(args, tools: Tools) -> int:
    text = Path(args.file).read_text(errors="replace") if args.file else clipboard(tools)
    if not args.file:
        clear_clipboard(tools)
    links = [w for w in text.split() if "://" in w]
    if not links:
        print("No link found. On the phone, tap Copy link on a row of Your servers, then run this again.")
        print("The App Store build has no Copy link on iOS. Only a test build has it:")
        print("flutter run --release --dart-define=FORTIVA_TEST_COPY_LINK=true")
        return 2
    for link in links:
        shape = link_shape(link)
        print(scrub(", ".join(f"{k} {v}" for k, v in shape.items()))[0])
    if not args.file:
        print("The clipboard of this Mac was cleared. Copy something else on the phone to clear it there.")
    return 0


def cmd_scan(args, tools: Tools) -> int:
    total = collections.Counter()
    for name in args.files:
        found: collections.Counter = collections.Counter()
        before = ""
        # Line by line, so a line that may start or end inside a value is
        # read as one (scrub_log_text). The length of a line in a file says
        # nothing about a cut.
        for line in Path(name).read_text(errors="replace").splitlines():
            _, more, before = scrub_log_text(line, before=before, limit=None)
            found.update(more)
        total.update(found)
        print(f"{Path(name).name}: {describe(found)}")
    return 1 if total else 0


def cmd_devices(args, tools: Tools) -> int:
    print(device_table(list_devices(tools)))
    return 0


def cmd_start(args, tools: Tools) -> int:
    device = pick_device(list_devices(tools), args.pick)
    tools.known = device.secrets
    folder = results_folder(args.out, device)
    results = ensure_results(tools, folder, device, args.configuration)
    print(f"{device.label()}\nResults: {results}")
    return 0


# ---------------------------------------------------------------------------


def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="kit.py", description=__doc__.split("\n\n")[0],
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="command", required=True)

    def common(s: argparse.ArgumentParser) -> None:
        s.add_argument("--pick", type=int, help="which device, by its number in `kit.py devices`")
        s.add_argument("--out", type=Path, default=DEFAULT_OUT, help=f"results folder (default {DEFAULT_OUT})")
        s.add_argument("--configuration", default="Release", help="the build configuration Xcode ran (default Release)")
        s.add_argument("--label", help="the test id the results are for, such as M1 or L2")

    sub.add_parser("devices", help="the iPhones and iPads this Mac sees").set_defaults(func=cmd_devices)
    s = sub.add_parser("start", help="a results folder with results.md")
    common(s)
    s.set_defaults(func=cmd_start)
    s = sub.add_parser("footprint", help="the tunnel extension's memory over time")
    common(s)
    s.add_argument("--minutes", type=float, default=30, help="how long to record, or how far back to read (default 30)")
    s.add_argument("--via", choices=("instruments", "log"), default="instruments",
                   help="instruments records now (cable); log reads the extension's own lines afterwards")
    s.add_argument("--no-logs", action="store_true",
                   help="with instruments: do not read the sleep and wake lines (they need sudo)")
    s.set_defaults(func=cmd_footprint)
    s = sub.add_parser("collect", help="the extension's record, crash and memory reports, and the log scan")
    common(s)
    s.add_argument("--last", type=float, default=60, help="minutes of reports and logs to read (default 60)")
    s.add_argument("--no-logs", action="store_true", help="skip the log (it needs sudo)")
    s.add_argument("--no-reports", action="store_true", help="skip crash and memory reports")
    s.set_defaults(func=cmd_collect)
    s = sub.add_parser("diag", help="the app's diagnostics, from the Details text copied on the phone")
    common(s)
    s.add_argument("--file", help="read this file instead of the clipboard")
    s.add_argument("--out-results", action="store_true", help="also add them to results.md")
    s.set_defaults(func=cmd_diag)
    s = sub.add_parser("link", help="the shape of a link copied on the phone")
    s.add_argument("--file", help="read this file instead of the clipboard")
    s.set_defaults(func=cmd_link)
    s = sub.add_parser("traffic", help="packets between the phone and a host on this Mac's shared network")
    s.add_argument("host", help="the name, as typed in the phone's browser")
    s.add_argument("--seconds", type=float, default=30, help="how long to capture (default 30)")
    s.add_argument("--interface", default=SHARED_INTERFACE, help=f"the shared network (default {SHARED_INTERFACE})")
    s.set_defaults(func=cmd_traffic)
    s = sub.add_parser("block", help="stop this Mac's shared network from passing the phone's busiest endpoint")
    s.add_argument("--seconds", type=float, default=15, help="how long to capture before the block (default 15)")
    s.add_argument("--watch", type=float, default=60, help="how long to capture after it (default 60)")
    s.add_argument("--interface", default=SHARED_INTERFACE, help=f"the shared network (default {SHARED_INTERFACE})")
    s.add_argument("--out", type=Path, default=DEFAULT_OUT, help=f"results folder (default {DEFAULT_OUT})")
    s.set_defaults(func=cmd_block)
    s = sub.add_parser("cut", help="stop this Mac's shared network from passing anything beyond it")
    s.add_argument("--watch", type=float, default=30, help="how long to capture after the cut (default 30)")
    s.add_argument("--interface", default=SHARED_INTERFACE, help=f"the shared network (default {SHARED_INTERFACE})")
    s.add_argument("--out", type=Path, default=DEFAULT_OUT, help=f"results folder (default {DEFAULT_OUT})")
    s.set_defaults(func=cmd_cut)
    s = sub.add_parser("unblock", help="take the kit's block or cut out of this Mac's firewall")
    s.add_argument("--out", type=Path, default=DEFAULT_OUT, help=f"results folder (default {DEFAULT_OUT})")
    s.set_defaults(func=cmd_unblock)
    s = sub.add_parser("scan", help="count private values in text files")
    s.add_argument("files", nargs="+")
    s.set_defaults(func=cmd_scan)
    return p


def main(argv: list[str] | None = None) -> int:
    args = parser().parse_args(argv)
    tools = Tools()
    try:
        return args.func(args, tools)
    except KitError as e:
        print(f"kit.py: {tools.safe(str(e))}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("kit.py: stopped", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
