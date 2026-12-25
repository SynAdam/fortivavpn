import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/tunnel_core.dart';
import '../data/models/server.dart';
import 'shared_link.dart';
import 'vless_link.dart';
import 'vless_link_host.dart';

/// The doors the core holds next to the one it dials.
///
/// A tunnel through one door ends when that door is blocked, and the user
/// has to tap connect again and wait for a new search. With standby doors
/// the core moves a failed connection to the next door by itself, and sends
/// new ones through whichever door is healthy.
///
/// The backend turns it on in its remote config with `standby_doors`. Only
/// where the tunnel's core has the group that does this: Android, the
/// desktop and iOS ([TunnelCore.sameAsAndroid]).
class StandbyDoors {
  StandbyDoors._();

  /// From remote config: the last one that landed, in this run of the app
  /// or an earlier one (AppConfigState). Off on a phone the backend has
  /// never answered.
  static bool enabled = false;

  /// Stands in for the platform check ([TunnelCore.sameAsAndroid]) in
  /// tests, which run on a desktop.
  @visibleForTesting
  static bool? androidOverride;

  /// From remote config (`move_back_to_own`): whether a tunnel through a
  /// community link holds some of our own doors too, so the core moves
  /// back to one of ours once it opens ([ownBehind]). Off on a phone the
  /// backend has never answered, and kept between launches like
  /// [enabled] (AppConfigState).
  static bool moveBack = false;

  /// From remote config (`move_back_every_s`): how often the tunnel's
  /// process asks the core to check our doors again while it is on a
  /// community link. Null leaves that to the core's own timing. The app
  /// has no interval of its own.
  static Duration? moveBackEvery;

  /// The most doors held next to the dialled one. Each costs a small probe
  /// every few minutes while the tunnel carries traffic, so the list is
  /// short. The Android core and the desktop core, which iOS runs too,
  /// enforce the same number.
  static const max = 4;

  /// The doors to hold next to [dialled], out of [paths], best first.
  ///
  /// Other doors of the same server come first, so a failover keeps the
  /// user on the server they chose when it can. They get at most [max] - 1
  /// slots when [paths] has a door of another server, and that door gets
  /// the last one, because a server that goes down takes all its doors
  /// with it. With five doors per server (two IPv4 addresses, one IPv6
  /// address and two Cloudflare doors) the dialled server alone would fill
  /// the group. Without another server, its own doors may take every slot.
  ///
  /// The dialled server's doors are ordered by address (see [_ownInOrder]),
  /// because the doors dialled at one address tend to fail together. Other
  /// servers' doors keep the order [paths] has them in, which is the
  /// backend's order for this carrier.
  ///
  /// When [ipv6] is false the phone has no IPv6 on this network, and doors
  /// dialled at an IPv6 address are left out. TCI home wifi has none, and
  /// such a door fails every check there with "tcp unreachable" while it
  /// takes a slot from a door that could carry the tunnel.
  ///
  /// [closed] holds the path keys of the doors the dial's own tap just
  /// found closed. They go after every other door, on the dialled server
  /// and among the rest, so they take a slot only when nothing else is
  /// left. Until 2.2.0 they took slots in the backend's order: a tap that
  /// found a server's other doors closed and dialled the one open door
  /// held those closed doors as its spares, and when that door was blocked
  /// later in the session the core had nowhere to go. A closed door is
  /// still better than an empty slot: a check can fail on a door the
  /// tunnel would carry, and the core measures its spares itself.
  ///
  /// When [cdnLast] is true, a Cloudflare door ([behindCloudflare]) failed
  /// the throughput sample on this network lately (PathMemory.cdnWeak).
  /// Cloudflare doors then go after the other doors, on the dialled server
  /// and among the rest. In Russia they pass the core's probes on a path
  /// that carries almost nothing, and the core moved sessions from REALITY
  /// doors onto them (clients #590). What this tap saw still comes first:
  /// an open Cloudflare door goes before the doors the tap found closed,
  /// and none of this applies when [dialled] is a Cloudflare door. On some
  /// networks they are the only doors that carry. After one sample with no
  /// rate there, the core must still have an open door to move to.
  ///
  /// Empty when the feature is off, on a platform whose core has no group
  /// ([TunnelCore.sameAsAndroid]), or when [dialled] is a shared or
  /// community link: those are not ours, and our doors are not a fallback
  /// the user asked for.
  static List<Server> pick(
    Server dialled,
    List<Server> paths, {
    bool? android,
    bool ipv6 = true,
    Set<String> closed = const {},
    bool cdnLast = false,
  }) {
    // The desktop core, and the iOS extension that runs it, hold a door
    // group as Android's does: the same autoselect outbound, built from the
    // same connect arguments.
    final grouped = android ?? androidOverride ?? TunnelCore.sameAsAndroid;
    if (!enabled || !grouped) return const [];
    if (dialled.door == null) return const [];

    final seen = <String>{dialled.pathKey};
    final own = <Server>[];
    final rest = <Server>[];
    for (final path in paths) {
      if (path.door == null || !seen.add(path.pathKey)) continue;
      if (!ipv6 && dialsIpv6(path)) continue;
      (path.sameServerAs(dialled) ? own : rest).add(path);
    }
    final ownSlots = rest.isEmpty ? max : max - 1;
    // A tunnel dialled through a Cloudflare door is on one already: the
    // tap found it open, or the network remembers it.
    final weak = cdnLast && !behindCloudflare(dialled);
    List<Server> inOrder(List<Server> doors) =>
        _closedLast(_cdnLast(doors, weak), closed);
    return [
      ...inOrder(_ownInOrder(dialled, own)).take(ownSlots),
      ...inOrder(rest),
    ].take(max).toList();
  }

  /// [doors] in their order, with the ones in [closed] moved after the rest.
  static List<Server> _closedLast(List<Server> doors, Set<String> closed) {
    if (closed.isEmpty) return doors;
    return [
      for (final d in doors)
        if (!closed.contains(d.pathKey)) d,
      for (final d in doors)
        if (closed.contains(d.pathKey)) d,
    ];
  }

  /// [doors] in their order, with the Cloudflare doors moved after the
  /// rest when [cdnLast] is true.
  static List<Server> _cdnLast(List<Server> doors, bool cdnLast) {
    if (!cdnLast) return doors;
    return [
      for (final d in doors)
        if (!behindCloudflare(d)) d,
      for (final d in doors)
        if (behindCloudflare(d)) d,
    ];
  }

  /// Whether [door] is one of this device's own doors behind Cloudflare,
  /// such as `ws-tls` and `httpupgrade-tls`: the doors whose links use
  /// plain TLS, the kind ConnectTrace.kindOf calls "cdn". Read from the
  /// link, not the door id. Never a shared or community link.
  static bool behindCloudflare(Server door) =>
      door.isDedicated &&
      door.door != null &&
      VlessLink.security(door.connectionUri) == 'tls';

  /// The shared links to hold next to [dialled], a shared link the connect
  /// flow fell back on: the first [count] of [spares] that are not
  /// [dialled], that the core can dial and that are encrypted
  /// ([SharedLink.usableShared]), at most [max] - 1.
  ///
  /// [pick] holds none next to a shared link, and a community link that
  /// died in the middle of a session ended the tunnel: community links
  /// live for hours, not days. These spares are links the same fallback
  /// found open, or had not reached yet, in its order, so the core moves
  /// to the next one by itself instead.
  ///
  /// Empty when the feature is off, on a platform whose core has no group
  /// ([TunnelCore.sameAsAndroid]), or with no [count].
  static List<Server> shared(
    Server dialled,
    List<Server> spares, {
    required int? count,
    bool? android,
  }) {
    final grouped = android ?? androidOverride ?? TunnelCore.sameAsAndroid;
    if (!enabled || !grouped || count == null || count <= 0) {
      return const [];
    }
    final seen = <String>{dialled.pathKey};
    return [
      for (final s in spares)
        if (!s.isDedicated &&
            SharedLink.usableShared(s.connectionUri) &&
            seen.add(s.pathKey))
          s,
    ].take(count < max ? count : max - 1).toList();
  }

  /// Our own doors to hold behind [dialled], a community link, so the
  /// tunnel moves back to our servers once one of them opens, without a
  /// new tap and without a drop: the core moves new connections to a
  /// member of its group as soon as that member answers its probes, and
  /// ranks every community link behind our doors (V2rayConfigManager,
  /// own-first penalties).
  ///
  /// Our doors from [pool] in its order, at most [slots], the ones dialled
  /// at an address no door before them is dialled at first, so one blocked
  /// address does not fill every slot. IPv6 doors are left out when [ipv6]
  /// is false, as in [pick].
  ///
  /// Empty unless [moveBack] and [enabled] are on, on a platform whose
  /// core ranks and checks them ([TunnelCore.sameAsAndroid]: Android, the
  /// desktop and the iOS extension, where the tunnel's process runs the
  /// checks), and only when [dialled] is a community link.
  static List<Server> ownBehind(
    Server dialled,
    List<Server> pool, {
    required int slots,
    bool ipv6 = true,
    bool? android,
  }) {
    final grouped = android ?? androidOverride ?? TunnelCore.sameAsAndroid;
    if (!moveBack || !enabled || !grouped || slots <= 0) return const [];
    if (!dialled.isCommunity) return const [];
    final seen = <String>{};
    final hosts = <String>{};
    final fresh = <Server>[];
    final again = <Server>[];
    for (final door in pool) {
      if (door.door == null || !door.isDedicated) continue;
      if (!seen.add(door.pathKey)) continue;
      if (!ipv6 && dialsIpv6(door)) continue;
      (hosts.add(VlessLinkHost.of(door)) ? fresh : again).add(door);
    }
    return [...fresh, ...again].take(slots).toList();
  }

  /// What the core's door group adds to the score of a shared link held
  /// behind one of our doors ([withStandIn]): the mark the core gives every
  /// door that is not ours while our doors stand behind a community link
  /// (V2rayConfigManager.OWN_FIRST_PENALTY_MS, and OwnFirstPenalty in
  /// windows/core/internal/config). The group counts a penalty only for a
  /// door it measured alive, so the link carries the tunnel only while none
  /// of our doors in the group works.
  static const sharedBehindOwnMs = 30000;

  /// [standby], the doors held next to [dialled], one of our doors, with
  /// [standIn] in the last slot: the shared link the tunnel was on before
  /// it moved to our doors (ConnectFlow.moveOffStandIn). When our door
  /// fails, while the tunnel comes up or later, the core moves to the link
  /// by itself, with no second break. It ranks the link behind our doors
  /// (VpnService.penaltyIn, [sharedBehindOwnMs]).
  ///
  /// [standby] as it is when the feature is off, on a platform whose core
  /// has no group ([TunnelCore.sameAsAndroid]), when [dialled] is not one
  /// of our doors, or when the core cannot dial [standIn].
  static List<Server> withStandIn(
    Server dialled,
    List<Server> standby,
    Server standIn, {
    bool? android,
  }) {
    final grouped = android ?? androidOverride ?? TunnelCore.sameAsAndroid;
    if (!enabled || !grouped) return standby;
    if (!dialled.isDedicated || dialled.door == null) return standby;
    if (standIn.isDedicated ||
        standIn.isPsiphon ||
        !SharedLink.usable(standIn.connectionUri)) {
      return standby;
    }
    return [
      ...standby.where((d) => d.pathKey != standIn.pathKey).take(max - 1),
      standIn,
    ];
  }

  /// Whether [door] is dialled at an IPv6 address, such as the backend's
  /// "-v6" doors. Read from the link, not the door id.
  static bool dialsIpv6(Server door) =>
      InternetAddress.tryParse(VlessLinkHost.of(door))?.type ==
      InternetAddressType.IPv6;

  /// The dialled server's other doors, in the order they get its slots.
  ///
  /// 1. The dialled door at another address of the same family: the "-b"
  ///    copy when the first IPv4 door is dialled, and that door when the
  ///    copy is. When the dialled address is blocked in the middle of a
  ///    session, the core moves to the same server at its other address,
  ///    and the user's traffic keeps the same exit.
  /// 2. Each other door dialled at an address that no door before it is
  ///    dialled at, in the order of [own]: a Cloudflare door, the IPv6 copy.
  /// 3. The doors dialled at an address the group already holds. The second
  ///    Cloudflare door is one: every Cloudflare door is dialled at the same
  ///    Cloudflare address.
  static List<Server> _ownInOrder(Server dialled, List<Server> own) {
    final copies = <Server>[];
    final others = <Server>[];
    for (final door in own) {
      (_sameDoorElsewhere(door, dialled) ? copies : others).add(door);
    }
    final held = {VlessLinkHost.of(dialled)};
    final fresh = <Server>[];
    final again = <Server>[];
    for (final door in [...copies, ...others]) {
      (held.add(VlessLinkHost.of(door)) ? fresh : again).add(door);
    }
    return [...fresh, ...again];
  }

  /// Whether [door] is [dialled] at another address: the same settings
  /// ([VlessLink.strategy] leaves out the address and the credential), a
  /// different address, and both IPv4 or both IPv6.
  static bool _sameDoorElsewhere(Server door, Server dialled) =>
      VlessLinkHost.of(door) != VlessLinkHost.of(dialled) &&
      dialsIpv6(door) == dialsIpv6(dialled) &&
      mapEquals(
        VlessLink.strategy(door.connectionUri),
        VlessLink.strategy(dialled.connectionUri),
      );
}
