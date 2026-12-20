package com.vpn.fortivavpn.util

import android.util.Log
import io.flutter.embedding.engine.FlutterJNI

/**
 * Waits for Flutter's font manager on a thread of its own, so a headless
 * engine never waits for it on the main thread.
 *
 * FlutterLoader starts building the font manager on a worker thread once
 * the engine library is loaded: Skia reads every system font
 * (prefetchDefaultFontManager). A Dart entrypoint needs it, and when
 * executeDartEntrypoint runs on the main thread before it is built, the
 * main thread waits for it (txt::GetDefaultFontManager, held in
 * __cxa_guard_acquire). On slow phones that took seconds. Google Play's ANR
 * reports for 2.4.2 show it at the start of the message checks
 * (NoticeJobService) and the keeper (KeeperJobService): their jobs and the
 * alarm start them with the app's process just started.
 *
 * The font manager is built once per process and kept, so a second ask
 * waits for the first, then returns at once. Flutter 3.47 allows it and
 * only logs a warning (FlutterJNI.prefetchDefaultFontManager).
 */
object FlutterFonts {
    private const val TAG = "FortivaVPN"

    private val waiter = OffMain.thread("fortiva-flutter-fonts")

    /**
     * Runs [then] on the main thread once the font manager is built. Call it
     * after FlutterLoader's ensureInitializationComplete, which loads the
     * engine library. If the wait fails, [then] still runs, and the engine
     * waits on the main thread as it did before.
     */
    fun ready(then: () -> Unit) {
        waiter.run({ FlutterJNI().prefetchDefaultFontManager() }) { outcome ->
            outcome.onFailure { Log.w(TAG, "could not wait for the fonts: ${it.message}") }
            then()
        }
    }
}
