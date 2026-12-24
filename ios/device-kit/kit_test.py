#!/usr/bin/env python3
"""Tests of the device test kit. Run: python3 ios/device-kit/kit_test.py

Every address is a documentation address, and every id and host name is
made up.
"""

from __future__ import annotations

import base64
import datetime as dt
import io
import json
import re
import sys
import ipaddress
import tempfile
import unittest
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import kit  # noqa: E402

MADE_UP_ID = "0f1e2d3c-4b5a-4968-8776-655443322110"
OTHER_ID = "11111111-2222-4333-8444-555555555555"
MADE_UP_UDID = "00008110-001A2B3C4D5E801E"
MADE_UP_CORE_ID = "A1B2C3D4-E5F6-4A5B-8C7D-0123456789AB"
VLESS = (f"vless://{MADE_UP_ID}@192.0.2.10:443?type=tcp&security=reality&pbk=abcdefghijklmnopqrstuvwxyz0123456789ABCD"
         f"&sid=0a1b&flow=xtls-rprx-vision&sni=www.example.com&fp=chrome#door-a")


class ScrubTests(unittest.TestCase):
    def clean(self, text: str, known=()) -> str:
        return kit.scrub(text, known)[0]

    def test_a_link_goes_whole(self):
        out, found = kit.scrub(f"dialling {VLESS} now")
        self.assertEqual(out, "dialling <link> now")
        self.assertEqual(found, {"link": 1})

    def test_a_link_of_any_scheme_goes(self):
        for link in ["anytls://pass@door.example.online:443", "hysteria2://pass@192.0.2.4:443",
                     "naive+https://user:pass@door.example.net", "newscheme://abc@door.example.technology"]:
            out, found = kit.scrub(f"try {link} now")
            self.assertEqual(out.split()[1][0], "<", link)
            self.assertEqual(sum(found.values()), 1, link)

    def test_ids_go(self):
        self.assertEqual(self.clean(f"user {MADE_UP_ID}"), "user <uuid>")
        self.assertEqual(self.clean(f"udid {MADE_UP_UDID}"), "udid <device-id>")
        self.assertEqual(self.clean("old udid " + "ab12" * 10), "old udid <device-id>")

    def test_addresses_go(self):
        self.assertEqual(self.clean("to 198.51.100.7:443"), "to <ipv4>:443")
        self.assertEqual(self.clean("to 198.051.100.007"), "to <ipv4>")
        self.assertEqual(self.clean("v4 in v6 ::ffff:192.0.2.9"), "v4 in v6 <ipv6>")
        self.assertEqual(self.clean("net 203.0.113.0/24"), "net <ipv4>")
        self.assertEqual(self.clean("to 2001:db8::1 now"), "to <ipv6> now")
        self.assertEqual(self.clean("to [2001:db8:1::2]:443"), "to [<ipv6>]:443")
        self.assertEqual(self.clean("nat64 2001:db8:64::192.0.2.1"), "nat64 <ipv6>")
        self.assertEqual(self.clean("link-local fe80::1%en0"), "link-local <ipv6>")

    def test_an_address_and_its_port_in_the_dotted_form(self):
        # tcpdump, netstat and resolver lines write address.port.
        self.assertEqual(self.clean("198.51.100.7.443"), "<ipv4>.443")
        self.assertEqual(self.clean("nameserver 198.51.100.7.53"), "nameserver <ipv4>.53")
        self.assertEqual(self.clean("src=198.51.100.7.51000"), "src=<ipv4>.51000")
        self.assertEqual(self.clean("2001:db8::1.443 > 198.51.100.7.51000"), "<ipv6>.443 > <ipv4>.51000")

    def test_an_address_after_a_word_or_an_escape_goes(self):
        for text, want in [("ip198.51.100.7", "ip<ipv4>"), ("v4_198.51.100.7", "v4_<ipv4>"),
                           ("addr2001:db8::1", "addr<ipv6>"), ("add2001:db8::1", "add<ipv6>"),
                           ("%40198.51.100.7", "@<ipv4>"), ("x %40198.51.100.7%3A443 y", "x @<ipv4>:443 y"),
                           ("https%3A%2F%2F198.51.100.7%2Fsub", "<url>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertGreaterEqual(found["address"], 1, text)

    def test_an_address_after_a_dot_goes(self):
        for text, want in [("connecting...198.51.100.7", "connecting...<ipv4>"), ("x.198.51.100.7:443", "x.<ipv4>:443"),
                           ("[C1.1.1.198.51.100.7:443]", "[C<ipv4>:443]"), ("...2001:db8::1", "...<ipv6>"),
                           ("x.2001:db8::1", "x.<ipv6>"), ("failed.2001:db8::7 now", "failed.<ipv6> now"),
                           ("x.::ffff:198.51.100.7", "x.<ipv6>"), ("dial 。198.51.100.7", "dial .<ipv4>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)

    def test_an_address_with_more_numbers_after_it_goes(self):
        for text, want in [("198.51.100.7.53.1", "<ipv4>"), ("x.198.51.100.7.53.1", "x.<ipv4>"),
                           ("2001:db8::1.53.1", "<ipv6>"), ("2001:db8::198.51.100.7.53.1", "<ipv6>"),
                           ("2026.198.51.100", "<ipv4>"), ("net 203.0.113/24", "net <ipv4>"),
                           # Every documentation address has a number of three
                           # digits; a private one need not.
                           ("10.0.0.1.53.1", "<ipv4>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)

    def test_a_host_with_an_address_among_its_labels_goes_whole(self):
        # Also when the label before the address ends in a digit, a - or a
        # letter, so the address's numbers seem to start inside it.
        for text in ["door.198.51.100.7.example.com", "a.198.51.100.7.b.203.0.113.1.example.com",
                     "door7.198.51.100.7.example.org", "door-7.198.51.100.7.example.org",
                     "edge198.51.100.7.example.org", "zq198.51.100.7.example.org", "door_7.203.0.113.9.example.net"]:
            out, found = kit.scrub(text)
            self.assertEqual(out, "<host>", text)
            self.assertEqual(found, {"host": 1}, text)
        out, found = kit.scrub("Failed host lookup: 'door7.198.51.100.7.example.org'")
        self.assertEqual(out, "Failed host lookup: '<host>'")
        # Not a host: the address goes, the label's digit with it, and no
        # number of the address is left.
        self.assertEqual(kit.scrub("door7.198.51.100.7"), ("door<ipv4>", {"address": 1}))
        self.assertEqual(kit.scrub("ip198.51.100.7.443"), ("ip<ipv4>.443", {"address": 1}))

    def test_an_address_goes_whatever_is_around_it(self):
        # Punctuation, a path, a word or an escape before it, and a port,
        # a zone, punctuation or a letter after it.
        before = [",", "/", ":", "=", "'", "\"", "[", "(", "_", "-", ".", "...", "x.", "failed.", "x:", "x=", "?ip=",
                  "/v1/peers/", "ip", "v6_", "%2F", "%2E", "。", "…", "\t"]
        after = ["", ",", "/", ":443", ":443:", ":51000", ":51000:", ":", ".", "]", ")", "'", "\"", "\nnext", "_", "-",
                 "x", ".443", ".53.1", "/24", ";", "/status", "…"]
        for address in ["198.51.100.7", "2001:db8:85a3::8a2e:370:7334", "2001:db8:85a3:1234:5678:8a2e:370:7334",
                        "::ffff:198.51.100.7", "fe80::1%en0", "2001:db8::198.51.100.7"]:
            for b in before:
                for a in after:
                    text = f"dial {b}{address}{a} end"
                    out, found = kit.scrub(text)
                    self.assertGreaterEqual(found["address"], 1, text)
                    for piece in ["198.51", "51.100", "100.7", ".7", "db8", "85a3", "8a2e", "7334", "fe80"]:
                        self.assertNotIn(piece, out, text)

    def test_an_ipv6_address_with_a_zone_or_a_port_and_no_brackets_goes(self):
        for text, want in [("fe80::1%en0:443", "<ipv6>:443"), ("x:2001:db8::1", "x:<ipv6>"),
                           ("2001:db8:85a3:1234:5678:8a2e:370:7334:443", "<ipv6>:443"),
                           ("ip2001:db8::1_443", "ip<ipv6>_443"), ("x:::ffff:198.51.100.7", "x:<ipv6>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)

    def test_an_ipv6_address_with_a_zone_goes_in_every_form(self):
        # A zone as iOS and Go write it, in brackets with a port, in a URL
        # as %25, as a number, and in capitals. The interface's name goes
        # with the address.
        for text, want in [("2001:db8::1%en0", "<ipv6>"), ("2001:db8::1%utun3 up", "<ipv6> up"),
                           ("[2001:db8::1%en0]:443", "[<ipv6>]:443"), ("2001:db8::1%25en0", "<ipv6>"),
                           ("[2001:db8::1%25en0]:443", "[<ipv6>]:443"), ("2001:DB8::A:B%EN0", "<ipv6>"),
                           ("2001:db8::7%pdp_ip0", "<ipv6>"), ("2001:db8::1%2 up", "<ipv6> up"),
                           ("dial tcp [2001:db8::1%en0]:443: i/o timeout", "dial tcp [<ipv6>]:443: i/o timeout"),
                           ("dial tcp [2001:db8::5%25en0]:443: i/o timeout", "dial tcp [<ipv6>]:443: i/o timeout"),
                           ("x [2001:db8::1%2525en0]:443", "x [<ipv6>]:443")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)
        for text in ["http://[2001:db8::1%25en0]:8080/x", "udp://[2001:db8::1%25utun3]:53"]:
            self.assertEqual(kit.scrub(text), ("<url>", {"url": 1}), text)

    def test_a_port_and_colon_after_an_address_or_a_line_and_column_are_not_an_address(self):
        # Go's dial errors put a colon after the port, and Dart and Swift
        # write a file's line and column. Neither is the start of an IPv6
        # address.
        for text, want in [("dial tcp 198.51.100.7:443: i/o timeout", "dial tcp <ipv4>:443: i/o timeout"),
                           ("dial tcp [2001:db8::5]:443: connect: connection refused",
                            "dial tcp [<ipv6>]:443: connect: connection refused"),
                           ("read udp 192.0.2.4:51000->203.0.113.9:53: i/o timeout",
                            "read udp <ipv4>:51000-><ipv4>:53: i/o timeout"),
                           # Eight groups, or an IPv4 address inside, then a
                           # port and a colon, with no brackets.
                           ("dial tcp 2001:db8:85a3:1234:5678:8a2e:370:7334:443: i/o timeout",
                            "dial tcp <ipv6>:443: i/o timeout"),
                           ("dial tcp ::ffff:198.51.100.7:443: i/o timeout", "dial tcp <ipv6>:443: i/o timeout"),
                           ("dial tcp 2001:db8::198.51.100.7:443: i/o timeout", "dial tcp <ipv6>:443: i/o timeout"),
                           ("to ::ffff:198.51.100.7:443 up", "to <ipv6>:443 up"),
                           ("connect ::ffff:198.51.100.7: refused", "connect <ipv6>: refused"),
                           # A port of five digits after a ::, which no hex
                           # group has.
                           ("dial 2001:db8::1:51000: i/o timeout", "dial <ipv6>:51000: i/o timeout"),
                           ("from 2001:db8:85a3::8a2e:370:7334:51000 up", "from <ipv6>:51000 up")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found["address"], want.count("<ipv"), text)
            self.assertEqual(sum(found.values()), found["address"], text)
        for text in ["(package:fortiva/services/vpn_service.dart:3205:7)", "RunnerTests.swift:120:9: error",
                     "at 10:41:12", "line 1201:15:"]:
            self.assertEqual(kit.scrub(text), (text, {}), text)
        # Three groups with one of three digits or more still count, as the
        # start of an address cut short does.
        self.assertEqual(kit.scrub("to 2001:db8:85a3:"), ("to <ipv6>", {"address": 1}))

    def test_a_made_up_host_under_a_long_top_level_domain_goes(self):
        # Top-level domains that do not exist, up to the 63 letters a label
        # may have: the kit needs no list of them.
        for tld in ["examplelongtopleveldomain", "a" * 40 + "zz", "abcdefghijklmnopqrstuvwxyz" * 2 + "abcdefghijk"]:
            for host in [f"edge-7.made-up-door.{tld}", f"example.{tld}", f"x1.example.{tld}."]:
                for text, want in [(f"dial tcp {host}:443: i/o timeout", "dial tcp <host>:443: i/o timeout"),
                                   (f"Failed host lookup: '{host}'", "Failed host lookup: '<host>'"),
                                   (f"sni={host}&fp=chrome", "sni=<host>&fp=chrome"),
                                   (host.upper(), "<host>")]:
                    out, found = kit.scrub(text)
                    self.assertEqual(out, want, text)
                    self.assertEqual(found, {"host": 1}, text)

    def test_every_kind_of_share_link_goes_whole(self):
        vmess = "vmess://" + base64.b64encode(json.dumps({
            "v": "2", "ps": "door b", "add": "198.51.100.7", "port": "443", "id": OTHER_ID, "aid": "0",
            "net": "ws", "host": "door.example.org", "path": "/ws", "tls": "tls"}).encode()).decode()
        ss_user = base64.urlsafe_b64encode(b"aes-256-gcm:made-up-pass").decode().rstrip("=")
        ss_old = base64.b64encode(b"chacha20-ietf-poly1305:made-up-pass@203.0.113.20:8388").decode()
        links = {
            "vless": VLESS,
            "vless over IPv6": (f"vless://{OTHER_ID}@[2001:db8::10]:8443?type=ws&security=tls"
                                f"&sni=door.example.net&path=%2Fws#door-c"),
            "vmess": vmess,
            "trojan": "trojan://made-up-pass@door.example.com:443?sni=door.example.com&type=grpc#door-d",
            "ss": f"ss://{ss_user}@203.0.113.9:8388#door-e",
            "ss, old form": f"ss://{ss_old}#door-f",
            "hy2": "hy2://made-up-pass@[2001:db8::20]:443?sni=door.example.net&obfs=salamander#door-g",
            "hysteria2": "hysteria2://made-up-pass@198.51.100.30:443/?insecure=0#door-h",
            "subscription": "https://sub.example.net/api/v1/client/subscribe?token=0a1b2c3d4e5f6a7b",
        }
        pieces = ["192.0.2", "198.51.100", "203.0.113", "2001:db8", "example", MADE_UP_ID, OTHER_ID, "made-up",
                  ss_user, ss_old[:12], vmess[8:20]]
        for kind, link in links.items():
            want = "<url>" if kind == "subscription" else "<link>"
            for text in [f"copied {link} now", f'{{"link":"{link}"}}', f"link={link}",
                         f"copied {link.replace('/', chr(92) + '/')} now",
                         f"opened {urllib.parse.quote(link, safe='')} now"]:
                out, found = kit.scrub(text)
                self.assertIn(want, out, (kind, text))
                if text.startswith("opened"):
                    # The first pass counts what it takes out of the encoded
                    # link, and the decoded pass takes the rest whole.
                    self.assertEqual(out, f"opened {want} now", kind)
                else:
                    self.assertEqual(sum(found.values()), 1, (kind, text))
                for piece in pieces:
                    self.assertNotIn(piece, out, (kind, text))
        # A subscription's answer is the links in base64, one long token.
        body = base64.b64encode("\n".join(links.values()).encode()).decode()
        out, found = kit.scrub(f"body {body}")
        self.assertEqual(out, "body <token>")
        self.assertEqual(found, {"key or token": 1})

    def test_a_percent_encoded_link_goes_whole(self):
        encoded = urllib.parse.quote(VLESS, safe="")
        out, found = kit.scrub(f"opened {encoded} now")
        self.assertEqual(out, "opened <link> now")
        self.assertEqual(found["link"], 1)

    def test_an_address_cut_short_goes(self):
        # A Details value is cut at 160 characters, maybe inside an address.
        for text, want in [("203.0.113", "<ipv4>"), ("address = 198.51.10", "address = <ipv4>"),
                           ("address = 198.51.", "address = <ipv4>."), ("address = 45.12.7.", "address = <ipv4>."),
                           ("2001:db8:85a3:1234:5678:8a2e:37", "<ipv6>"), ("to 2001:db8:85a3:", "to <ipv6>"),
                           ("address = 2001:db8:85a3:1", "address = <ipv6>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)

    def test_what_is_not_an_address_stays(self):
        for text in ["at 10:41:12.123", "iOS 26.5", "loopback 127.0.0.1 and ::1", "mac aa:bb:cc:dd:ee:ff",
                     "version 2.5.0", "peak 31.9 MiB", "start 0:00", "footprint_peak_mib: 27.1",
                     "at 2026-12-02T04:17:02.123Z", "date 2026.12.02", "took 123.4 ms", "ratio 1:2:3"]:
            self.assertEqual(self.clean(text), text, text)

    def test_hosts_go(self):
        self.assertEqual(self.clean("sni www.example.com"), "sni <host>")
        self.assertEqual(self.clean("resolve cdn.example.net."), "resolve <host>")
        self.assertEqual(self.clean("printer.local answered"), "<host> answered")
        self.assertEqual(self.clean("door.example.ir"), "<host>")

    def test_a_host_under_any_top_level_domain_goes(self):
        # Long, new and punycode top-level domains, and one in Cyrillic.
        for tld in ["technology", "xn--p1ai", "online", "lol", "cam", "bond", "best", "art", "design", "fyi",
                    "ltd", "zip", "mov", "app", "dev", "car", "java", "py", "md", "sh", "so", "cc", "mm",
                    "international", "xn--fiqs8s", "\u0440\u0444"]:
            for host in [f"door.example.{tld}", f"example.{tld}", f"a-1.b2.example.{tld}"]:
                for text, want in [(f"dial {host}:443 failed", "dial <host>:443 failed"),
                                   (f"lookup {host}: no such host", "lookup <host>: no such host"),
                                   (f"sni={host}", "sni=<host>"),
                                   (f"//{host}/path", "//<host>/path"),
                                   (host.upper(), "<host>")]:
                    out, found = kit.scrub(text)
                    self.assertEqual(out, want, text)
                    self.assertEqual(found, {"host": 1}, text)

    def test_a_host_in_the_error_bar_details_goes(self):
        out, found = kit.scrub("dns_error: lookup cdn.example.lol on <resolver>: no such host")
        self.assertNotIn("example", out)
        self.assertEqual(found["host"], 1)

    def test_a_file_named_like_a_country_domain_goes(self):
        # .py, .md, .zip and .app are top-level domains, so a host can end
        # in them; a file that does is taken out too, in a path as well.
        for text in ["kit.py", "notes.md", "logs.zip", "Settings.app"]:
            self.assertEqual(self.clean(text), "<host>", text)
            self.assertEqual(self.clean(f"/var/x/{text}/y"), "/var/x/<host>/y", text)

    def test_a_host_goes_whatever_comes_before_it(self):
        for text, want in [("SocketException: Failed host lookup: 'MyDoor.ir'",
                            "SocketException: Failed host lookup: '<host>'"),
                           ("lookup FastEdge.online: no such host", "lookup <host>: no such host"),
                           ("sni=CdnFront.net", "sni=<host>"),
                           ("x509: certificate is valid for *.cdn.example.net, not door.example.com",
                            "x509: certificate is valid for *.<host>, not <host>"),
                           ("dial tcp/door.example.com:443", "dial tcp/<host>:443"),
                           ("pa$$@door.example.com:443", "pa$$@<host>:443"),
                           ("@door.example.com", "@<host>"),
                           ("connecting...door.example.com", "connecting...<host>"),
                           ("-door.example.com", "<host>"),
                           ("_acme.door.example.com", "<host>"),
                           ("com.apple.example.net", "<host>"),
                           ("com.example.fortivavpn.example.net", "<host>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(sum(found.values()), want.count("<host>"), text)
            self.assertNotIn("example", out, text)

    def test_only_the_apps_own_types_make_a_member(self):
        # A value the app logs (Type.member) stays only when the type is one
        # of the app's enums or a framework type it logs.
        self.assertIn("VpnStatus", kit.type_names())
        self.assertIn("PermissionFailureKind", kit.type_names())
        for text in ["VpnStatus.connected", "NEVPNStatus.disconnected", "AppLifecycleState.paused"]:
            self.assertEqual(self.clean(text), text, text)
        for text in ["MyDoor.ir", "Platform.isIOS", "VpnStatus.Online", "Fast.online"]:
            self.assertEqual(self.clean(text), "<host>", text)

    def test_the_engines_own_tag_stays(self):
        line = "[ERROR:flutter/runtime/dart_vm_initializer.cc(40)] Unhandled Exception: lookup door.example.cc"
        out, found = kit.scrub(line)
        self.assertEqual(out, "[ERROR:flutter/runtime/dart_vm_initializer.cc(40)] Unhandled Exception: lookup <host>")
        self.assertEqual(found, {"host": 1})

    def test_no_file_ending_is_a_top_level_domain(self):
        for tld in ["app", "py", "sh", "md", "so", "mm", "cc", "zip", "mov", "car", "java", "dev", "io", "pid"]:
            self.assertNotIn(tld, kit.FILE_ENDINGS)

    def test_the_kits_own_file_names_stay(self):
        for text in ["Every reading: footprint-M1.csv", "scrubbed: log-V1.txt", "capture.pcap", "state.json"]:
            self.assertEqual(self.clean(text), text, text)

    def test_names_that_are_not_hosts_stay(self):
        for text in ["com.example.fortivavpn.tunnel-ext", "group.com.example.fortivavpn",
                     "fortiva/tunnel", "PacketTunnelProvider.swift", "state.json", "geoip.dat",
                     "FortivaCore.framework", "com.apple.network", "NEVPNStatus.connected", "VpnStatus.denied",
                     "vpn_service.dart:120", "e.g. this", "path /var/x/Runner.app/y",
                     "package:fortiva/services/core2/config_builder.dart:120"]:
            self.assertEqual(self.clean(text), text, text)

    def test_a_capital_does_not_hide_a_host(self):
        # A member is Type.member with a capital inside (CamelCase); a host
        # written with a capital first letter is not one.
        for text in ["Example.online", "Example.Online", "EXAMPLE.ONLINE", "Cdn.Example.Online"]:
            self.assertEqual(self.clean(text), "<host>", text)

    def test_mail_and_keys_go(self):
        self.assertEqual(self.clean("from someone@example.com"), "from <email>")
        key = base64.b64encode(bytes(range(40))).decode()
        self.assertEqual(self.clean(f"key {key}"), "key <token>")
        # A long name with no digit is not a key.
        name = "NEPacketTunnelNetworkSettingsDidChangeNotification"
        self.assertEqual(self.clean(name), name)

    def test_a_key_with_a_slash_goes_whole(self):
        # The standard base64 alphabet has "/", so many keys have one.
        for raw in [bytes(range(200, 232)), bytes(range(224, 256))]:
            key = base64.b64encode(raw).decode()
            self.assertIn("/", key)
            out, found = kit.scrub(f"key {key} end")
            self.assertEqual(out, "key <token> end", key)
            self.assertEqual(found, {"key or token": 1}, key)

    def test_the_value_after_a_keys_name_goes_whatever_its_length(self):
        short_key = base64.b64encode(bytes(range(16))).decode()  # 24 characters
        for text, want in [("pbk=abcdefghijklmnop/qrstuvwxyz0123456789ABCDEFG", "pbk=<key>"),
                           ("sid=0a1b2c3d", "sid=<key>"), ("shortIds: [\"0a1b\"]", "shortIds: [\"<key>\"]"),
                           (f"psk: {short_key}", "psk: <key>"), (f"\"password\": \"{short_key}\"", "\"password\": \"<key>\""),
                           ("privateKey = abc123", "privateKey = <key>"), ("obfs-password=x1", "obfs-password=<key>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"key or token": 1}, text)
        # A padded 128-bit key alone, and a path that is not a key.
        self.assertEqual(self.clean(f"got {short_key}"), "got <token>")
        for text in ["network key (FormatException: x)", "fortiva/services/core2/config_builder/core2_rules",
                     "lib/services/core2/config/rules2/check3/door", "password: <private>"]:
            self.assertEqual(self.clean(text), text, text)

    def test_a_percent_escape_brings_back_nothing_the_plain_text_lost(self):
        # The plain text is scrubbed first. Decoding it after that must not
        # give back what the first pass took out: a %20 in a link once ended
        # the link early in the decoded copy, and the rest came back.
        kcp = f"vless://{MADE_UP_ID}@door.example.com:443?type=kcp&path=%2Fa%20b&seed=hunter2abc&headerType=none#x"
        ws = f"vless://{MADE_UP_ID}@door.example.com:443?type=ws&path=%2F%20&spx=%2Fsecretpath&sid=0a1b#My%20Server"
        for text, want, counts in [(kcp, "<link>", {"link": 1}), (ws, "<link>", {"link": 1}),
                                   ("dial door.example.com%5F1 192.0.2.1", "dial <host>_1 <ipv4>",
                                    {"host": 1, "address": 1})]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, counts, text)
            for value in ["hunter2abc", "secretpath", "example", "0a1b", "My Server", "192.0.2"]:
                self.assertNotIn(value, out, text)
        # Encoded twice and three times, a link still goes whole.
        twice = urllib.parse.quote(urllib.parse.quote(VLESS, safe=""), safe="")
        self.assertEqual(self.clean(f"opened {twice} now"), "opened <link> now")
        self.assertEqual(self.clean(f"x {urllib.parse.quote(twice, safe='')} y"), "x <link> y")
        # What is not an escape stays.
        self.assertEqual(self.clean("100%25 done, 50% left"), "100% done, 50% left")

    def test_a_host_with_a_port_or_more_glued_on_goes(self):
        for text, want in [("door.example.com.443", "<host>.443"), ("door.example.com.443 > 192.0.2.4.51000",
                                                                     "<host>.443 > <ipv4>.51000"),
                           ("door.example.com_443", "<host>_443"), ("door.example.com-1", "<host>-1"),
                           ("door.example.com1", "<host>"), ("door.example.com_abc", "<host>"),
                           ("lookup door.example.online-v6: no such host", "lookup <host>: no such host")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found["host"], 1, text)
            self.assertNotIn("example", out, text)
        # The app's own names, files and values stay with anything glued on.
        for text in ["com.example.fortivavpn.tunnel-ext", "geoip.dat_1", "VpnStatus.connected_1",
                     "state.json-1", "version 2.5.0", "iOS 26.5.1"]:
            self.assertEqual(self.clean(text), text, text)

    def test_an_address_before_a_slash_and_any_number_goes(self):
        for text, want in [("198.51.100.7/443", "<ipv4>/443"), ("198.51.100.7/80", "<ipv4>/80"),
                           ("dial 198.51.100.7/443", "dial <ipv4>/443"), ("net 203.0.113.0/24", "net <ipv4>"),
                           ("net 203.0.113.0/32", "net <ipv4>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)

    def test_an_ipv6_address_with_a_letter_after_it_goes(self):
        for text, want in [("2001:db8::1x", "<ipv6>x"), ("2001:db8::1_443", "<ipv6>_443"),
                           ("to 2001:db8:85a3::8a2e:370:7334z", "to <ipv6>z")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {"address": 1}, text)
        # A C++ name has :: between words, and stays. It is built here, so
        # this file holds no text the public copy's scan reads as an address.
        for text in ["::".join(["std", "__1", "basic_string<char>"]), "::".join(["flutter", "Shell", "Create"])]:
            self.assertEqual(self.clean(text), text, text)

    def test_a_host_with_idna_dots_goes(self):
        # IDNA reads these three as a dot between labels.
        for dot in ["\u3002", "\uff0e", "\uff61"]:
            out, found = kit.scrub(f"sni door{dot}example{dot}com")
            self.assertEqual(out, "sni <host>", dot)
            self.assertEqual(found, {"host": 1}, dot)
        # A sentence in Chinese or Japanese ends with one, and stays.
        for text in ["\u8fde\u63a5\u6210\u529f\u3002\u8bf7\u7a0d\u5019", "\u3042\u308a\u304c\u3068\u3046\u3002\u6b21"]:
            self.assertEqual(self.clean(text), text, text)

    def test_only_a_source_file_makes_an_engine_tag(self):
        for text, want, kind in [("[ERROR:flutter/door.example.com(1)]", "[ERROR:flutter/<host>(1)]", "host"),
                                 ("[INFO:flutter/198.51.100.7(1)]", "[INFO:flutter/<ipv4>(1)]", "address"),
                                 ("[ERROR:flutter/door.example.cc(1)]", "[ERROR:flutter/<host>(1)]", "host")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {kind: 1}, text)
        tag = "[ERROR:flutter/shell/platform/darwin/ios/framework/Source/FlutterViewController.mm(1234)]"
        self.assertEqual(self.clean(tag), tag)

    def test_a_secret_named_without_equals_or_not_named_goes(self):
        for text, want in [("password secret123", "password <key>"), ("shortId 0a1b2c3d", "shortId <key>"),
                           ("auth: s3cr3t", "auth: <key>"), ("seed=hunter2abc", "seed=<key>"),
                           ("pass=hunter", "pass=<key>"), ("\"pass\": \"hunter\"", "\"pass\": \"<key>\""),
                           ("short id 0a1b2c3d4e5f6a7b", "short id <key>"),
                           ("udid 00008110001A2B3C4D5E801E", "udid <device-id>")]:
            out, found = kit.scrub(text)
            self.assertEqual(out, want, text)
            self.assertEqual(sum(found.values()), 1, text)
        # Words after a key's name, the kit's own verdicts, a memory address
        # and a short commit stay.
        for text in ["password changed", "token refreshed", "public key set", "auth token",
                     "pass: peak 31.2 MiB, under 40, one run", "Privacy: pass, no link", "0x0000000102a3b4c5",
                     "commit eb8fc12b486b"]:
            self.assertEqual(self.clean(text), text, text)

    def test_the_end_of_a_value_cut_short_goes(self):
        # The app cuts a Details value at 160 characters, maybe inside an
        # address. Only a value that may have been cut loses its last numbers.
        for text in ["dial tcp 45.12", "dial tcp 45.12.7", "dial tcp 45.12."]:
            out, found = kit.scrub(text, cut=True)
            self.assertEqual(out.split()[-1][:6], "<ipv4>", text)
            self.assertEqual(found, {"address": 1}, text)
        for text in ["iOS 26.5", "footprint_peak_mib 27.1", "dial tcp 45.12.7", "dial tcp 198"]:
            self.assertEqual(self.clean(text), text, text)

    def test_a_cut_inside_one_number_or_one_group_or_a_hosts_first_label_goes(self):
        for text, want, kind in [("dial tcp 198", "dial tcp <ipv4>", "address"),
                                 ("address = 2001:db8", "address = <ipv6>", "address"),
                                 ("address = 2001:", "address = <ipv6>", "address"),
                                 ("dial [fe80::1%en", "dial [<ipv6>", "address"),
                                 ("address = 2001:db8::198.51", "address = <ipv6>", "address"),
                                 ("dial tcp ...198", "dial tcp ...<ipv4>", "address"),
                                 ("lookup: 'door.", "lookup: '<cut>", "word cut short"),
                                 ("lookup: 'doo", "lookup: '<cut>", "word cut short")]:
            out, found = kit.scrub(text, cut=True)
            self.assertEqual(out, want, text)
            self.assertEqual(found, {kind: 1}, text)
        # A value that ends in punctuation keeps its last word.
        self.assertEqual(kit.scrub("refused, errno = 61)", cut=True), ("refused, errno = 61)", {}))

    def test_a_cut_inside_a_host_with_an_address_among_its_labels_leaves_none_of_it(self):
        # The address is taken out, and the rest of the word around it too.
        for text in ["address = door.198.51.", "address = door.198.51.1", "address = door.198.51.100",
                     "address = door.198.51.100.7", "address = door.198.51.100.7.e",
                     "address = door.198.51.100.7.example.n", "address = a-b.203.0.113.9.example.c"]:
            out, found = kit.scrub(text, cut=True)
            self.assertEqual(out, "address = <cut>", text)
            self.assertEqual(found, {"address": 1, "word cut short": 1}, text)
        # What is glued after a placeholder at the end is the rest of its value.
        self.assertEqual(kit.scrub("dial tcp 198.51.100.7.53", cut=True), ("dial tcp <ipv4>", {"address": 1}))

    def test_a_cut_at_any_point_of_an_address_a_host_or_an_id_leaves_none_of_it(self):
        for value in ["198.51.100.7", "2001:db8:85a3::8a2e:370:7334", "::ffff:198.51.100.7", "fe80::1%en0",
                      "door.example.com", MADE_UP_ID, "door.198.51.100.7.example.net", "a-b.203.0.113.9.example.com",
                      "door7.198.51.100.7.example.org"]:
            for before in ["dial tcp ", "address = ", "lookup: '", "dial [", "x.", "...", "/", "=", "_", "-"]:
                for end in range(1, len(value) + 1):
                    text = before + value[:end]
                    out, found = kit.scrub(text, cut=True)
                    if re.search(r"[0-9A-Za-z]", value[:end]):
                        self.assertTrue(found, text)
                    left = re.sub(r"<[^<>]*>", "", out)
                    self.assertNotRegex(left[len(before.rstrip()):], r"[0-9A-Za-z]", text)

    def test_known_values_go_first(self):
        out, found = kit.scrub("Test Phone at 192.0.2.5", ["Test Phone"])
        self.assertEqual(out, "<device> at <ipv4>")
        self.assertEqual(found["device name or id"], 1)

    def test_nothing_private_is_left(self):
        text = (f"{VLESS} {MADE_UP_ID} 192.0.2.1 2001:db8::5 www.example.net someone@example.com "
                f"{MADE_UP_UDID}")
        out = self.clean(text)
        for value in [MADE_UP_ID, "192.0.2", "2001:db8", "example.net", "example.com", "someone", MADE_UP_UDID]:
            self.assertNotIn(value, out)
        self.assertEqual(kit.findings(out), {})

    def test_describe(self):
        self.assertEqual(kit.describe(kit.findings("plain words")), "nothing private")
        self.assertEqual(kit.describe(kit.findings("192.0.2.1 and 192.0.2.2")), "2 address")


def devicectl_listing() -> dict:
    """A `devicectl list devices` answer: a simulator, an iPhone on a cable
    and an iPad that is away."""
    def entry(reality, kind, model, ios, transport, tunnel, ident, udid, name):
        return {
            "identifier": ident,
            "connectionProperties": {"pairingState": "paired", "transportType": transport, "tunnelState": tunnel},
            "deviceProperties": {"name": name, "osVersionNumber": ios, "developerModeStatus": "enabled"},
            "hardwareProperties": {"reality": reality, "platform": "iOS", "deviceType": kind,
                                   "marketingName": model, "udid": udid},
        }
    return {"result": {"devices": [
        entry("simulated", "iPhone", "iPhone 17 Pro", "26.5", "sameMachine", "disconnected", OTHER_ID, OTHER_ID, "Sim"),
        entry("physical", "iPhone", "iPhone 16 Pro", "26.6", "wired", "connected", MADE_UP_CORE_ID, MADE_UP_UDID,
              "Test Phone"),
        entry("physical", "iPad", "iPad Air 11-inch (M2)", "26.4", "localNetwork", "unavailable", MADE_UP_ID,
              "00008103-000A1B2C3D4E5F60", "Test Tablet"),
    ]}}


class DeviceTests(unittest.TestCase):
    def setUp(self):
        self.devices = kit.parse_devices(devicectl_listing())

    def test_only_physical_devices(self):
        self.assertEqual([d.model for d in self.devices], ["iPad Air 11-inch (M2)", "iPhone 16 Pro"])

    def test_the_table_names_no_id_and_no_name(self):
        table = kit.device_table(self.devices)
        self.assertIn("iPhone 16 Pro, iOS 26.6, cable", table)
        self.assertIn("iPad Air 11-inch (M2), iOS 26.4, not reachable", table)
        for value in [MADE_UP_CORE_ID, MADE_UP_UDID, MADE_UP_ID, "Test Phone", "Test Tablet"]:
            self.assertNotIn(value, table)

    def test_the_one_reachable_device_is_picked(self):
        chosen = kit.pick_device(self.devices, None)
        self.assertEqual(chosen.model, "iPhone 16 Pro")
        self.assertEqual(chosen.udid, MADE_UP_UDID)
        self.assertEqual(chosen.slug, "iphone-16-pro")

    def test_a_pick_that_cannot_work_says_why(self):
        with self.assertRaises(kit.KitError) as away:
            kit.pick_device(self.devices, 1)
        self.assertIn("connect it by cable", str(away.exception))
        with self.assertRaises(kit.KitError):
            kit.pick_device(self.devices, 9)
        with self.assertRaises(kit.KitError) as none:
            kit.pick_device([], None)
        self.assertIn("Trust", str(none.exception))

    def test_a_plain_name_is_not_taken_out_of_the_results(self):
        # A new iPad is named "iPad". Taking that word out would turn every
        # "iPad" of the results into "<device>".
        plain = kit.Device(MADE_UP_CORE_ID, MADE_UP_UDID, ["iPad", "iPad Air 11-inch (M2)"], "iPad",
                           "iPad Air 11-inch (M2)", "26.4", "wired", "connected", True, "enabled")
        self.assertEqual(plain.secrets, [MADE_UP_CORE_ID, MADE_UP_UDID])
        self.assertEqual(kit.scrub("Install on the iPad", plain.secrets)[0], "Install on the iPad")
        named = kit.Device(MADE_UP_CORE_ID, MADE_UP_UDID, ["Test Tablet", ""], "iPad", "iPad Air", "26.4",
                           "wired", "connected", True, "")
        self.assertEqual(named.secrets, [MADE_UP_CORE_ID, MADE_UP_UDID, "Test Tablet"])

    def test_the_results_folder_keeps_a_given_folders_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            given = Path(tmp)
            given.chmod(0o755)
            folder = kit.results_folder(given, self.devices[1], dt.date(2026, 12, 8))
            self.assertEqual(folder.name, "2026-12-08-iphone-16-pro")
            self.assertEqual(given.stat().st_mode & 0o777, 0o755)
            self.assertEqual(folder.stat().st_mode & 0o777, 0o700)

    def test_tool_errors_lose_the_ids(self):
        tools = kit.Tools(self.devices[1].secrets)
        said = tools.safe(f"ERROR: no device with udid {MADE_UP_UDID} named Test Phone")
        self.assertNotIn(MADE_UP_UDID, said)
        self.assertNotIn("Test Phone", said)


def activity_export() -> bytes:
    """An `xctrace export` of activity-monitor-process-live as Xcode 27
    writes it, cut to four columns: a value is written once with an id and
    referred to later with ref. tunnel-ext starts again halfway (a new pid)."""
    return b"""<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[9]'><schema name="activity-monitor-process-live">
<col><mnemonic>start</mnemonic></col><col><mnemonic>process</mnemonic></col>
<col><mnemonic>duration</mnemonic></col><col><mnemonic>memory-physical-footprint</mnemonic></col></schema>
<row><start-time id="1" fmt="00:00.000">0</start-time><process id="2" fmt="tunnel-ext (501)"><pid id="3" fmt="501">501</pid></process><duration id="4">1000000000</duration><size-in-bytes id="5" fmt="20.00 MiB">20971520</size-in-bytes></row>
<row><start-time ref="1"/><process id="6" fmt="SpringBoard (40)"><pid id="7" fmt="40">40</pid></process><duration ref="4"/><size-in-bytes id="8" fmt="90 MiB">94371840</size-in-bytes></row>
<row><start-time id="9" fmt="00:01.000">60000000000</start-time><process ref="2"/><duration ref="4"/><size-in-bytes id="10" fmt="31.50 MiB">33030144</size-in-bytes></row>
<row><start-time id="11" fmt="00:02.000">120000000000</start-time><process id="12" fmt="tunnel-ext (777)"><pid id="13" fmt="777">777</pid></process><duration ref="4"/><size-in-bytes ref="5"/></row>
<row><start-time id="14" fmt="00:02.000">120000000000</start-time><process id="15" fmt="Runner (600)"><pid id="16" fmt="600">600</pid></process><duration ref="4"/><sentinel/></row>
<row><start-time id="17" fmt="00:03.000">180000000000</start-time><process ref="15"/><duration ref="4"/><size-in-bytes ref="8"/></row>
</node></trace-query-result>
"""


class FootprintTests(unittest.TestCase):
    def test_the_export_is_read_with_its_refs(self):
        samples = kit.parse_activity_export(io.BytesIO(activity_export()))
        ext = [(s.seconds, s.pid, s.mib) for s in samples if s.process == "tunnel-ext"]
        self.assertEqual(ext, [(0.0, 501, 20.0), (60.0, 501, 31.5), (120.0, 777, 20.0)])
        # The row with no memory (a sentinel) is skipped; SpringBoard is not ours.
        self.assertEqual([(s.seconds, s.mib) for s in samples if s.process == "Runner"], [(180.0, 90.0)])

    def test_a_restart_fails_the_pass_mark(self):
        samples = kit.parse_activity_export(io.BytesIO(activity_export()))
        summary = kit.summarise(samples, "tunnel-ext", gap_seconds=90)
        self.assertEqual(summary["peak_mib"], 31.5)
        self.assertEqual(summary["peak_minute"], 1.0)
        self.assertEqual(summary["runs"], 2)
        self.assertTrue(kit.verdict(summary).startswith("FAIL"))
        self.assertIn("started 1 more time", kit.verdict(summary))

    def test_a_steady_extension_passes(self):
        samples = [kit.Sample(t * 10.0, "tunnel-ext", 501, 20 + (t % 5)) for t in range(181)]
        summary = kit.summarise(samples, "tunnel-ext", recorded_seconds=1800)
        self.assertEqual(kit.verdict(summary), "pass: peak 24 MiB, under 40, one run")

    def test_a_high_peak_or_a_gap_fails(self):
        samples = [kit.Sample(t * 10.0, "tunnel-ext", 501, 20.0) for t in range(30)]
        samples.append(kit.Sample(300.0, "tunnel-ext", 501, 41.2))
        samples.append(kit.Sample(900.0, "tunnel-ext", 501, 22.0))
        said = kit.verdict(kit.summarise(samples, "tunnel-ext"))
        self.assertIn("peak 41.2 MiB is not under 40", said)
        self.assertIn("no reading for 10.0 min", said)

    def gap_series(self, minutes: float) -> list:
        """Readings every 10 s for 5 minutes, none for [minutes], then 5
        minutes more."""
        first = [kit.Sample(t * 10.0, "tunnel-ext", 501, 20.0) for t in range(31)]
        resume = 300 + minutes * 60
        return first + [kit.Sample(resume + t * 10.0, "tunnel-ext", 501, 21.0) for t in range(31)]

    def test_a_locked_phone_that_slept_passes(self):
        # M1's 2 minute lock: the extension is told of the sleep 4 s after
        # its last reading and of the wake 2 min later, and reads again 7 s
        # after the wake.
        samples = self.gap_series(127 / 60)
        summary = kit.summarise(samples, "tunnel-ext", asleep=[(304.0, 420.0)])
        self.assertEqual(summary["missing_minutes"], 0)
        self.assertEqual(summary["asleep_minutes"], 2.1)
        self.assertEqual(kit.verdict(summary), "pass: peak 21.0 MiB, under 40, one run, asleep 2.1 min")
        self.assertIn("asleep 2.1 min", kit.summary_line(summary))

    def test_the_same_gap_with_no_sleep_fails(self):
        summary = kit.summarise(self.gap_series(127 / 60), "tunnel-ext")
        self.assertIn("no reading for 2.1 min while the phone was awake", kit.verdict(summary))

    def test_a_sleep_does_not_explain_minutes_awake(self):
        # It slept for 1 minute, then was awake with no reading for 4 more.
        samples = self.gap_series(5.0)
        summary = kit.summarise(samples, "tunnel-ext", asleep=[(305.0, 365.0)])
        self.assertEqual(summary["missing_minutes"], 5.0)
        self.assertTrue(kit.verdict(summary).startswith("FAIL"))
        # A wake long before the readings start again is the same.
        summary = kit.summarise(samples, "tunnel-ext", asleep=[(305.0, 400.0)])
        self.assertTrue(kit.verdict(summary).startswith("FAIL"))

    def test_two_sleeps_in_one_gap(self):
        samples = self.gap_series(4.0)
        asleep = [(305.0, 400.0), (420.0, 530.0)]
        self.assertEqual(kit.summarise(samples, "tunnel-ext", asleep=asleep)["missing_minutes"], 0)
        # A sleep with no wake in the window lasts to its end.
        self.assertTrue(kit.slept_through(300.0, 900.0, [(310.0, float("inf"))], 30.0))

    def test_readings_that_stop_early_fail(self):
        samples = [kit.Sample(t * 10.0, "tunnel-ext", 501, 20.0) for t in range(60)]
        said = kit.verdict(kit.summarise(samples, "tunnel-ext", recorded_seconds=1800))
        self.assertIn("readings cover 9.8 of 30.0 min", said)

    def test_no_reading(self):
        self.assertTrue(kit.verdict(kit.summarise([], "tunnel-ext")).startswith("no reading"))

    def test_the_csv_numbers_each_run(self):
        samples = kit.parse_activity_export(io.BytesIO(activity_export()))
        csv = kit.samples_csv(samples).splitlines()
        self.assertEqual(csv[0], "seconds,minute,process,run,reading,mib")
        self.assertIn("120.0,2.0,tunnel-ext,2,footprint,20.0", csv)
        self.assertNotIn("777", "".join(csv))


def log_lines() -> list[str]:
    """`log show --style ndjson` lines of our two processes."""
    def event(seconds, process, sender, message, pid=321, subsystem=""):
        stamp = (dt.datetime(2026, 12, 8, 10, 0, 0) + dt.timedelta(seconds=seconds)).strftime("%Y-%m-%d %H:%M:%S.%f")
        return json.dumps({
            "timestamp": stamp + "-0600", "eventType": "logEvent", "processID": pid,
            "processImagePath": f"/private/var/containers/Bundle/Application/X/Runner.app/{process}",
            "senderImagePath": f"/usr/lib/{sender}", "subsystem": subsystem, "eventMessage": message,
        })
    ours = "com.example.fortivavpn.tunnel-ext"
    return [
        "Filtering the log data using \"process == ...\"",
        event(0, "tunnel-ext", "tunnel-ext", "start", subsystem=ours),
        event(1, "tunnel-ext", "tunnel-ext", "doors ready: 5", subsystem=ours),
        event(2, "tunnel-ext", "tunnel-ext", "connected", subsystem=ours),
        event(10, "tunnel-ext", "tunnel-ext", "go heap 8.2 MiB, peak 8.2 MiB, goroutines 41", subsystem=ours),
        event(20, "tunnel-ext", "tunnel-ext", "go heap 11.9 MiB, peak 11.9 MiB, goroutines 57", subsystem=ours),
        event(24, "tunnel-ext", "tunnel-ext", "sleep", subsystem=ours),
        event(80, "tunnel-ext", "tunnel-ext", "wake", subsystem=ours),
        event(85, "tunnel-ext", "tunnel-ext", "go heap 9.0 MiB, peak 11.9 MiB, goroutines 44", subsystem=ours),
        event(86, "tunnel-ext", "tunnel-ext", "network changed", subsystem=ours),
        event(88, "Runner", "Flutter", "flutter: VpnService: tunnel memory: footprint 22.4 MiB, peak 27.3 MiB; "
              "Go heap 9.0 MiB, peak 11.9 MiB; goroutines 44"),
        event(40, "tunnel-ext", "NetworkExtension", "provider <private> started with 2 routes"),
        event(41, "Runner", "CFNetwork", f"Task <{OTHER_ID.upper()}>.<1> finished"),
        event(42, "Runner", "libnetwork.dylib", "connected to 203.0.113.9:443"),
        event(43, "Runner", "Flutter", "flutter: HomeScreen: check failed for https://door.example.net/x"),
        event(44, "Runner", "NetworkExtension", "failed to save the configuration: Error Domain=NEVPNErrorDomain "
              "Code=5 \"permission denied\""),
        event(45, "Runner", "Flutter", "flutter: connect failed: [NEVPNErrorDomain] code=5"),
        event(90, "tunnel-ext", "tunnel-ext", "stop 1", subsystem=ours),
        event(90.04, "tunnel-ext", "tunnel-ext", "on demand off after stop 1", subsystem=ours),
        event(91, "SpringBoard", "SpringBoard", "not ours at 192.0.2.77"),
    ]


def flutter_events(messages: list[str]) -> list[dict]:
    """Log events of Dart lines in the app, a second apart."""
    def event(seconds: int, message: str) -> str:
        stamp = (dt.datetime(2026, 12, 8, 10, 0, 0) + dt.timedelta(seconds=seconds)).strftime("%Y-%m-%d %H:%M:%S.%f")
        return json.dumps({"timestamp": stamp + "-0600", "eventType": "logEvent", "processID": 321,
                           "processImagePath": "/private/var/containers/Bundle/Application/X/Runner.app/Runner",
                           "senderImagePath": "/usr/lib/Flutter", "eventMessage": message})
    return list(kit.log_events(event(i, m) for i, m in enumerate(messages)))


def extension_events(messages: list[str]) -> list[dict]:
    """Log events of the extension's own lines, a second apart."""
    def event(seconds: int, message: str) -> str:
        stamp = (dt.datetime(2026, 12, 8, 10, 0, 0) + dt.timedelta(seconds=seconds)).strftime("%Y-%m-%d %H:%M:%S.%f")
        return json.dumps({"timestamp": stamp + "-0600", "eventType": "logEvent", "processID": 321,
                           "processImagePath": "/private/var/containers/Bundle/Application/X/Runner.app/tunnel-ext",
                           "senderImagePath": "/usr/lib/tunnel-ext",
                           "subsystem": "com.example.fortivavpn.tunnel-ext", "eventMessage": message})
    return list(kit.log_events(event(i, m) for i, m in enumerate(messages)))


class LogTests(unittest.TestCase):
    def setUp(self):
        self.events = list(kit.log_events(log_lines()))

    def test_the_memory_lines(self):
        mem = kit.memory_from_log(self.events)
        self.assertEqual([(s.seconds, s.mib, s.kind) for s in mem.heap],
                         [(10.0, 8.2, "go heap"), (20.0, 11.9, "go heap"), (85.0, 9.0, "go heap")])
        self.assertEqual([(s.seconds, s.mib, s.pid) for s in mem.footprint], [(88.0, 22.4, -1)])
        self.assertEqual(mem.footprint_peak, 27.3)
        self.assertEqual(mem.asleep, [(24.0, 80.0)])

    def test_the_log_verdict_takes_the_highest_footprint_peak(self):
        mem = kit.memory_from_log(self.events)
        summary = kit.log_summary(mem, {"footprint_peak_mib": 29.5})
        self.assertEqual(summary["peak_mib"], 29.5)
        self.assertEqual(summary["heap_peak_mib"], 11.9)
        self.assertEqual(summary["missing_minutes"], 0)
        self.assertEqual(summary["asleep_minutes"], 1.1)
        self.assertEqual(kit.verdict(summary), "pass: peak 29.5 MiB, under 40, one run, asleep 1.1 min")
        line = kit.summary_line(summary)
        self.assertIn("3 Go heap readings", line)
        self.assertIn("footprint peak 29.5 MiB (the app's lines and the extension's record)", line)
        self.assertEqual(kit.log_summary(mem, {})["peak_mib"], 27.3)
        self.assertTrue(kit.verdict(kit.log_summary(mem, {"footprint_peak_mib": 40.0})).startswith("FAIL"))

    def test_without_the_memory_lines_the_log_gives_no_verdict(self):
        old = [e for e in self.events if "heap" not in e["eventMessage"]]
        said = kit.verdict(kit.log_summary(kit.memory_from_log(old), {"footprint_peak_mib": 20.0}))
        self.assertTrue(said.startswith("no reading"))
        self.assertIn("design PR 14", said)

    def test_sleep_spans_from_another_origin(self):
        origin = kit.parse_log_time("2026-12-08 09:59:50.000000-0600")
        self.assertEqual(kit.sleep_spans(self.events, origin), [(34.0, 90.0)])
        unwoken = [e for e in self.events if e["eventMessage"] != "wake"]
        self.assertEqual(kit.sleep_spans(unwoken, origin), [(34.0, float("inf"))])

    def test_the_tunnels_life_in_order(self):
        life = kit.life_lines(self.events)
        self.assertEqual([line.split(" ", 1)[1] for line in life],
                         ["start", "doors ready: 5", "connected", "sleep", "wake", "network changed",
                          "stop 1 (the person stopped it)", "on demand off after stop 1"])

    def test_the_network_lines_say_what_changed(self):
        # The number is a bit for each word: interfaces 4 and addresses 8
        # make 12, back is 512, and 2048 is a bit the kit does not know. A
        # line with no number comes from an older build.
        events = extension_events(["network changed 1", "network unchanged 12 times", "network changed 12",
                                   "network changed 512", "network unchanged 3 times", "network changed",
                                   "network changed 2048"])
        self.assertEqual([line.split(" ", 1)[1] for line in kit.life_lines(events)],
                         ["network changed 1 (first)", "network unchanged 12 times",
                          "network changed 12 (interfaces, addresses)", "network changed 512 (back)",
                          "network unchanged 3 times", "network changed", "network changed 2048 (other)"])
        self.assertEqual(kit.network_line(events),
                         "Network lines: changed 5 time(s) (first 1, interfaces 1, addresses 1, back 1, other 1, "
                         "no words 1), unchanged 15 time(s) in 2 line(s)")
        self.assertEqual(kit.network_line([]), "Network lines: changed 0 time(s), unchanged 0 time(s) in 0 line(s)")
        self.assertFalse(kit.LIFE_LINES.match("network changed 12 at 192.0.2.1"))
        self.assertFalse(kit.LIFE_LINES.match("network unchanged 3 times on 192.0.2.1"))

    def test_the_network_words_are_the_swift_ones(self):
        # A word added or moved in PathKey.words and not here would name the
        # wrong parts in `collect`.
        swift = (Path(__file__).resolve().parent.parent / "Shared" / "PathFacts.swift").read_text()
        listed = re.search(r"static let words = \[([^\]]*)\]", swift)
        self.assertIsNotNone(listed)
        self.assertEqual(tuple(re.findall(r'"([a-z0-9]+)"', listed.group(1))), kit.NETWORK_WORDS)

    def test_a_start_that_kept_the_last_end_is_in_the_life(self):
        # Connect On Demand started the tunnel again after iOS ended it.
        self.assertTrue(kit.LIFE_LINES.match("kept the end of the last start"))
        self.assertFalse(kit.LIFE_LINES.match("kept the end of the last start at 192.0.2.1"))

    def test_what_the_extension_did_with_connect_on_demand_is_in_the_life(self):
        for line in ("on demand off after stop 1", "on demand already off at stop 1",
                     "on demand on after a start outside the app", "on demand already on at start",
                     "on demand load failed, code 5", "on demand save failed, code -1",
                     "on demand save took too long", "on demand not changed: no configuration",
                     "on demand not changed: a newer start or stop"):
            self.assertTrue(kit.LIFE_LINES.match(line), line)
        self.assertFalse(kit.LIFE_LINES.match("on demand off after stop 1 for 192.0.2.1"))
        self.assertFalse(kit.LIFE_LINES.match("on demand on after a start outside the app at 192.0.2.1"))

    def test_the_kit_knows_every_line_the_swift_code_writes(self):
        # Each os_log format with its numbers filled in, an error code as 1
        # and as -1: the extension's must match LIFE_LINES, but for its
        # memory lines, and the app's must match APP_LINES. A line reworded
        # in Swift and not here would drop out of `collect` with no test
        # failing. The trims are memory lines: the record counts them, and
        # `collect` prints them from the record.
        ios = Path(__file__).resolve().parent.parent
        memory = ("go heap ", "footprint every ", "trim at ")

        def formats(*paths: Path) -> list[str]:
            found = []
            for path in paths:
                found += re.findall(r'os_log\(\s*"((?:[^"\\]|\\.)*)"', path.read_text())
            return found

        number = r"%(?:\{public\})?l?[du]"

        def filled(fmt: str, code: str) -> list[str]:
            return [re.sub(number, "1", re.sub(r"(code[ =])" + number, r"\g<1>" + code, fmt)) for code in ("1", code)]

        extension = formats(ios / "tunnel-ext" / "PacketTunnelProvider.swift")
        app = formats(*sorted((ios / "Runner").glob("*.swift")))
        self.assertGreater(len(extension), 20)
        self.assertGreater(len(app), 20)
        for fmt in extension:
            if fmt.startswith(memory):
                continue
            for line in filled(fmt, "-1"):
                self.assertTrue(kit.LIFE_LINES.match(line), f"extension: {line}")
        for fmt in app:
            for line in filled(fmt, "-1"):
                self.assertTrue(kit.APP_LINES.match(line), f"app: {line}")

    def test_the_tunnels_own_check_is_in_the_life(self):
        for line in ["self check passed, checks 2", "self check stalled, stalls 1 of 3", "self check not run",
                     "self check ended at sleep"]:
            self.assertTrue(kit.LIFE_LINES.match(line), line)
        self.assertFalse(kit.LIFE_LINES.match("self check stalled at 192.0.2.1"))

    def test_the_vpn_error_codes(self):
        codes = kit.vpn_errors(self.events)
        self.assertEqual(codes, {5: 2})
        self.assertEqual(kit.vpn_error_line(codes),
                         "NEVPNErrorDomain codes in the app's lines: 5 (configurationReadWriteFailed) in 2 line(s)")
        self.assertEqual(kit.vpn_error_line(kit.vpn_errors([])), "NEVPNErrorDomain codes in the app's lines: none")

    def test_the_apps_own_lines(self):
        def event(seconds: int, process: str, message: str) -> str:
            stamp = (dt.datetime(2026, 12, 8, 11, 0, 0) + dt.timedelta(seconds=seconds)).strftime(
                "%Y-%m-%d %H:%M:%S.%f")
            return json.dumps({"timestamp": stamp + "-0600", "eventType": "logEvent", "processID": 321,
                               "processImagePath": f"/private/var/containers/Bundle/Application/X/Runner.app/{process}",
                               "senderImagePath": f"/usr/lib/{process}", "subsystem": "com.example.fortivavpn",
                               "eventMessage": message})
        events = list(kit.log_events([
            event(0, "Runner", "other vpn: no; scoped interfaces: tun 0, ipsec 0, ppp 0, tap 0, other 2"),
            event(5, "Runner", "flutter: DeviceService: registered"),
            event(9, "Runner", "other vpn: yes; scoped interfaces: tun 1, ipsec 0, ppp 0, tap 0, other 2"),
            event(12, "Runner", "other vpn: unknown"),
            event(20, "Runner", "channel error PERMISSION_DENIED: NEVPNErrorDomain code=5"),
            event(21, "Runner", "channel error EXCEPTION while saving: another domain, code -1009"),
            event(22, "tunnel-ext", "other vpn: yes; scoped interfaces: tun 1, ipsec 0, ppp 0, tap 0, other 0"),
            event(23, "Runner", "other vpn: maybe"),
            event(30, "Runner", "on demand 1 after event 1"),
            event(31, "Runner", "on demand 0 after event 101"),
            event(32, "Runner", "on demand save failed, code 5"),
            event(33, "Runner", "on demand 2 after event 1"),
            event(40, "Runner", "restart after stop 17"),
            event(43, "Runner", "on demand 1 after event 5"),
            event(44, "Runner", "restart connected"),
            event(50, "Runner", "restart failed"),
            event(51, "Runner", "restart failed, code 2"),
            event(52, "Runner", "restart skipped 3"),
            event(53, "Runner", "restart after stop"),
            event(54, "Runner", "on demand wish 1 from iOS"),
            event(55, "Runner", "reload after stop failed, code 4"),
            event(56, "Runner", "on demand wish 1 after a start outside the app"),
        ]))
        self.assertEqual(kit.app_lines(events), [
            "11:00:00 other vpn: no; scoped interfaces: tun 0, ipsec 0, ppp 0, tap 0, other 2",
            "11:00:09 other vpn: yes; scoped interfaces: tun 1, ipsec 0, ppp 0, tap 0, other 2",
            "11:00:12 other vpn: unknown",
            "11:00:20 channel error PERMISSION_DENIED: NEVPNErrorDomain code=5 (configurationReadWriteFailed)",
            "11:00:21 channel error EXCEPTION while saving: another domain, code -1009",
            "11:00:30 on demand 1 after event 1",
            "11:00:31 on demand 0 after event 101",
            "11:00:32 on demand save failed, code 5",
            "11:00:40 restart after stop 17",
            "11:00:43 on demand 1 after event 5",
            "11:00:44 restart connected",
            "11:00:50 restart failed",
            "11:00:51 restart failed, code 2",
            "11:00:52 restart skipped 3",
            "11:00:54 on demand wish 1 from iOS",
            "11:00:55 reload after stop failed, code 4",
            "11:00:56 on demand wish 1 after a start outside the app",
        ])
        self.assertEqual(kit.vpn_errors(events), {5: 1})
        scan = kit.scan_events(events)
        self.assertEqual(scan["ours"], 0)
        self.assertEqual(scan["counts"], {})

    def test_the_scan_fails_on_our_own_lines_only(self):
        scan = kit.scan_events(self.events)
        self.assertEqual(scan["ours"], 1)
        self.assertEqual(scan["counts"][("Runner", "ours")], {"url": 1})
        # The CFNetwork task id is not counted; the system's address is.
        self.assertEqual(scan["counts"][("Runner", "system")], {"address": 1})
        self.assertNotIn(("tunnel-ext", "ours"), scan["counts"])
        said = "\n".join(kit.scan_lines(scan))
        self.assertIn("Privacy: FAIL, 1 private values in lines our code wrote", said)
        self.assertIn("tunnel-ext: 12 log lines, 1 values redacted by iOS", said)
        self.assertNotIn("SpringBoard", said)

    def test_an_address_after_a_dot_in_our_lines_fails_the_scan(self):
        lines = [json.dumps({"timestamp": "2026-12-08 10:00:00.000000-0600", "eventType": "logEvent",
                             "processID": 321, "processImagePath": "/private/var/containers/Bundle/Application/X/"
                             "Runner.app/Runner", "senderImagePath": "/usr/lib/Flutter", "eventMessage": message})
                 for message in ["flutter: dialling...198.51.100.7:443", "flutter: fallback.2001:db8::7 failed"]]
        events = list(kit.log_events(lines))
        scan = kit.scan_events(events)
        self.assertEqual(scan["ours"], 2)
        self.assertEqual(scan["counts"][("Runner", "ours")], {"address": 2})
        self.assertIn("Privacy: FAIL", "\n".join(kit.scan_lines(scan)))
        text = kit.scrubbed_log(events, [])
        for value in ["198.51", "100.7", "db8"]:
            self.assertNotIn(value, text)

    def test_a_line_ios_cut_at_1024_bytes_loses_its_last_word(self):
        # iOS keeps only the first 1024 bytes of a log line, so a long Dart
        # line may end inside a value.
        head = "flutter: ConnectFlow: connect threw: TunnelCallException(start_failed: dial failed > "
        ends = [" dial tcp 198.51", " Failed host lookup: 'door.example.c", " address = 2001:db8",
                " uuid " + MADE_UP_ID[:28]]
        messages = [head + "y" * (1024 - len(head) - len(end)) + end for end in ends]
        self.assertEqual({len(m.encode()) for m in messages}, {1024})
        events = flutter_events(messages)
        scan = kit.scan_events(events)
        self.assertEqual(scan["counts"][("Runner", "ours")], {"address": 2, "word cut short": 2})
        self.assertIn("Privacy: FAIL, 4 private values in lines our code wrote", "\n".join(kit.scan_lines(scan)))
        text = kit.scrubbed_log(events, [])
        for value in ["198", "door", "example", "2001", "db8", MADE_UP_ID[:8], "8776"]:
            self.assertNotIn(value, text)
        # A long line that ends in punctuation, and a short line, keep
        # their last word.
        same = flutter_events([head + "y" * (1024 - len(head) - 1) + ")", "flutter: connect took 1.5"])
        self.assertIn("Privacy: pass", "\n".join(kit.scan_lines(kit.scan_events(same))))
        self.assertIn("took 1.5", kit.scrubbed_log(same, []))

    def test_a_text_dart_cut_loses_the_values_it_was_cut_inside(self):
        # FormatException's text as debugPrint writes it, a log line for
        # each line: its own line, the text it could not read (78
        # characters at most, with ... where Dart cut it, or up to the end
        # of a text that was cut short), and a mark under the error.
        def report(problem: str, at: int) -> str:
            return f"flutter: Store: could not read the saved list (FormatException: {problem} (at character {at})"
        caret = "flutter:" + " " * 40 + "^"
        token = "Q2hhbmdlTWVQbGVhc2UxMjM0NTY3ODkwYWJjZGVmZ2g"
        slices = {
            ("Unterminated string", 62): 'flutter: [{"host":"one.example.net","ip":"198.51.100.7","v6":"2001:db8',
            ("Unexpected end of input", 151): 'flutter: ...y":"' + token + '"},{"host":"seven.example.or',
            ("Unexpected character", 22): ('flutter: [{"ip":"198.51.100.7"x"v6":"2001:db8::7","key":"Q2hhbmdl",'
                                           '"host":"one.examp...'),
            ("Unexpected end of input", 140): ('flutter: ...0.7","v6":"2001:db8::7"},{"host":"two.example.org",'
                                               '"ip":"203.0.1'),
        }
        self.assertEqual([len(text) - len("flutter: ") for text in list(slices.values())[1:3]], [78, 78])
        dart = [line for (problem, at), text in slices.items() for line in [report(problem, at), text, caret, "flutter: )"]]
        # The same texts on their own, and the shortest, which Dart shows whole.
        alone = ['flutter: {"list":["198.51', 'flutter: [{"host":"one.example.c', 'flutter: {"v6":"2001:db8',
                 # Dart's ... followed by a dot of the value it cut.
                 'flutter: ....net","v6":"2001:db8::7"}]', 'flutter: ....100.7","v6":"2001:db8::7"}]']
        alone += list(slices.values())
        cut_values = ["198", "0.7", "203", "0.1", "2001", "db8", "one.", "two.", "seven", "exa", "Q2hh", "...y", ".net",
                      "100"]
        for messages in [dart, alone] + [[m] for m in alone]:
            events = flutter_events(messages)
            scan = kit.scan_events(events)
            self.assertTrue(scan["ours"], messages)
            self.assertIn("Privacy: FAIL", "\n".join(kit.scan_lines(scan)), messages)
            text = kit.scrubbed_log(events, [])
            for value in cut_values:
                self.assertNotIn(value, text, messages)
        # A line that Dart did not cut keeps its last word.
        events = flutter_events([report("Unexpected character", 22), "flutter: [1,2x]", caret, "flutter: )",
                                 "flutter: Connecting...", "flutter: the app's own check passed"])
        text = kit.scrubbed_log(events, [])
        for value in ["^", "flutter: )", "flutter: Connecting...", "flutter: the app's own check passed"]:
            self.assertIn(value, text)
        self.assertNotIn("FAIL", "\n".join(kit.scan_lines(kit.scan_events(events))))

    def test_a_line_of_78_characters_with_dots_at_an_end_is_a_text_dart_cut(self):
        # No quote is open and no FormatException line is before it: the
        # length and the ... say that Dart cut it.
        body = "w" * 63 + " dial 198.51..."
        self.assertEqual(len(body), kit.DART_SLICE)
        self.assertEqual(kit.scrub_log_text("flutter: " + body)[:2],
                         ("flutter: " + "w" * 63 + " dial <ipv4>", {"address": 1}))
        # Shorter or longer, a line that ends in ... keeps its last word.
        for body in ["Connecting...", "w" * 70 + " Loading..."]:
            self.assertEqual(kit.scrub_log_text("flutter: " + body)[:2], ("flutter: " + body, {}))

    def test_clean_lines_pass(self):
        clean = [e for e in self.events if "door.example" not in e["eventMessage"]]
        self.assertIn("Privacy: pass", "\n".join(kit.scan_lines(kit.scan_events(clean))))

    def test_the_scrubbed_copy_holds_nothing_private(self):
        text = kit.scrubbed_log(self.events, [])
        for value in ["example.net", "203.0.113", "192.0.2", OTHER_ID.upper(), "SpringBoard"]:
            self.assertNotIn(value, text)
        self.assertIn("<url>", text)


class RecordTests(unittest.TestCase):
    def test_only_words_and_numbers_are_read(self):
        record = kit.read_record(json.dumps({
            "v": 1, "start_id": 1765209600000, "state": "stopped", "stop_reason": "network_lost",
            "stop_code": 3, "footprint_mib": 21.4, "footprint_peak_mib": 27.9, "last_crash": True,
            "updated_ms": 1765209660000, "reason": "dial 192.0.2.1 failed", "extra": MADE_UP_ID,
        }))
        self.assertNotIn("reason", record)
        self.assertNotIn("extra", record)
        self.assertEqual(record["stop_code"], 3)
        lines = kit.record_lines(record, now=dt.datetime(2025, 12, 8, 16, 11, tzinfo=dt.timezone.utc))
        said = "\n".join(lines)
        self.assertIn("stop code 3 (no network), reported as network_lost", said)
        self.assertIn("peak since this start 27.9 MiB", said)
        self.assertIn("previous run with a crash", said)
        self.assertEqual(kit.findings(said), {})

    def test_the_go_heap_fields(self):
        record = kit.read_record(json.dumps({"state": "running", "footprint_mib": 21.0, "footprint_peak_mib": 26.0,
                                             "go_heap_mib": 9.5, "go_heap_peak_mib": 12.25, "goroutines": 48}))
        said = "\n".join(kit.record_lines(record))
        self.assertIn("Go heap in the extension: now 9.5 MiB, peak since this start 12.25 MiB, goroutines 48", said)

    def test_the_trims_and_the_connection_counts(self):
        record = kit.read_record(json.dumps({"state": "running", "trims": 3, "trim_closed": 56, "tcp_open": 190,
                                             "syn_refused": 31, "limit_closed": 48}))
        said = "\n".join(kit.record_lines(record))
        self.assertIn("Memory trims: 3, which closed 56 connections", said)
        self.assertIn("TCP connections through the tunnel: 190 open at the last reading, 31 SYNs dropped at "
                      "the limit (retries included), 48 idle ones closed near it", said)
        self.assertEqual(kit.findings(said), {})

    def test_the_tunnels_own_checks(self):
        record = kit.read_record(json.dumps({
            "state": "running", "self_check": "stalled", "self_checks": 3, "self_stalls": 1,
            "self_check_ms": 1765209600000,
        }))
        said = "\n".join(kit.record_lines(record, now=dt.datetime(2025, 12, 8, 16, 10, tzinfo=dt.timezone.utc)))
        self.assertIn("The tunnel's own checks while the app was away: 3, stalled 1, last stalled at ", said)
        self.assertIn("(10 min ago)", said)
        # Anything but a word is left out.
        odd = kit.read_record(json.dumps({"state": "running", "self_check": "stalled at 192.0.2.1", "self_checks": 1}))
        self.assertNotIn("self_check", odd)
        self.assertIn("last unknown", "\n".join(kit.record_lines(odd)))

    def test_a_failed_start(self):
        record = kit.read_record(json.dumps({"state": "failed", "step": "core", "reason": "verify_failed"}))
        self.assertEqual(kit.record_lines(record), ["Extension record: failed, failed:core:verify_failed"])

    def test_no_record(self):
        self.assertIn("not JSON", kit.record_lines(kit.read_record("{nope"))[0])
        self.assertIn("has not started", kit.record_lines(kit.read_record("{}"))[0])


def report(header: dict, body: dict) -> str:
    return json.dumps(header) + "\n" + json.dumps(body, indent=2)


class ReportTests(unittest.TestCase):
    def test_a_memory_event_that_ended_the_extension(self):
        text = report(
            {"bug_type": "298", "timestamp": "2026-12-08 10:41:12.00 -0600", "incident_id": MADE_UP_ID},
            {"crashReporterKey": "ab12" * 10, "memoryStatus": {"pageSize": 16384}, "largestProcess": "Safari",
             "processes": [
                 {"name": "tunnel-ext", "rpages": 3200, "lifetimeMax": 3300, "reason": "per-process-limit"},
                 {"name": "Runner", "rpages": 6400, "lifetimeMax": 7000},
                 {"name": "Safari", "rpages": 90000},
             ]})
        lines = kit.summarise_report(text)
        self.assertEqual(len(lines), 2)
        self.assertIn("tunnel-ext resident 50.0 MiB, highest 51.6 MiB, ENDED: per-process-limit", lines[0])
        self.assertIn("Runner resident 100.0 MiB, highest 109.4 MiB, not ended", lines[1])
        self.assertNotIn(MADE_UP_ID, "".join(lines))

    def test_a_crash_of_ours(self):
        text = report(
            {"bug_type": "309", "app_name": "tunnel-ext", "timestamp": "2026-12-08 10:41:12.00 -0600",
             "app_version": "2.5.0", "build_version": "82", "incident_id": MADE_UP_ID},
            {"procName": "tunnel-ext", "exception": {"type": "EXC_CRASH", "signal": "SIGABRT"},
             "termination": {"namespace": "SIGNAL", "indicator": "Abort trap: 6"},
             "threads": [{"frames": [{"symbol": "main"}]}]})
        lines = kit.summarise_report(text)
        self.assertEqual(len(lines), 1)
        self.assertRegex(lines[0], r"crash: tunnel-ext 2\.5\.0 \(82\) EXC_CRASH, SIGABRT, namespace SIGNAL, Abort trap: 6$")

    def test_others_and_old_reports_are_left_out(self):
        other = report({"bug_type": "309", "app_name": "Safari", "timestamp": "2026-12-08 10:41:12.00 -0600"}, {})
        self.assertEqual(kit.summarise_report(other), [])
        old = report({"bug_type": "309", "app_name": "Runner", "timestamp": "2026-12-01 09:00:00.00 -0600"}, {})
        since = dt.datetime(2026, 12, 8, 0, 0, tzinfo=dt.timezone.utc)
        self.assertEqual(kit.summarise_report(old, since), [])
        self.assertEqual(len(kit.summarise_report(old)), 1)


class LinkTests(unittest.TestCase):
    def assertNothingOf(self, shape: dict, values: list[str]):
        text = json.dumps(shape)
        for value in values:
            self.assertNotIn(value, text)

    def test_vless_reality(self):
        shape = kit.link_shape(VLESS)
        self.assertEqual((shape["scheme"], shape["transport"], shape["security"], shape["flow"]),
                         ("vless", "tcp", "reality", "xtls-rprx-vision"))
        self.assertEqual(shape["address"], "an IPv4 address")
        self.assertEqual(shape["sni"], "set")
        self.assertNothingOf(shape, [MADE_UP_ID, "192.0.2.10", "443", "example.com", "abcdefghij", "door-a"])

    def test_options_and_ipv6(self):
        link = f"vless://{MADE_UP_ID}@[2001:db8::7]:8443?type=ws&security=tls&path=%2Fp&host=cdn.example.net&fragment=1,40-60,10-20"
        shape = kit.link_shape(link)
        self.assertEqual((shape["transport"], shape["address"], shape["fragment"]), ("ws", "an IPv6 address", "set"))
        self.assertNothingOf(shape, ["2001:db8", "cdn.example.net", "%2Fp"])

    def test_vmess_json(self):
        body = {"v": "2", "add": "edge.example.net", "port": "443", "id": MADE_UP_ID, "net": "ws",
                "tls": "tls", "sni": "edge.example.net", "path": "/v", "host": "edge.example.net"}
        shape = kit.link_shape("vmess://" + base64.b64encode(json.dumps(body).encode()).decode())
        self.assertEqual((shape["transport"], shape["security"], shape["address"]), ("ws", "tls", "a host name"))
        self.assertNothingOf(shape, [MADE_UP_ID, "example.net", "/v"])

    def test_trojan_is_tls_by_default(self):
        shape = kit.link_shape("trojan://secret-pass@198.51.100.4:443?type=grpc&serviceName=s#t")
        self.assertEqual((shape["transport"], shape["security"]), ("grpc", "tls"))
        self.assertNothingOf(shape, ["secret-pass", "198.51.100.4", "serviceName"])

    def test_shadowsocks(self):
        user = base64.urlsafe_b64encode(b"chacha20-ietf-poly1305:secret").decode().rstrip("=")
        shape = kit.link_shape(f"ss://{user}@203.0.113.8:8388#x")
        self.assertEqual((shape["method"], shape["form"], shape["address"]),
                         ("chacha20-ietf-poly1305", "SIP002", "an IPv4 address"))
        self.assertNothingOf(shape, ["secret", "203.0.113.8", "8388"])
        legacy = base64.b64encode(b"2022-blake3-aes-128-gcm:secret@203.0.113.8:8388").decode()
        shape = kit.link_shape(f"ss://{legacy}")
        self.assertEqual((shape["form"], shape["method"]), ("legacy base64", "2022-blake3-aes-128-gcm"))
        self.assertNotIn("note", shape)
        self.assertNothingOf(shape, ["secret", "203.0.113.8"])

    def test_a_shadowsocks_user_part_with_no_method_names_none(self):
        # A user part with no ":" holds no method, plain or in base64, and
        # what is there may be the password.
        plain = "hunter2password"
        coded = base64.urlsafe_b64encode(plain.encode()).decode().rstrip("=")
        for user in [plain, coded, "hunter2password:", f"{coded}:x"]:
            shape = kit.link_shape(f"ss://{user}@203.0.113.8:8388#x")
            self.assertEqual(shape["method"], "not a known method", user)
            self.assertNothingOf(shape, ["hunter2", coded, "203.0.113.8"])
        legacy = base64.b64encode(b"hunter2password@203.0.113.8:8388").decode()
        self.assertEqual(kit.link_shape(f"ss://{legacy}")["method"], "not a known method")


IFCONFIG = """bridge100: flags=8a63<UP,BROADCAST,SMART,RUNNING,ALLMULTI,SIMPLEX,MULTICAST> mtu 1500
	ether aa:bb:cc:dd:ee:01
	inet 192.168.2.1 netmask 0xffffff00 broadcast 192.168.2.255
	inet6 fe80::1%bridge100 prefixlen 64 scopeid 0x13
	inet6 fd00:2:3:4::1 prefixlen 64
"""
PHONE = "192.168.2.7"
BUSY = "198.51.100.7"
OTHER_END = "203.0.113.20"


def capture_lines(busy_packets: int, other_packets: int, back_from_busy: int = None) -> list[str]:
    """`tcpdump -nn -q -t` lines on the shared network: the phone's
    traffic with two endpoints, and lines that are not counted."""
    back = busy_packets if back_from_busy is None else back_from_busy
    return (
        [f"IP {PHONE}.51000 > {BUSY}.443: tcp 1200"] * busy_packets
        + [f"IP {BUSY}.443 > {PHONE}.51000: tcp 1380"] * back
        + [f"IP {PHONE}.51010 > {OTHER_END}.8443: tcp 900"] * other_packets
        + [f"IP {OTHER_END}.8443 > {PHONE}.51010: tcp 1300"] * other_packets
        + [f"IP {PHONE}.5353 > 224.0.0.251.5353: UDP, length 90",
           f"IP6 fe80::5.5353 > ff02::fb.5353: UDP, length 90",
           f"IP {PHONE}.68 > 192.168.2.1.67: UDP, length 300",
           f"IP {PHONE} > {BUSY}: ICMP echo request, id 1, seq 0, length 64",
           "reading from file capture.pcap, link-type EN10MB (Ethernet)"]
    )


class NetTests(unittest.TestCase):
    def setUp(self):
        self.local = kit.shared_networks(IFCONFIG)

    def test_the_shared_networks(self):
        self.assertEqual([str(n) for n in self.local], ["192.168.2.0/24", "fe80::/64", "fd00:2:3:4::/64"])

    def test_endpoints_as_tcpdump_writes_them(self):
        self.assertEqual(kit.endpoint("198.51.100.7.443"), (ipaddress.ip_address(BUSY), 443))
        self.assertEqual(kit.endpoint("2001:db8::9.8443"), (ipaddress.ip_address("2001:db8::9"), 8443))
        self.assertEqual(kit.endpoint("198.51.100.7"), (ipaddress.ip_address(BUSY), None))
        self.assertIsNone(kit.endpoint("not-an-address.443"))

    def test_the_capture_counts_each_way(self):
        counts = kit.parse_capture(capture_lines(30, 5, back_from_busy=20), self.local)
        busy, other = ipaddress.ip_address(BUSY), ipaddress.ip_address(OTHER_END)
        self.assertEqual(counts[(busy, 443, "out")], 30)
        self.assertEqual(counts[(busy, 443, "in")], 20)
        self.assertEqual(counts[(other, 8443, "in")], 5)
        self.assertEqual(counts[(busy, None, "out")], 1)
        # Multicast, the Mac itself and the lines that are not packets.
        self.assertEqual(sum(counts.values()), 30 + 20 + 5 + 5 + 1)
        self.assertEqual(kit.by_endpoint(counts).most_common(1)[0], ((busy, 443), 50))

    def test_a_site_behind_nat64(self):
        site = {ipaddress.ip_address(BUSY)}
        self.assertTrue(kit.same_site(ipaddress.ip_address(BUSY), site))
        # The site's IPv4 address in the last 32 bits, as a NAT64 network
        # writes it.
        self.assertTrue(kit.same_site(ipaddress.ip_address("2001:db8:64::c633:6407"), site))
        self.assertFalse(kit.same_site(ipaddress.ip_address(OTHER_END), site))

    def test_the_rules_name_one_endpoint(self):
        rules = kit.block_rules(ipaddress.ip_address(BUSY), 443)
        self.assertEqual(rules, f"block drop quick inet proto {{ tcp udp }} from any to {BUSY} port 443\n"
                                f"block drop quick inet proto {{ tcp udp }} from {BUSY} port 443 to any\n")
        self.assertIn("inet6", kit.block_rules(ipaddress.ip_address("2001:db8::9"), 443))

    def test_the_cut_rules_keep_the_shared_network_and_drop_the_rest(self):
        self.assertEqual(kit.cut_rules(self.local),
                         "block drop quick inet from 192.168.2.0/24 to ! 192.168.2.0/24\n"
                         "block drop quick inet from ! 192.168.2.0/24 to 192.168.2.0/24\n"
                         "block drop quick inet6 from fd00:2:3:4::/64 to ! fd00:2:3:4::/64\n"
                         "block drop quick inet6 from ! fd00:2:3:4::/64 to fd00:2:3:4::/64\n")


class FakeTools(kit.Tools):
    """Runs nothing: answers ifconfig and pfctl, and keeps each command and
    the rules file it was given."""

    def __init__(self):
        super().__init__()
        self.commands: list[list[str]] = []
        self.rules = ""

    def run(self, cmd, *, stdin=None, timeout=None, check=True):
        self.commands.append(cmd)
        out = ""
        if cmd[0] == "ifconfig":
            out = IFCONFIG
        if cmd[:3] == ["sudo", "pfctl", "-a"] and "-f" in cmd:
            self.rules = Path(cmd[cmd.index("-f") + 1]).read_text()
        err = "pf enabled\nToken : 1234567890\n" if cmd[:3] == ["sudo", "pfctl", "-E"] else ""
        return kit.subprocess.CompletedProcess(cmd, 0, out, err)


class NetCommandTests(unittest.TestCase):
    def run_kit(self, argv, captures, resolved=None):
        tools = FakeTools()
        out = io.StringIO()
        real = (kit.capture, kit.resolve, kit.Tools)
        kit.capture = lambda tools, interface, seconds, tmp, name: captures.pop(0)
        kit.resolve = lambda host: resolved or set()
        kit.Tools = lambda: tools
        stdout, stderr, sys.stdout, sys.stderr = sys.stdout, sys.stderr, out, out
        try:
            code = kit.main(argv)
        finally:
            sys.stdout, sys.stderr = stdout, stderr
            kit.capture, kit.resolve, kit.Tools = real
        return code, out.getvalue(), tools

    def test_block_takes_the_busiest_endpoint_and_says_no_address(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, said, tools = self.run_kit(["block", "--out", tmp],
                                             [capture_lines(40, 3), capture_lines(4, 25, back_from_busy=0)])
            token = Path(tmp) / kit.PF_TOKEN
            self.assertEqual(token.read_text(), "1234567890\n")
            self.assertEqual(token.stat().st_mode & 0o777, 0o600)
            self.assertEqual(code, 0)
            self.assertIn(f"to {BUSY} port 443", tools.rules)
            self.assertIn(["sudo", "pfctl", "-k", "0.0.0.0/0", "-k", BUSY], tools.commands)
            self.assertIn("an IPv4 address and its port: 80 of 87 packets", said)
            self.assertIn("since the block: 0 (the block holds)", said)
            self.assertIn("Another endpoint now carries 25 of 25 packets to the phone", said)
            for value in [BUSY, OTHER_END, PHONE, "443", "8443"]:
                self.assertNotIn(value, said)

            code, said, tools = self.run_kit(["unblock", "--out", tmp], [])
            self.assertEqual(code, 0)
            self.assertIn(["sudo", "pfctl", "-a", kit.PF_ANCHOR, "-F", "rules"], tools.commands)
            self.assertIn(["sudo", "pfctl", "-X", "1234567890"], tools.commands)
            self.assertFalse(token.exists())

    def test_a_block_that_does_not_hold_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, said, _ = self.run_kit(["block", "--out", tmp], [capture_lines(40, 3), capture_lines(10, 0)])
        self.assertEqual(code, 1)
        self.assertIn("(the block does not hold)", said)
        self.assertIn("No other endpoint sent the phone anything", said)

    def test_block_with_no_packet_blocks_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, said, tools = self.run_kit(["block", "--out", tmp], [[]])
        self.assertEqual(code, 2)
        self.assertIn("no packet from the phone", said)
        self.assertEqual(tools.rules, "")

    def test_cut_drops_everything_beyond_the_shared_network(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, said, tools = self.run_kit(["cut", "--out", tmp], [capture_lines(12, 0, back_from_busy=0)])
            self.assertEqual(code, 0)
            self.assertEqual(tools.rules, kit.cut_rules(kit.shared_networks(IFCONFIG)))
            self.assertIn(["sudo", "pfctl", "-k", "192.168.2.0/24"], tools.commands)
            self.assertIn(["sudo", "pfctl", "-k", "0.0.0.0/0", "-k", "192.168.2.0/24"], tools.commands)
            self.assertIn("to the phone since the cut: 0 of 13 (the cut holds)", said)
            for value in [BUSY, OTHER_END, PHONE, "192.168.2", "443"]:
                self.assertNotIn(value, said)
            token = Path(tmp) / kit.PF_TOKEN
            self.assertEqual(token.read_text(), "1234567890\n")
            # A block after the cut puts its rules in place of the cut's and
            # keeps the token, which unblock gives back once.
            code, _, tools = self.run_kit(["block", "--out", tmp], [capture_lines(40, 3), capture_lines(4, 25, 0)])
            self.assertEqual(code, 0)
            self.assertIn(f"to {BUSY} port 443", tools.rules)
            self.assertNotIn(["sudo", "pfctl", "-E"], tools.commands)
            code, said, tools = self.run_kit(["unblock", "--out", tmp], [])
            self.assertIn(["sudo", "pfctl", "-X", "1234567890"], tools.commands)
            self.assertFalse(token.exists())

    def test_a_cut_that_does_not_hold_or_saw_nothing_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, said, _ = self.run_kit(["cut", "--out", tmp], [capture_lines(10, 0)])
            self.assertEqual(code, 1)
            self.assertIn("(the cut does not hold)", said)
            code, said, _ = self.run_kit(["cut", "--out", tmp], [[]])
            self.assertEqual(code, 1)
            self.assertIn("No packet from the phone since the cut", said)

    def test_traffic_counts_the_names_addresses(self):
        site = {ipaddress.ip_address(OTHER_END)}
        code, said, _ = self.run_kit(["traffic", "site.example.online"], [capture_lines(40, 3)], resolved=site)
        self.assertEqual(code, 0)
        self.assertIn("Packets between the phone and the name's addresses: 6 of 87", said)
        self.assertIn("The busiest endpoint: 80 of 87 packets", said)
        self.assertNotIn("one of the name's addresses", said)
        for value in [BUSY, OTHER_END, "site.example.online"]:
            self.assertNotIn(value, said)


class DetailsTests(unittest.TestCase):
    def test_the_details_text_is_read(self):
        text = "control: ok\ndns: ok\nresolver: 192.0.2.53\nfootprint_peak_mib: 27.1\nnot a line\nCapital: no\n"
        details = kit.parse_details(text)
        self.assertEqual(sorted(details), ["control", "dns", "footprint_peak_mib", "resolver"])
        self.assertEqual(kit.scrub(details["resolver"])[0], "<ipv4>")


class ResultsTests(unittest.TestCase):
    # The public copy has the kit without the team's notes.
    @unittest.skipUnless(kit.CHECKLIST.exists(), "the team's checklist is not in this copy")
    def test_every_test_of_the_checklist_has_a_row(self):
        checklist = kit.CHECKLIST.read_text()
        template = kit.TEMPLATE.read_text()
        ids = re.findall(r"^### ([A-Z]\d+)\. ", checklist, re.M)
        self.assertGreaterEqual(len(ids), 15)
        self.assertEqual(len(ids), len(set(ids)), "an id is used twice")
        rows = re.findall(r"^\| ([A-Z]\d+) \|", template, re.M)
        self.assertEqual(rows, ids, "results-template.md must list the checklist's tests in its order")

    def test_the_template_fills_and_holds_nothing_private(self):
        templates = [kit.PLAIN_TEMPLATE] + ([kit.TEMPLATE.read_text()] if kit.TEMPLATE.exists() else [])
        for template in templates:
            filled = kit.fill_template(template, {
                "date": "2026-12-08", "commit": "0123456789ab", "xcode": "27.2", "configuration": "Release",
                "model": "iPhone 16 Pro", "kind": "iPhone", "ios": "26.6"})
            self.assertNotRegex(filled, r"\{[a-z]+\}")
            self.assertEqual(kit.findings(filled), {})

    def test_blocks_are_added_scrubbed(self):
        with tempfile.TemporaryDirectory() as tmp:
            results = Path(tmp) / "results.md"
            results.write_text("# Results\n")
            kit.append_results(results, "M1 footprint", ["peak 27.4 MiB", f"id {MADE_UP_ID}"], ["Test Phone"])
            kit.append_results(results, "L1 collect", ["Test Phone stopped"], ["Test Phone"])
            text = results.read_text()
        self.assertEqual(text.count("## Collected by the kit"), 1)
        self.assertIn("- peak 27.4 MiB", text)
        self.assertIn("- id <uuid>", text)
        self.assertIn("- <device> stopped", text)


class CommandTests(unittest.TestCase):
    def test_scan_exits_1_on_private_data(self):
        with tempfile.TemporaryDirectory() as tmp:
            dirty = Path(tmp) / "dirty.txt"
            dirty.write_text("dialled 192.0.2.1\n")
            clean = Path(tmp) / "clean.txt"
            clean.write_text("footprint 20.1 MiB\n")
            out = io.StringIO()
            stdout, sys.stdout = sys.stdout, out
            try:
                self.assertEqual(kit.main(["scan", str(dirty)]), 1)
                self.assertEqual(kit.main(["scan", str(clean)]), 0)
            finally:
                sys.stdout = stdout
        self.assertNotIn("192.0.2.1", out.getvalue())
        self.assertIn("dirty.txt: 1 address", out.getvalue())

    def test_scan_exits_1_on_an_address_after_a_dot(self):
        for line in ["connecting...198.51.100.7", "x.2001:db8::1", "198.51.100.7.53.1"]:
            with tempfile.TemporaryDirectory() as tmp:
                dirty = Path(tmp) / "dirty.txt"
                dirty.write_text(line + "\n")
                out = io.StringIO()
                stdout, sys.stdout = sys.stdout, out
                try:
                    self.assertEqual(kit.main(["scan", str(dirty)]), 1, line)
                finally:
                    sys.stdout = stdout
            self.assertIn("dirty.txt: 1 address", out.getvalue(), line)

    def test_scan_exits_1_on_a_value_dart_cut(self):
        for text in ['FormatException: Unterminated string (at character 17)\n{"list":["198.51\n         ^\n',
                     '{"v6":"2001:db8\n', '[{"host":"one.example.c\n']:
            with tempfile.TemporaryDirectory() as tmp:
                dirty = Path(tmp) / "dirty.txt"
                dirty.write_text(text)
                out = io.StringIO()
                stdout, sys.stdout = sys.stdout, out
                try:
                    self.assertEqual(kit.main(["scan", str(dirty)]), 1, text)
                finally:
                    sys.stdout = stdout

    def test_link_and_diag_read_a_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            link = Path(tmp) / "link.txt"
            link.write_text(VLESS + "\n")
            details = Path(tmp) / "details.txt"
            details.write_text("dns: ok\nresolver: 192.0.2.53\n")
            out = io.StringIO()
            stdout, sys.stdout = sys.stdout, out
            try:
                self.assertEqual(kit.main(["link", "--file", str(link)]), 0)
                self.assertEqual(kit.main(["diag", "--file", str(details)]), 0)
            finally:
                sys.stdout = stdout
        said = out.getvalue()
        self.assertIn("scheme vless, transport tcp, security reality", said)
        self.assertIn("resolver: <ipv4>", said)
        for value in [MADE_UP_ID, "192.0.2", "example.com"]:
            self.assertNotIn(value, said)

    def test_diag_takes_out_an_address_cut_at_the_end_of_a_long_value(self):
        # The app cuts an error's text at 160 characters, here inside an
        # address. A short value keeps its numbers.
        head = ("SocketException: Connection timed out (OS Error: Operation timed out, errno = 60), "
                "address = door.example.com, port = 51000, ")
        tail = " remote = 45.12"
        cut = (head + "y" * kit.DETAILS_CUT)[:kit.DETAILS_CUT - len(tail)] + tail
        self.assertEqual(len(cut), kit.DETAILS_CUT)
        with tempfile.TemporaryDirectory() as tmp:
            details = Path(tmp) / "details.txt"
            details.write_text(f"tcp_error: {cut}\nfootprint_peak_mib: 27.1\n")
            out = io.StringIO()
            stdout, sys.stdout = sys.stdout, out
            try:
                self.assertEqual(kit.main(["diag", "--file", str(details)]), 0)
            finally:
                sys.stdout = stdout
        said = out.getvalue()
        self.assertNotIn("45.12", said)
        self.assertIn("footprint_peak_mib: 27.1", said)
        self.assertIn("Taken out: 1 address, 1 host", said)

    def test_diag_takes_out_an_ipv6_start_and_a_host_start_cut_at_the_end(self):
        # Dart writes a SocketException's address near the end of its text,
        # and a failed lookup's host in quotes.
        head = "SocketException: Connection timed out (OS Error: Operation timed out, errno = 60), "

        def cut(ending: str) -> str:
            value = (head + "y" * kit.DETAILS_CUT)[:kit.DETAILS_CUT - len(ending)] + ending
            self.assertEqual(len(value), kit.DETAILS_CUT)
            return value
        tcp, dns, tls = cut(" address = 2001:db8"), cut(" Failed host lookup: 'door."), cut(" dial tcp 198")
        with tempfile.TemporaryDirectory() as tmp:
            details = Path(tmp) / "details.txt"
            details.write_text(f"tcp_error: {tcp}\ndns_error: {dns}\ntls_error: {tls}\n")
            out = io.StringIO()
            stdout, sys.stdout = sys.stdout, out
            try:
                self.assertEqual(kit.main(["diag", "--file", str(details)]), 0)
            finally:
                sys.stdout = stdout
        said = out.getvalue()
        for value in ["2001", "db8", "door", "198"]:
            self.assertNotIn(value, said)
        self.assertIn("Taken out: 2 address, 1 word cut short", said)

    def test_diag_takes_out_a_host_with_an_address_among_its_labels_cut_at_the_end(self):
        head = "SocketException: Connection timed out (OS Error: Operation timed out, errno = 60), "
        endings = {"dns_error": " address = door.198.51.", "tcp_error": " address = door.198.51.100.7.e",
                   "tls_error": " lookup: 'a-b.203.0.113.9.example.c"}
        values = {key: (head + "y" * kit.DETAILS_CUT)[:kit.DETAILS_CUT - len(end)] + end for key, end in endings.items()}
        with tempfile.TemporaryDirectory() as tmp:
            details = Path(tmp) / "details.txt"
            details.write_text("".join(f"{key}: {value}\n" for key, value in values.items()))
            out = io.StringIO()
            stdout, sys.stdout = sys.stdout, out
            try:
                self.assertEqual(kit.main(["diag", "--file", str(details)]), 0)
            finally:
                sys.stdout = stdout
        said = out.getvalue()
        for value in ["door", "a-b", "example", "198", "203", "51", "113"]:
            self.assertNotIn(value, said)
        self.assertIn("Taken out: 3 address, 3 word cut short", said)


if __name__ == "__main__":
    unittest.main(verbosity=1)
