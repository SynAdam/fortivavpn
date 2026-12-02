import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Keeps iOS's tap on the status bar off the sheets and dialogs.
///
/// When iOS reads a touch as a tap on the status bar, Flutter's engine
/// sends the app a touch down and a touch up at the top left corner,
/// (0, 0), with 0 as their device (scrollViewShouldScrollToTop in the
/// engine's FlutterViewController). A real touch has a device of its own. A
/// Scaffold catches that touch at the top of the page and scrolls its list
/// to the top. While a sheet, a dialog or a menu is open, the barrier
/// behind it covers that corner instead, and the touch closes it. On the
/// iOS 27.2 iPad simulator a tap up to about 60 points from the top
/// counted as one, so a tap on the language button in the home header
/// opened the language sheet and that touch closed it again at once.
///
/// [install] drops that touch while a popup route ([PopupRoute]: a sheet,
/// a dialog, a menu) is the top route of the app's navigator, which
/// [observer] follows. Otherwise it goes through, so a page still scrolls
/// to the top. iOS only: no other platform sends it.
class StatusBarTap {
  StatusBarTap._();

  /// Follows the top route of the app's navigator, which MaterialApp is
  /// given in its navigatorObservers.
  static final NavigatorObserver observer = _TopRoute();

  /// Whether the status bar touch now down is being dropped, so its up is
  /// dropped with it.
  static bool _dropping = false;

  /// Put [filter] in front of the binding's pointer handler. Call it after
  /// the binding is set up. Does nothing outside iOS.
  static void install([ui.PlatformDispatcher? dispatcher]) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    final on = dispatcher ?? ui.PlatformDispatcher.instance;
    final forward = on.onPointerDataPacket;
    if (forward == null) return;
    on.onPointerDataPacket = (packet) {
      final kept = filter(packet);
      if (kept != null) forward(kept);
    };
  }

  /// [packet] without the status bar touch while a popup route is on top,
  /// or null when nothing is left of it.
  @visibleForTesting
  static ui.PointerDataPacket? filter(ui.PointerDataPacket packet) {
    if (!packet.data.any(isStatusBarTouch)) return packet;
    final kept = <ui.PointerData>[];
    for (final data in packet.data) {
      if (isStatusBarTouch(data)) {
        if (data.change == ui.PointerChange.down) {
          _dropping = (observer as _TopRoute).popupOnTop;
        }
        final drop = _dropping;
        if (data.change == ui.PointerChange.up) _dropping = false;
        if (drop) continue;
      }
      kept.add(data);
    }
    return kept.isEmpty ? null : ui.PointerDataPacket(data: kept);
  }

  /// Whether [data] is the down or the up of the engine's status bar touch.
  @visibleForTesting
  static bool isStatusBarTouch(ui.PointerData data) =>
      data.device == 0 &&
      data.kind == ui.PointerDeviceKind.touch &&
      data.physicalX == 0 &&
      data.physicalY == 0 &&
      (data.change == ui.PointerChange.down ||
          data.change == ui.PointerChange.up);
}

class _TopRoute extends NavigatorObserver {
  Route<dynamic>? _top;

  bool get popupOnTop => _top is PopupRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _top = route;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _top = previousRoute;

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(route, _top)) _top = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (identical(oldRoute, _top)) _top = newRoute;
  }
}
