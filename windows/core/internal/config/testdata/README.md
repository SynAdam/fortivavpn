# Config parity test data

These files hold Android's tunnel configs for a fixed set of inputs, so the Go
core in `windows/core` can be compared with Android field by field. The design
is `tunnel-parity-design.md` (iOS readiness notes, 2026-11-30), sections 2.6
and 3.1.

## Files

- `parity_inputs.jsonl`: one connect per line.
- `android_golden/<id>.json`: what Android builds for the input with that id.
- `parity_gaps.json`: every difference between the Go config and Android's,
  each with its reason (see "The Go test" below).

An input has an `id`, a `covers` line that says what it tests, and a `link`.
These fields are optional and use the names of the app's `connect` call
(`MainActivity`):

| Field | What it is |
|---|---|
| `alternates` | Standby doors, as links. The app keeps at most 4. |
| `exits` | The exit of each door, by position. |
| `penalties` | The penalty of each door in ms, by position. |
| `doorOutbounds` | The backend's outbound of each door, by position: an object, a string sent as it is, or `""` for none. |
| `block_adult` | `true` to block adult sites. |
| `dns` | The resolvers of the app's DNS screen, as one comma-separated string, as the app sends them. Android's `MainActivity` does not read it. |
| `own_doors` | Positions of our own doors behind a shared link. |
| `move_back_every_s` | The move-back interval in seconds. |
| `resolve` | The addresses each host name resolves to. A name not listed does not resolve. |

A golden has:

- `id`, and `built`: whether Android built a config.
- `refusedAt` when it did not: `import` (the link was not read) or `build`.
- `grouped`: whether the config holds several doors (`autoselect`).
- `doorOutbounds`: whether a door is dialled with the backend's outbound.
- `moveBack`, only when the tunnel would move back to our doors: their
  positions and the interval (0 means it only counts the moves).
- `config`: the Xray config, as the tunnel's process builds it first.

Values that change from run to run are placeholders: every local port is
`"<local-port>"`, and the SOCKS credentials are `"<socks-user>"` and
`"<socks-pass>"`.

## Commands

Run these from `android/`. They need JDK 17, `local.properties` with the
Android SDK and Flutter paths, and `flutter pub get` at the repository root.

Check that the goldens are what Android builds now. It fails when a golden is
different, missing, or has no input:

```
./gradlew :app:testDebugUnitTest --tests 'com.vpn.fortivavpn.handler.ParityGoldensTest' --rerun -x compileFlutterBuildDebug
```

Write the goldens again, after a change to the inputs or to how Android builds
configs:

```
PARITY_GOLDENS=write ./gradlew :app:testDebugUnitTest --tests 'com.vpn.fortivavpn.handler.ParityGoldensTest' --rerun -x compileFlutterBuildDebug
```

`--rerun` is needed because Gradle does not count these files as inputs of the
test task. `-x compileFlutterBuildDebug` skips the Dart build, which unit tests
do not use.

## Where the inputs come from

- The first 126 lines are the backend's links from its
  `tests/data/xray_outbound_app_built.jsonl` (built with `doors.build_link` and
  `variant_generator.render`). Each id is the backend's label with `:` written
  as `.` and `=` as `-`. The ECH value names `ech.example.net` and `192.0.2.53`
  in place of a public ECH server.
- The other lines were written for this test: vmess, trojan, ss, socks,
  wireguard and hysteria2 links, more vless shapes, links the app refuses, and
  the connect-level inputs.

The files are published with the app's source, so the inputs use only
documentation addresses (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`,
`2001:db8::/32`), `example.com`, `example.net` and `example.org` names, and
made-up ids and keys. The test checks the addresses and names.

## How the test builds the goldens

`android/app/src/test/java/com/vpn/fortivavpn/handler/ParityGoldensTest.kt`
runs each input through Android's own code on the JVM, with `ConfigRig`: the
app's import (`AngConfigManager.importBatchConfig`) and
`V2rayConfigManager`. Where the JVM differs from a phone:

- The connect steps of `MainActivity` and the first build of
  `V2RayServiceManager.startCore` are private, and neither class loads on the
  JVM, so the test runs the same steps in the same order.
- `MmkvManager.removeAllServer` is native. Each input starts on a new, empty
  store instead.
- `android.util.Patterns` and `android.util.Base64` behave as on a phone (a
  stand-in class in the test sources, and a mock). Without them every host
  name reads as invalid on the JVM.
- Host names resolve only through `resolve`, and IPv6 addresses are written in
  the short form a phone uses.
- Only the first config the tunnel tries is recorded. The configs it falls
  back to when the core refuses one (`CoreStart`) are not.

## The Go test

`../parity_test.go` builds every input with the Go core and compares the
result with the input's golden. Run it from `windows/core`, after
`./stage.sh`:

```
go test ./internal/config -run Parity -v
```

Each input goes through the steps a connect takes in the service. The app's
desktop bridge (`lib/services/desktop_tunnel.dart`) sends `link`,
`alternates`, `exits`, `penalties`, `blockAdult`, `dns` (split into a
list), `doorOutbounds` (each as JSON text), `own_doors` (as `ownDoors`) and
`move_back_every_s` (as `moveBackEverySec`). The service reads the call with unknown
fields refused, checks the chosen link (`Engine.Connect`), and builds the
config with the Windows adapter (`Engine.run`). The compared config is the
one the tunnel runs once it captures traffic: the built config with the TUN
inbound added. Host names resolve only through the input's `resolve`, as in
the JVM test.

Before the comparison, both sides are rewritten the same way, so that only
real differences remain:

- `remarks` goes. It is the link's name.
- The outbounds become an object keyed by tag, so their order does not
  matter. `defaultOutbound` keeps the first tag, where the core sends
  traffic no rule matches.
- A split TLS hello becomes `split` in the door's `streamSettings`, with
  `via` naming how it is done: `dialerProxy` (Android's freedom `fragment`
  outbound) or `finalmask` (Go's mask in the door's own stream). The
  numbers are compared as they are. The `streamSettings` of Android's
  splitter outbound become the split's `socket`, so they are compared too.
- A mux that is not enabled goes, and so does every `false`, `""`, `{}` and
  `[]`, which the core reads the same as a field that is not there.
- The routing rules are compared as a sequence. A rule only one side has is
  reported as `config.routing.rules[<what it matches> -> <outbound>]`.
- The resolvers the tunnel asks are compared as `resolvers`: the addresses
  in Android's `dns.servers`, and the `dns` of Go's TUN inbound. Each side
  keeps them in its own place, and the rest of both places differs on
  purpose.

Every difference must then be listed in `parity_gaps.json`:

- `intentional`: differences that stay, because the platforms work
  differently on purpose. Examples: the TUN inbound in place of SOCKS and
  tun2socks (its sniffing is still compared), no `dns` section, the split in
  the door's own stream, a door's host name looked up before the tunnel
  starts, a link the core would refuse refused before the build, a few
  links Android misreads that Go reads, and a backend outbound the service's
  lists refuse dialled from its link.
- `gaps`: differences to close, such as the resolvers of the DNS screen
  (decision 4 of the design) and socks links, which Go does not read.
- `load`: inputs whose Go config the pinned core refuses to load.
- `androidLoad`: inputs whose Android config the same core refuses to load.

An entry covers its input, or every input for the id `*`, at its `path` and
everything below it. A path segment `*` matches any one segment. Only
intentional entries may use the id `*`. Each entry has a `category` and a
one-line `reason`.

The test fails on a difference that no entry covers, and on an entry that no
longer matches any difference. So when a change closes a gap, the test fails
until the entry is removed, and the list only shrinks. When the test lists a
new difference, fix the Go side, or add an entry with the reason.

A second test loads every config the Go side builds into the pinned core:
the core's strict JSON reader, `Build`, and `core.New`, which opens no
connection and no TUN device. The backend's door links carry REALITY keys
that are not 32 bytes, which the core refuses, so this check puts a
well-formed made-up key in their place first; a missing key is left missing.
An input the core refuses must be under `load`, and an input listed there
must still be refused.

A third test loads every Android golden into the same core, reading it as
the phone's core does (unknown fields ignored), with a number for each local
port placeholder. An input whose Android config the core refuses must be
under `androidLoad`, and one listed there must still be refused. Several
reasons in `parity_gaps.json` say the core refuses Android's config too; this
keeps them true.

A fourth test makes sure the comparison can fail. It changes one field of an
Android golden at a time, for each field the design compares (the door's
address, port, id, flow and encryption, the transport, TLS and REALITY
fields, the split, the group's members, exits, penalties, dwell and probe
URLs, the rules and their order, the resolvers and the sniffing, a backend
outbound's fields and its splitter, the own-door penalty), and checks that
each change shows as a difference that no entry covers. It does the same
for what a golden says beside its config: the move back to our own doors,
and whether a door is dialled with the backend's outbound.
