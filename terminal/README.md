# Fortiva for the terminal (preview)

Fortiva for the programs you run in a terminal on Linux and macOS: git,
curl, package managers, build tools and anything else that takes a proxy.
The program keeps a Fortiva connection up and opens a proxy port on this
computer only, `127.0.0.1:10808`, that takes SOCKS5 and HTTP. Nothing else
on the computer changes: no network settings, no root, no system service.

This is a closed preview. The team gives each person the files and a
preview code by hand. Without a valid code the program does not connect.

It is the same Fortiva as the apps: the same daily allowance, the same
Premium and Premium keys, the same servers and the same choice of
location. The computer is a device of its own, with its own allowance.

## What a computer needs

| | |
|---|---|
| System | Linux (x86-64 or 64-bit Arm) or macOS 12 or newer (Intel or Apple silicon) |
| Rights | none: it runs as you |
| Room | about 60 MB |

## Starting it

Unpack the file for your system and start the program with your code:

```sh
tar -xzf fortiva-terminal-linux-amd64.tar.gz
cd fortiva-terminal
./fortiva-terminal run -code YOUR-CODE
```

When it starts it prints the apps' Terms line, "By continuing you agree to
the Terms: https://fortivavpn.com/terms", and the privacy policy,
https://fortivavpn.com/privacy, before it registers or sends anything.

The code is kept for the next runs, so after the first one
`./fortiva-terminal run` is enough. Keep the program next to `geoip.dat`
and `geosite.dat`, or pass `-assets DIR`.

On macOS, a file downloaded with a browser is held back by Gatekeeper.
Run `xattr -d com.apple.quarantine fortiva-terminal` once in the folder.

The program runs until you press Ctrl-C. To keep it running after the
terminal closes, start it with `nohup ./fortiva-terminal run &`.

## Using the proxy port

In each terminal you want to use it from, run the line the program
prints when it starts. It names the program by its full path, so it works
in any folder. When `run` was started with `FORTIVA_TERMINAL_DIR`, the
line sets that folder for `env` too:

```sh
eval "$(/full/path/to/fortiva-terminal env)"
```

Without the full path the shell finds no `fortiva-terminal`, and no proxy
is set: check that `echo "$http_proxy"` prints the port.

This sets `http_proxy`, `https_proxy` and `all_proxy` (and their upper-case
names) to the port, with its user name and password, and `no_proxy` to
this computer. Most tools read them: curl, wget, git over HTTPS, pip, npm,
Go and many more. A tool that takes a proxy setting of its own takes the
same address: `http://fortiva:PASSWORD@127.0.0.1:10808`, or
`socks5h://fortiva:PASSWORD@127.0.0.1:10808`.

The password is made new each time the program starts, so run the
`eval` line again after a restart. It keeps other
people's programs on the same computer off the port. The port listens on
the loopback address only; `-listen` takes another loopback address or
port, never one other computers can reach.

The port carries TCP. A program that needs UDP through a proxy gets a
refusal.

## The other commands

The commands below start with `fortiva-terminal`. Run them as
`./fortiva-terminal` in the program's folder, by the full path anywhere
else, or put the folder on your `PATH` first, for example in `~/.bashrc`
or `~/.zshrc`:

```sh
export PATH="$HOME/fortiva-terminal:$PATH"   # the folder you unpacked
```

```sh
fortiva-terminal status          # what it is doing, as JSON
fortiva-terminal disconnect      # off; the port answers "not connected"
fortiva-terminal connect         # on again
fortiva-terminal location        # the locations, as JSON, and the one chosen
fortiva-terminal location ID     # choose one by its number in that list
fortiva-terminal location auto   # no choice: the first one that works
fortiva-terminal redeem CODE     # a Premium key or a gift code; a creator's code shows its terms
fortiva-terminal redeem CODE --yes   # apply a creator's code after reading its terms
fortiva-terminal gift            # take the gift of the event the backend offers
fortiva-terminal version         # what it was built from
```

Premium keys are sold on the website, https://fortivavpn.com/premium, as
the Windows and Mac apps' "Buy on the website" says. `status` says
`buy_on_website: true` when that page sells a key this program takes.
Support is at https://fortivavpn.com/support.

`status` says `refused` with the reason when the preview is closed or the
code is not valid. The program then asks again an hour later, or at once
after `fortiva-terminal connect`.

A creator's code is not applied at once. `redeem` prints what it gives in
`preview`, such as the data a day (`mb_per_day`), for how many `days`, and
the discount (`pct`), with `ok: false`. When this computer can use the code
there is a `confirm` line too, and the same command with `--yes` applies it.
`status` then names the code in `your_code`, with its gift and its discount
while they last.

During an event, `status` can show the event's gift in `gift_event`, as
the router's does (`router/README.md`). `fortiva-terminal gift` takes it
and prints `{"ok": true, "until": "..."}`, or `{"error": "<reason>"}`
when it was not added. Then the program asks for its doors again, so the
allowance in `status` holds the gift. While it is turned off
(`fortiva-terminal disconnect`), it asks the backend nothing, so `status`
shows the gift after the next `connect`.

The options of `run`:

| Option | |
|---|---|
| `-code CODE` | the preview code, kept for the next runs (or `FORTIVA_PREVIEW_CODE`) |
| `-listen ADDR` | the proxy port, `127.0.0.1:10808` by default |
| `-block-adult` | block adult content, as the apps' setting does |
| `-direct-country CC` | a country's sites go around Fortiva, as the apps' setting does |
| `-dns LIST` | the resolvers asked through Fortiva |
| `-lang CC` | your language, for the backend |
| `-assets DIR` | where `geoip.dat` and `geosite.dat` are |
| `-debug` | log the core's lines too |

`FORTIVA_TERMINAL_DIR` moves the folder the program keeps its device id,
code and saved connection data in. By default it is
`~/.config/fortiva-terminal` on Linux and
`~/Library/Application Support/fortiva-terminal` on macOS. Delete that
folder to start as a new device.

Every command needs the same `FORTIVA_TERMINAL_DIR` as `run`, because
`env`, `status`, `connect`, `disconnect`, `location`, `redeem` and `gift`
find the running program through that folder. Without it they say the
program is not running. The `eval` line `run` prints sets it for `env`.
For the other commands, export it in each terminal, or in `~/.bashrc` or
`~/.zshrc`:

```sh
export FORTIVA_TERMINAL_DIR="$HOME/fortiva-state"   # the folder run had
```

## What it sends

What the router sends (`router/README.md`): the registration with the
system and processor (such as `linux/amd64`) and no model, the
connection's events with their byte counts, and the preview code with
every call. It sends nothing about the sites or the programs that use the
port. The privacy policy is https://fortivavpn.com/privacy.

## How it works

`windows/core/cmd/fortiva-terminal` is the router build's agent
(`internal/agent`) and tunnel (`internal/engine`) without a TUN interface:
the tunnel only dials. The proxy port (`internal/localproxy`) sends every
connection it takes into the tunnel by the tunnel's own routing rules
(`Engine.Dial`), so the sites the apps send around the tunnel go around
it here too. The agent's calls to the backend go through the tunnel while
it is up.

The control socket is `control.sock` in the program's folder, open only to
you. `env` asks it for the port and its password.

## Building

```bash
terminal/build.sh                           # every target, into terminal/dist/
terminal/build.sh linux-amd64 darwin-arm64  # only these
```

It cross-compiles from any computer with Go, and makes
`fortiva-terminal-<os>-<arch>.tar.gz` for each target with
`fortiva-terminal-SHA256SUMS`. It refuses a program not built from the
patched core. The API relays are read from `lib/api/built_in.dart` and
passed to the compiler, as for the router; they are never written to a
file.

## Tests

```bash
cd windows/core
./stage.sh
go test ./cmd/fortiva-terminal ./internal/localproxy ./internal/agent
```

## Not done yet

The program runs the router's agent, so the items of the router's list
(`router/README.md`, "Not done yet") that are about the agent apply to it
too. Its own:

- A Windows build. Linux and macOS came first.
- UDP through the port (SOCKS5 UDP ASSOCIATE).
- Starting with the computer, as a systemd user unit or a launchd agent.
- Measuring the connection again after the computer changes networks. The
  router watches its routing table for that; this program finds out only
  when the checks through the tunnel fail, at most about three minutes
  later.
- Updating itself. It keeps its version until a new download.
- The team's messages and the support chat. Until then support is on the
  website, https://fortivavpn.com/support.
- Invite codes: entering a friend's code, and the invite rewards, as the
  apps' invite card has them.
- A switch that stops the reports, as the apps' "Share connection
  diagnostics" does. Until then the program always sends what "What it
  sends" lists.
- A first-run notice, as the apps have, that says in plain words what the
  program sends and asks the person to go on. Until then the program
  prints the Terms line and the privacy policy's address each time it
  starts.
- Pages in other languages. The program and this page are English only.

## What the terminal program cannot do that phones do

- It cannot ask for Google Play's rating card or read a Google Play
  purchase, for the reasons the router cannot (`router/README.md`). A
  Premium key works on it (`fortiva-terminal redeem`).
