package com.vpn.fortivavpn.handler

import android.content.Context
import com.vpn.fortivavpn.BuildConfig
import com.vpn.fortivavpn.receiver.CoreLogReceiver
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * Where the VPN core writes its log in a release build, and how the log
 * tail of a connection report reads it.
 *
 * The core runs at info, so that the tail shows why a connection failed
 * (V2rayConfigManager.useInfoLog). At info it writes lines that name each
 * site the phone opens and each door it dials. In logcat, anyone with adb
 * or a bug report from Developer options can read them. So a release build
 * sends the core's log to [file] instead, in the app's private cache,
 * where only this app reads it, and turns the core's access log off
 * (V2rayConfigManager.infoLog). A debug build keeps both in logcat, under
 * "GoLog", for adb.
 *
 * The connection report reads the file's last lines and puts them among
 * the app's own logcat lines by time ([merge], MainActivity.coreLogTail).
 * LogPrivacy then takes out every line that names a site or an address, as
 * it did when all of them came from logcat.
 *
 * The core only appends to the file. While a core runs, the tunnel's
 * process cuts the file back to its last [KEEP_BYTES] whenever it is
 * longer than [MAX_BYTES] ([startKeeping]), so it holds about what
 * logcat's buffer held.
 *
 * Logcat forgets the lines within minutes on a busy phone and at a
 * reboot. The file must not keep them longer than a report needs them:
 * a report reads them within a minute of the connect or the failure it
 * is about. So an alarm empties the file a few minutes after a core stops,
 * once no core has run for [KEEP_MS] ([stopKeeping], [expire]), and the
 * app empties it at once when the account is deleted ([erase]).
 */
object CoreLog {
    private const val FILE_NAME = "core.log"

    /** The file is cut back when it is longer than this. */
    internal const val MAX_BYTES = 256L * 1024

    /** What a cut keeps, and what [tail] reads: the last whole lines in this many bytes. */
    internal const val KEEP_BYTES = 64 * 1024

    private val CHECK_MS = TimeUnit.MINUTES.toMillis(1)

    /**
     * How long the file keeps its lines once no core runs. A running
     * core's file is marked every [CHECK_MS] while the phone is awake. A
     * core that wrote nothing through a long sleep can look this old, and
     * then loses the lines from before the sleep.
     */
    internal val KEEP_MS = TimeUnit.MINUTES.toMillis(5)

    /** The tunnel's process and the app's process cut and empty [file] in turn, under this file's lock. */
    private const val LOCK_NAME = "core.log.lock"

    /** This process's own turn: a second lock of one file in one process throws. */
    private val turn = Any()

    /** How far ahead of now a logcat time may be before it is taken for last year's. */
    private val DAY_MS = TimeUnit.DAYS.toMillis(1)

    /**
     * Go's log package: "2026/12/21 10:00:00.123456 ". Go has no local time
     * zone on Android, so this is UTC.
     */
    private val CORE_TIME = Regex("""^(\d{4})/(\d\d)/(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3})\d* """)

    /** `logcat -v time`: "12-21 13:30:00.123 ", in the phone's time zone. */
    private val LOGCAT_TIME = Regex("""^(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3}) """)

    private val UTC = TimeZone.getTimeZone("UTC")

    private var keeper: ScheduledExecutorService? = null

    fun file(context: Context): File = File(context.cacheDir, FILE_NAME)

    /**
     * What the core's "error" log setting names: [file] in a release
     * build, and null in a debug build, which leaves the core's log in
     * logcat.
     */
    fun target(context: Context, debugBuild: Boolean = BuildConfig.DEBUG): String? =
        if (debugBuild) null else file(context).path

    /**
     * Keeps [file] short while a core runs, and marks it as a running
     * core's ([keep]): now, then every minute. Empties it first when it is
     * left from a core that stopped long ago, so this core's lines do not
     * join them. Called by the tunnel's process before a core starts.
     */
    @Synchronized
    fun startKeeping(context: Context) {
        keeper?.shutdownNow()
        val file = file(context)
        expire(file)
        keeper = Executors.newSingleThreadScheduledExecutor { task ->
            Thread(task, "fortiva-core-log").apply { isDaemon = true }
        }.apply {
            scheduleWithFixedDelay({ keep(file) }, 0, CHECK_MS, TimeUnit.MILLISECONDS)
        }
    }

    /**
     * Stops [startKeeping]'s looks: the core has stopped. A report about
     * the stop still reads the core's last lines, so [file] is emptied
     * later, by an alarm that runs [expire] ([expireLater]). A core that
     * starts again first keeps the file young ([keep]), and the alarm
     * leaves it. If it never fires, the next start of the app or of a core,
     * the next message check (NoticeJobService) or the next report empties
     * it ([expire]).
     */
    @Synchronized
    fun stopKeeping(context: Context) {
        keeper?.shutdownNow()
        keeper = null
        // A minute more than KEEP_MS: the core writes its last lines just
        // after the stop, and the file must be old enough when the alarm fires.
        expireLater(context, KEEP_MS + CHECK_MS)
    }

    /** Asks Android to run [expire] in so many milliseconds (CoreLogReceiver). Tests replace it. */
    internal var expireLater: (Context, Long) -> Unit = { context, delayMs ->
        CoreLogReceiver.schedule(context, delayMs)
    }

    /**
     * One look of [startKeeping]: cuts [file] if it is too long, and sets
     * its time to [now]. The core sets it only when it writes, and a quiet
     * core is still running: its file must not look old to [expire].
     */
    internal fun keep(file: File, now: Long = System.currentTimeMillis()) {
        trim(file)
        try {
            if (file.exists()) file.setLastModified(now)
        } catch (_: Exception) {
        }
    }

    /**
     * Empties [file] when nothing has written to it or marked it ([keep])
     * for [keepMs]: no core has run since, and no report needs its lines.
     * Never throws.
     */
    fun expire(file: File, now: Long = System.currentTimeMillis(), keepMs: Long = KEEP_MS) {
        fun old() = file.length() > 0 && now - file.lastModified() >= keepMs
        try {
            if (!old()) return
            // Again in turn: a core may have started and written meanwhile.
            locked(file) { if (old()) empty(file) }
        } catch (_: Exception) {
        }
    }

    /** Empties [file] now, as when the account is deleted. Never throws. */
    fun erase(file: File) {
        try {
            locked(file) { empty(file) }
        } catch (_: Exception) {
        }
    }

    /**
     * Emptied, not deleted: a core that runs keeps writing to the file it
     * opened, and its next lines must still land in [file].
     */
    private fun empty(file: File) {
        if (file.exists()) RandomAccessFile(file, "rw").use { it.setLength(0) }
    }

    /**
     * Runs [block] in this process's turn ([LOCK_NAME]). Without it, an
     * erase in the app's process between a cut's read and its write back
     * in the tunnel's process would see the cut write the old lines back.
     */
    private fun <T> locked(file: File, block: () -> T): T = synchronized(turn) {
        RandomAccessFile(File(file.parentFile, LOCK_NAME), "rw").use { lock ->
            // Let go when the file closes.
            lock.channel.lock()
            block()
        }
    }

    /**
     * Cuts [file] back to the whole lines in its last [keep] bytes when it
     * is longer than [max]. The core can write while this runs. A line it
     * writes between the read and the cut is lost. One it writes between
     * the cut and the write back stays whole, before the kept lines, and
     * [merge] puts it back in order by its time. Never throws.
     */
    internal fun trim(file: File, max: Long = MAX_BYTES, keep: Int = KEEP_BYTES) {
        try {
            if (file.length() <= max) return
            locked(file) {
                if (file.length() <= max) return@locked
                val kept = RandomAccessFile(file, "rw").use { raf ->
                    val tail = lastLines(raf, keep)
                    raf.setLength(0)
                    tail
                }
                // Appended, as the core writes, so a line the core wrote
                // since the cut is not written over.
                FileOutputStream(file, true).use { it.write(kept) }
            }
        } catch (_: Exception) {
        }
    }

    /** The last [lines] lines of [file], from its last [KEEP_BYTES]. Empty when there is none. */
    fun tail(file: File, lines: Int): List<String> {
        return try {
            if (!file.isFile) return emptyList()
            val bytes = RandomAccessFile(file, "r").use { lastLines(it, KEEP_BYTES) }
            String(bytes, Charsets.UTF_8).split('\n').filter { it.isNotBlank() }.takeLast(lines)
        } catch (_: Exception) {
            emptyList()
        }
    }

    /**
     * The whole lines in the last [keep] bytes of [raf]: when they start
     * inside a line, that line is left out.
     */
    private fun lastLines(raf: RandomAccessFile, keep: Int): ByteArray {
        val size = raf.length()
        if (size <= keep) {
            return ByteArray(size.toInt()).also {
                raf.seek(0)
                raf.readFully(it)
            }
        }
        // One byte more, before them, says whether they start a line.
        val bytes = ByteArray(keep + 1)
        raf.seek(size - keep - 1)
        raf.readFully(bytes)
        val end = bytes.indexOf('\n'.code.toByte())
        return if (end < 0) ByteArray(0) else bytes.copyOfRange(end + 1, bytes.size)
    }

    /**
     * [logcat] (`logcat -v time` output) and [core] (lines of [file])
     * together, in order of time, as the last [lines] lines. The logcat
     * lines keep their order. The core's lines are sorted by time, because
     * a line the core writes during a cut lands before older ones ([trim]).
     * The core's lines are written as logcat shows the core's lines in a
     * debug build: "12-21 13:30:00.123 I/GoLog: [Info] ...", in [zone]. A
     * line with no time of its own goes with the line before it. [logcat]
     * comes back as it was when [core] is empty.
     */
    fun merge(
        logcat: String,
        core: List<String>,
        lines: Int,
        zone: TimeZone = TimeZone.getDefault(),
        now: Long = System.currentTimeMillis(),
    ): String {
        if (core.isEmpty()) return logcat
        val app = timed(logcat.split('\n').filter { it.isNotBlank() }) { logcatTime(it, zone, now) }
        // sortedBy is stable: lines of the same time keep their order.
        val ours = timed(core) { coreTime(it) }.sortedBy { it.first }
            .map { (time, line) -> time to asLogcat(time, line, zone) }
        val out = ArrayList<String>(app.size + ours.size)
        var a = 0
        var c = 0
        while (a < app.size || c < ours.size) {
            val takeApp = c >= ours.size || (a < app.size && app[a].first <= ours[c].first)
            out.add(if (takeApp) app[a++].second else ours[c++].second)
        }
        return out.takeLast(lines).joinToString("\n", postfix = "\n")
    }

    /** Each line with its time, or the time of the line before it. */
    private fun timed(lines: List<String>, time: (String) -> Long?): List<Pair<Long, String>> {
        var last = Long.MIN_VALUE
        return lines.map { line ->
            last = time(line) ?: last
            last to line
        }
    }

    private fun coreTime(line: String): Long? {
        val m = CORE_TIME.find(line) ?: return null
        val (y, mo, d, h, mi, s, ms) = m.destructured
        return millis(UTC, y.toInt(), mo.toInt(), d.toInt(), h.toInt(), mi.toInt(), s.toInt(), ms.toInt())
    }

    /**
     * logcat writes no year. It is this year's, unless that puts it more
     * than a day after [now]: then it is from last year.
     */
    private fun logcatTime(line: String, zone: TimeZone, now: Long): Long? {
        val m = LOGCAT_TIME.find(line) ?: return null
        val (mo, d, h, mi, s, ms) = m.destructured
        val year = Calendar.getInstance(zone).apply { timeInMillis = now }.get(Calendar.YEAR)
        val time = millis(zone, year, mo.toInt(), d.toInt(), h.toInt(), mi.toInt(), s.toInt(), ms.toInt())
        if (time <= now + DAY_MS) return time
        return millis(zone, year - 1, mo.toInt(), d.toInt(), h.toInt(), mi.toInt(), s.toInt(), ms.toInt())
    }

    private fun millis(zone: TimeZone, year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, ms: Int): Long =
        Calendar.getInstance(zone).apply {
            clear()
            set(year, month - 1, day, hour, minute, second)
            set(Calendar.MILLISECOND, ms)
        }.timeInMillis

    /** A line of the core's file as logcat shows the core's lines, at [time] in [zone]. */
    private fun asLogcat(time: Long, line: String, zone: TimeZone): String {
        val message = CORE_TIME.find(line)?.let { line.substring(it.range.last + 1) } ?: line
        if (time == Long.MIN_VALUE) return "I/GoLog: $message"
        val at = Calendar.getInstance(zone).apply { timeInMillis = time }
        // Locale.ROOT: the phone's language must not change the digits.
        return String.format(
            Locale.ROOT,
            "%02d-%02d %02d:%02d:%02d.%03d I/GoLog: %s",
            at.get(Calendar.MONTH) + 1,
            at.get(Calendar.DAY_OF_MONTH),
            at.get(Calendar.HOUR_OF_DAY),
            at.get(Calendar.MINUTE),
            at.get(Calendar.SECOND),
            at.get(Calendar.MILLISECOND),
            message,
        )
    }
}
