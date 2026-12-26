# Routing data of the iOS app

`geoip.dat` and `geosite.dat` in this folder are the routing data the iOS
tunnel extension ships. The tunnel's routing rules
(`windows/core/internal/config/config.go`, `routing`, and `direct.go` for
the setting "a country's sites without the VPN") name these lists, and the
files hold them and nothing else:

| List | Built from | Licence |
| --- | --- | --- |
| `geoip:private` | [`private-ip.txt`](private-ip.txt): the IANA special-purpose address registries and the multicast ranges, written by hand | public facts |
| `geoip:ad` to `geoip:zw`, one for each of the 250 countries the setting offers | DB-IP's IP to Country Lite, the ranges with that country code | CC BY 4.0 |
| `geosite:private` | v2fly/domain-list-community's `dlc.dat`, list PRIVATE | MIT |
| `geosite:category-ir` | the same `dlc.dat`, list CATEGORY-IR, with Iran's two top-level domains from [`iran-tld.txt`](iran-tld.txt) | MIT; public facts |
| `geosite:category-ru` | the same `dlc.dat`, list CATEGORY-RU | MIT |
| `geosite:category-porn` | the same `dlc.dat`, list CATEGORY-PORN | MIT |

A country's list holds its IPv4 ranges only. The tunnel keeps IPv6 out on
every platform but Android, so IPv6 ranges would cost room and memory for
nothing; they would make `geoip.dat` four times larger (24 MB). The one
country DB-IP gives no IPv4 range (CC, the Cocos Islands) keeps its IPv6
ranges, so its list is not empty. PRIVATE keeps both.

No other rule of the iOS configuration names routing data
(`TestTheBuiltListsAreTheOnesTheIOSRulesName`, which tries every country).

The Android, Windows and macOS builds ship the `geoip.dat` and `geosite.dat`
of Loyalsoldier/v2ray-rules-dat instead. Those are GPL-3.0, and the iOS app
may hold no GPL code or data ([`LICENSING.md`](../../../LICENSING.md)), so
nothing here is built from them. [`THIRD-PARTY-NOTICES.md`](../../../THIRD-PARTY-NOTICES.md)
("Routing data" under iOS) has the notices the app must show, the DB-IP
attribution and the MIT licence of v2fly's lists included.

## Why these sources

- **The countries' addresses.** The RIR delegation files (RIPE NCC's
  statistics, where Iran's address blocks are registered) were the first
  choice. The
  RIPE NCC copyright statement allows their use only for private,
  non-commercial, research or educational purposes without its written
  consent, so they are not used. DB-IP's Lite database is under CC BY 4.0,
  which allows shipping it in any app with credit to DB-IP.
- **The site lists.** v2fly/domain-list-community is MIT. Its release
  `dlc.dat` is built by that project from its MIT data, with its includes
  and attributes already resolved, so the lists are the project's own.
- **Private addresses and Iran's top-level domains** are facts. The two
  hand-written files cite where each line comes from.

Every list has a permissive source.

## Where the files live, and why they are committed

The built files are committed here: 5,973,336 and 164,346 bytes, 6.1 MB
together and about 1.9 MB compressed in the app. Before the setting offered
every country they held Iran alone, 182 KB together. The public copy takes
files of this size, and they are not in Git LFS. They are not built during the app's build, for two reasons: the build
would need the network on the release Mac, and DB-IP keeps only its last
few monthly files, so an older release could no longer be built from its
pins. [`geo-sources.txt`](../geo-sources.txt) records each file's SHA-256,
and [`check_geo.sh`](../check_geo.sh) refuses any `.dat` file that is not
on that record.

The tunnel extension's build does three things with them (design PR 11):

1. `ios/Runner.xcodeproj` copies `ios/core/geo/geoip.dat` and
   `ios/core/geo/geosite.dat` into the extension's bundle, as resources of
   the `tunnel-ext` target.
2. The extension passes its bundle's resource path as `assetDir` to
   `FortivaInit` (`ios/tunnel-ext/PacketTunnelProvider.swift`).
   `FortivaInit` refuses a folder without both files, and a tunnel cannot
   start without them. The app's own `FortivaInit` passes none.
3. The app's "Embed FortivaCore" build phase (`ios/core/xcode.sh embed`)
   runs `ios/core/check_geo.sh` on the built app, the extension included,
   and fails the build when it exits non-zero. `ios/scan_build.sh` runs it
   again on the finished app.

## Building them again

From `windows/core`, with the Go that `go.mod` pins:

```bash
go run ./cmd/geobuild          # download the pinned sources, build both files, update ../geo-sources.txt
go run ./cmd/geobuild -check   # build in memory; fail when the committed files differ
go run ./cmd/geobuild -compare .assets   # how each list differs from the GPL files (windows/core/stage.sh stages them)
```

Downloads are kept by SHA-256 in the user's cache folder
(`fortiva-geobuild`), so a second run needs no network. A download whose sum
differs from [`sources.json`](sources.json) is refused. The same inputs give
the same bytes.

To take newer data, change the URL and `sha256` of a source in
`sources.json`, run `go run ./cmd/geobuild`, and commit the two files with
`../geo-sources.txt`. For DB-IP, `sha256` is the sum of the CSV after gzip;
geobuild prints the sum it got when it differs. DB-IP's page lists the
SHA-1 of the same CSV, which can be compared first. The v2fly release page
lists the SHA-256 of `dlc.dat`.

## Tests

In `windows/core/cmd/geobuild`, run on the iOS core:

```bash
go test -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy ./cmd/geobuild -v
```

(`ios/core/stage.sh` stages that core.) They check that the core loads
these files with the iOS adapter's configuration, with the setting to block
adult content off and on, and with every country the setting offers; that
the core is the iOS one; that the rules name
exactly these lists; that each list holds what its rule is for; that the
committed files are what the pinned sources build (when the downloads are
in the cache); and what the lists cost in memory.

## How they differ from the GPL lists

`go run ./cmd/geobuild -compare .assets` on 2026-12-01, against the files
`windows/core/stage.sh` stages:

| List | Ours | GPL lists | In both |
| --- | --- | --- | --- |
| geoip IR, IPv4 addresses | 11,001,324 | 11,075,929 | 10,812,455 (97.6 % of theirs) |
| geoip PRIVATE, IPv4 addresses | 592,708,364 | 592,708,864 | all of ours |
| geosite CATEGORY-IR, rules | 190 | 170 | 168 |
| geosite CATEGORY-PORN, rules | 6,661 | 6,511 | 6,503 |
| geosite PRIVATE, rules | 133 | 131 | 128 |

- geoip IR: DB-IP and MaxMind (the GPL list's source) place some ranges
  differently. About 263,000 addresses are Iranian only in the GPL list,
  and about 189,000 only in ours.
- geoip PRIVATE: the GPL list also holds all of `192.0.0.0/24` and the
  deprecated `192.88.99.0/24`. Ours leaves out the parts the IANA registry
  marks as reachable from the internet. Our IPv6 list holds every block of
  the GPL one, and also `3fff::/20`, `5f00::/16`, `100:0:0:1::/64` and
  `2001:2::/48`.
- The site lists are a newer snapshot of the same project. Only in the GPL
  lists: two rules in CATEGORY-IR (`telewebion.com`, and `xn--mgba3a4fra`,
  a top-level domain that is not in the root zone), three in PRIVATE (two
  reverse-lookup zones and one test host name) and eight in CATEGORY-PORN.

## Memory

The core reads only the lists its rules name, one at a time, out of the
file (Xray's `common/geodata` loader), so the size of `geoip.dat` costs
room on the phone, not memory. A country's list costs memory only while
the setting names it.

`TestRoutingDataMemory` starts the core with the iOS configuration and the
extension's memory settings (limit 30 MiB, GC 10 %), each case in a process
of its own, and reads the Go heap after a collection, before and after the
core starts. Four runs on a Mac with the iOS core, on 2026-12-01:

| Case | Go heap added when the core starts | phys_footprint after |
| --- | --- | --- |
| the same rules with no lists | 0.61 to 0.91 MiB | 12.3 to 13.3 MiB |
| our lists | 1.02 to 1.13 MiB | 13.0 to 13.4 MiB |
| our lists, block adult on | 2.48 to 2.86 MiB | 14.5 to 16.1 MiB |
| the GPL lists cut by geotrim | 1.01 to 1.12 MiB | 12.7 to 13.3 MiB |
| the GPL lists cut by geotrim, block adult on | 2.48 to 2.72 MiB | 14.4 to 16.2 MiB |

Our lists add 0.2 to 0.5 MiB to the Go heap, and 1.6 to 2.1 MiB with the
setting to block adult content on, against the same rules with no lists.
That is about what the GPL lists cut by geotrim cost. The test fails when
the lists add more than 4 MiB with block adult on. phys_footprint moves by
about 1 MiB from run to run, so it is a rough reading.

With a country picked, on 2026-12-14 (one run on a Mac with the iOS core;
the same rules, block adult off):

| Country | Go heap added when the core starts | phys_footprint after |
| --- | --- | --- |
| none | 0.97 MiB | 13.1 MiB |
| Iran (CATEGORY-IR and IR's addresses) | 0.96 MiB | 13.0 MiB |
| Russia (CATEGORY-RU and RU's addresses) | 1.42 MiB | 14.0 MiB |
| United States, the most ranges | 3.84 MiB | 22.9 MiB |

The test fails when a country adds more than 6 MiB to the Go heap. The
United States adds about 10 MiB to phys_footprint, more than its heap,
because loading its list takes memory that the collector frees but the
process keeps for a while. Added to the tunnel's peak below (32 MiB), that
is close to the 50 MiB iOS gives a tunnel extension. Most countries' lists
are far shorter: 2,036 prefixes for Iran, 4,416 for Türkiye and 12,902 for
Russia, against 151,405 for the United States, 42,093 for Canada and
40,048 for the United Kingdom. Not done yet: a check on an iPhone of the
tunnel's peak with the United States picked.

The whole tunnel, with `footprint_darwin_test.go` in
`windows/core/internal/engine` (the packet path, 200 connections and
downloads; block adult off), two runs each:

| | our files | the GPL files of the other builds |
| --- | --- | --- |
| tunnel prepared | 15.3 to 15.7 MiB | 15.0 MiB |
| 200 connections open | 29.7 to 30.0 MiB | 29.6 to 29.9 MiB |
| peak | 32.1 to 32.5 MiB | 31.6 to 32.0 MiB |

```bash
XRAY_LOCATION_ASSET=$PWD/../../ios/core/geo FORTIVA_FOOTPRINT=1 go test \
  -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy \
  ./internal/engine -run '^TestFootprint$' -count=1 -v
```

The differences are within the noise between runs.

On iOS, Xray matches sites with a smaller matcher than on a Mac
(`newDomainMatcherFactory` in Xray-core's `common/geodata` picks it for
`ios`), so a Mac most likely reads the site lists' cost high. A phone
decides (design section 2.19).
