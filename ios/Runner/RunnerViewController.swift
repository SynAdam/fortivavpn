import Flutter
import UIKit

/// The app's FlutterViewController (Main.storyboard). It keeps the page
/// clear of the iPad's window controls.
///
/// From iPadOS 26, an app in a window, a tile or Slide Over has the
/// window's controls (three dots) at its top left corner, drawn over the
/// app. Flutter lays the page out in the view's safe area, which does not
/// include them, so they covered the Back button of every pushed page and
/// took its taps. Where they stand below the top of the safe area, this
/// moves the safe area's top down to below them with
/// additionalSafeAreaInsets. Flutter's MediaQuery padding follows, so
/// every app bar and the home header sit under them.
///
/// Where they are is read from the window's safe area adapted to its
/// corners (UIView.LayoutRegion, iOS 26). It is read on the window, not on
/// this view, because additionalSafeAreaInsets moves this view's safe area
/// and leaves the window's as it is. Before iOS 26 there are no window
/// controls, and nothing changes. An iPhone has none either: its adapted
/// safe area is its safe area.
@objc(RunnerViewController)
class RunnerViewController: FlutterViewController {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clearWindowControls()
    }

    private func clearWindowControls() {
        guard #available(iOS 26.0, *), let window = viewIfLoaded?.window else { return }
        let top = window.safeAreaInsets.top
        let clear = window.edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top
        let extra = max(0, clear - top)
        // Only a change, so the layout this starts ends here.
        if abs(additionalSafeAreaInsets.top - extra) >= 0.5 {
            additionalSafeAreaInsets.top = extra
        }
    }
}
