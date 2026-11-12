package com.pulse.pulse

import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * AudioServiceActivity — щоб працювало фонове відтворення й керування зі шторки (audio_service).
 *
 * Канал "pulse/android":
 *  - initTools: розпаковує Python + yt-dlp + ffmpeg (youtubedl-android) і повертає шляхи та змінні
 *    середовища, щоб Dart запускав їх так само, як yt-dlp.exe/ffmpeg.exe на Windows;
 *  - updateYtDlp: оновлення yt-dlp;
 *  - scanAudio: шляхи до всієї музики на телефоні (MediaStore).
 */
class MainActivity : AudioServiceActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pulse/android")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                // Посилання, яким поділилися з Pulse при запуску.
                "takeSharedText" -> result.success(sharedText(intent).also { intent?.removeExtra(Intent.EXTRA_TEXT) })
                "initTools" -> background(result) { initTools() }
                "updateYtDlp" -> background(result) {
                    YoutubeDL.getInstance().updateYoutubeDL(applicationContext)?.name
                }
                "scanAudio" -> background(result) { scanAudio() }
                "saveToDownloads" -> background(result) {
                    saveToDownloads(call.argument<String>("path")!!, call.argument<String>("name")!!)
                }
                "multicastLock" -> {
                    setMulticast(call.arguments as Boolean)
                    result.success(null)
                }
                "syncLock" -> {
                    setSyncLock(call.arguments as Boolean)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    // Поділилися посиланням, коли Pulse уже відкритий.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        sharedText(intent)?.let { channel?.invokeMethod("shared", it) }
    }

    private fun sharedText(intent: Intent?): String? =
        if (intent?.action == Intent.ACTION_SEND) intent.getStringExtra(Intent.EXTRA_TEXT) else null

    /** Довгі операції — у фоновому потоці, відповідь — у головному. */
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Throwable) {
                // Увесь ланцюжок причин: ExceptionInInitializerError сам по собі нічого не каже.
                val chain = generateSequence(e) { it.cause }.take(5).joinToString(" ← ") { it.toString() }
                main.post { result.error("native", chain, null) }
            }
        }
    }

    private fun initTools(): Map<String, Any?> {
        YoutubeDL.getInstance().init(applicationContext)
        FFmpeg.getInstance().init(applicationContext)
        // Ті самі шляхи й змінні, з якими youtubedl-android запускає yt-dlp сам.
        val binDir = File(applicationInfo.nativeLibraryDir)
        val baseDir = File(noBackupFilesDir, "youtubedl-android")
        val pythonDir = File(baseDir, "packages/python")
        val ffmpegDir = File(baseDir, "packages/ffmpeg")
        val aria2cDir = File(baseDir, "packages/aria2c")
        val env = mapOf(
            "LD_LIBRARY_PATH" to "${pythonDir.absolutePath}/usr/lib:${ffmpegDir.absolutePath}/usr/lib:${aria2cDir.absolutePath}/usr/lib",
            "SSL_CERT_FILE" to "${pythonDir.absolutePath}/usr/etc/tls/cert.pem",
            "PYTHONHOME" to "${pythonDir.absolutePath}/usr",
            "HOME" to "${pythonDir.absolutePath}/usr",
            "TMPDIR" to cacheDir.absolutePath,
            "PATH" to (System.getenv("PATH") ?: "") + ":" + binDir.absolutePath,
        )
        return mapOf(
            "python" to File(binDir, "libpython.so").absolutePath,
            "ytdlp" to File(baseDir, "yt-dlp/yt-dlp").absolutePath,
            "ffmpeg" to File(binDir, "libffmpeg.so").absolutePath,
            // QuickJS — JavaScript-рушій, без якого yt-dlp не розшифровує посилання YouTube.
            "qjs" to File(binDir, "libqjs.so").absolutePath,
            "env" to env,
        )
    }

    /** Копіює файл у загальні «Завантаження» (архів Pulse), щоб його можна було перенести на інший пристрій. */
    private fun saveToDownloads(path: String, name: String): String {
        val src = File(path)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            val values = android.content.ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "application/zip")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Не вдалося створити файл у Завантаженнях")
            contentResolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return "Завантаження/$name"
        }
        @Suppress("DEPRECATION")
        val dir = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS)
        dir.mkdirs()
        src.copyTo(File(dir, name), overwrite = true)
        return File(dir, name).absolutePath
    }

    // Без цього частина телефонів відкидає широкомовні UDP-пакети (пошук пристроїв для синхронізації).
    private var multicast: android.net.wifi.WifiManager.MulticastLock? = null

    private fun setMulticast(on: Boolean) {
        if (on && multicast == null) {
            val wifi = applicationContext.getSystemService(WIFI_SERVICE) as android.net.wifi.WifiManager
            multicast = wifi.createMulticastLock("pulse-sync").apply { setReferenceCounted(false); acquire() }
        } else if (!on) {
            multicast?.release()
            multicast = null
        }
    }

    // Під час синхронізації Wi-Fi не має засинати, а екран — гаснути (інакше з'єднання рвуться).
    private var wifiLock: android.net.wifi.WifiManager.WifiLock? = null
    private var wakeLock: android.os.PowerManager.WakeLock? = null

    private fun setSyncLock(on: Boolean) {
        if (on) {
            if (wifiLock == null) {
                val wifi = applicationContext.getSystemService(WIFI_SERVICE) as android.net.wifi.WifiManager
                @Suppress("DEPRECATION")
                wifiLock = wifi.createWifiLock(android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF, "pulse-sync")
                    .apply { setReferenceCounted(false); acquire() }
            }
            if (wakeLock == null) {
                val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
                wakeLock = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "pulse:sync")
                    .apply { setReferenceCounted(false); acquire(60 * 60 * 1000L) }
            }
            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            wifiLock?.release(); wifiLock = null
            wakeLock?.release(); wakeLock = null
            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun scanAudio(): List<String> {
        val out = ArrayList<String>()
        @Suppress("DEPRECATION")
        val projection = arrayOf(MediaStore.Audio.Media.DATA)
        val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0"
        contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, projection, selection, null, null,
        )?.use { c ->
            val col = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            while (c.moveToNext()) {
                val path = c.getString(col) ?: continue
                if (File(path).canRead()) out.add(path)
            }
        }
        return out
    }
}
