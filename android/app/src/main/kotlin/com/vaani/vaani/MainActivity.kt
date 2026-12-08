package com.vaaniAi.vaani

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.app.DownloadManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vaani/downloads")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "savePdf" -> {
                        val name = call.argument<String>("name")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (name == null || bytes == null) {
                            result.error("ARGS", "name/bytes missing", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val uri = savePdfToDownloads(name, bytes)
                                notifyDone(uri, name)
                                runOnUiThread { result.success(uri.toString()) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("SAVE_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "openFile" -> {
                        val uri = call.argument<String>("uri")
                        result.success(uri != null && openPdf(Uri.parse(uri)))
                    }
                    "enqueueDownload" -> {
                        val url = call.argument<String>("url")
                        val name = call.argument<String>("name")
                        if (url == null || name == null) {
                            result.error("ARGS", "url/name missing", null)
                        } else {
                            try {
                                result.success(enqueueRemote(url, name))
                            } catch (e: Exception) {
                                result.error("ENQUEUE_FAILED", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Saves into the public Downloads collection so the file shows up in
     *  the phone's file manager. Returns a content:// Uri. */
    private fun savePdfToDownloads(name: String, bytes: ByteArray): Uri {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "application/pdf")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw Exception("MediaStore insert failed")
            try {
                writeWithProgress(resolver.openOutputStream(uri), bytes, name)
                val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            return uri
        }
        // API < 29: direct write (WRITE_EXTERNAL_STORAGE, requested from Dart),
        // then register with the media scanner to get a shareable Uri.
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        dir.mkdirs()
        var file = File(dir, name)
        var n = 1
        while (file.exists()) {
            file = File(dir, name.removeSuffix(".pdf") + " ($n).pdf")
            n++
        }
        writeWithProgress(file.outputStream(), bytes, name)
        var scanned: Uri? = null
        val latch = CountDownLatch(1)
        MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf("application/pdf")) { _, u ->
            scanned = u
            latch.countDown()
        }
        latch.await(3, TimeUnit.SECONDS)
        return scanned ?: throw Exception("Saved, but could not index the file")
    }

    private fun viewIntent(uri: Uri): Intent =
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/pdf")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    private fun openPdf(uri: Uri): Boolean = try {
        startActivity(viewIntent(uri))
        true
    } catch (e: Exception) {
        false
    }

    private val notificationsAllowed: Boolean
        get() = NotificationManagerCompat.from(this).areNotificationsEnabled()

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(
                NotificationChannel("downloads", "Downloads", NotificationManager.IMPORTANCE_LOW)
            )
        }
    }

    /** Writes [bytes] in chunks, showing a determinate progress notification
     *  in the notification panel (skipped silently if notifications are off). */
    private fun writeWithProgress(out: java.io.OutputStream?, bytes: ByteArray, name: String) {
        if (out == null) throw Exception("Could not open output stream")
        val id = name.hashCode()
        val show = notificationsAllowed
        if (show) ensureChannel()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder = NotificationCompat.Builder(this, "downloads")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Downloading invoice")
            .setContentText(name)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        out.use { o ->
            val chunk = 16 * 1024
            var written = 0
            var lastPct = -1
            while (written < bytes.size) {
                val n = minOf(chunk, bytes.size - written)
                o.write(bytes, written, n)
                written += n
                val pct = (written * 100L / bytes.size).toInt()
                if (show && pct != lastPct && (pct % 10 == 0 || pct == 100)) {
                    lastPct = pct
                    nm.notify(id, builder.setProgress(100, pct, false).build())
                }
            }
        }
    }

    /** Replaces the progress notification with "Download complete"; tapping
     *  it opens the PDF. */
    private fun notifyDone(uri: Uri, name: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!notificationsAllowed) {
            nm.cancel(name.hashCode())
            return
        }
        ensureChannel()
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val pi = PendingIntent.getActivity(this, name.hashCode(), viewIntent(uri), flags)
        val n = NotificationCompat.Builder(this, "downloads")
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Download complete")
            .setContentText("$name — tap to open")
            .setContentIntent(pi)
            .setAutoCancel(true)
            .setOngoing(false)
            .setProgress(0, 0, false)
            .build()
        nm.notify(name.hashCode(), n)
    }

    /** Remote files: handed to the system DownloadManager, which shows its
     *  own progress / "Download complete" notifications and saves to Downloads. */
    private fun enqueueRemote(url: String, name: String): Long {
        val req = DownloadManager.Request(Uri.parse(url))
            .setTitle(name)
            .setMimeType("application/pdf")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name)
        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        return dm.enqueue(req)
    }
}
