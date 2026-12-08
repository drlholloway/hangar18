package dev.laneholloway.obd2tech

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.IOException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var classic: ClassicBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        classic = ClassicBridge(applicationContext, messenger)
        MethodChannel(messenger, "obd2tech/recording").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        askToNotify()
                        val intent = Intent(this, RecordingService::class.java).putExtra(
                            RecordingService.EXTRA_LOCATION,
                            call.argument<Boolean>("location") == true
                        )
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, RecordingService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                // Recording carries on in the foreground without the service.
                result.error("service", e.message ?: e.javaClass.simpleName, null)
            }
        }
        MethodChannel(messenger, "obd2tech/files").setMethodCallHandler { call, result ->
            if (call.method != "copyToDocuments") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            val name = call.argument<String>("name")
            if (path == null || name == null) {
                result.error("arguments", "path and name are required", null)
                return@setMethodCallHandler
            }
            // File copying stays off the main thread.
            Thread {
                try {
                    val outcome = copyToDocuments(path, name)
                    runOnUiThread { result.success(outcome) }
                } catch (e: Exception) {
                    runOnUiThread {
                        result.error("copy", e.message ?: e.javaClass.simpleName, null)
                    }
                }
            }.start()
        }
    }

    /**
     * Copies a session log into the shared Documents/Hangar18 folder
     * through MediaStore, which needs no storage permission. A copy of the
     * same name is replaced, unless it is already the same size.
     */
    private fun copyToDocuments(path: String, name: String): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IOException("needs Android 10 or later")
        }
        val source = File(path)
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val folder = Environment.DIRECTORY_DOCUMENTS + "/Hangar18/"
        contentResolver.query(
            collection,
            arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.SIZE),
            "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
            arrayOf(folder, name),
            null
        )?.use { found ->
            if (found.moveToFirst()) {
                if (found.getLong(1) == source.length()) return "exists"
                contentResolver.delete(
                    ContentUris.withAppendedId(collection, found.getLong(0)), null, null
                )
            }
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            // The generic type, so the name keeps its own extension.
            put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream")
            put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(collection, values)
            ?: throw IOException("could not create the file")
        try {
            val out = contentResolver.openOutputStream(uri)
                ?: throw IOException("could not open the file")
            out.use { o -> source.inputStream().use { it.copyTo(o) } }
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
        values.clear()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        contentResolver.update(uri, values, null, null)
        return "copied"
    }

    /**
     * Android 13 and later hide the "recording" notification unless the
     * user allows notifications. The service runs either way; the answer is
     * not waited for.
     */
    private fun askToNotify() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 18)
        }
    }

    override fun onDestroy() {
        // The engine dies with the activity, and the session with it.
        stopService(Intent(this, RecordingService::class.java))
        classic?.dispose()
        classic = null
        super.onDestroy()
    }
}
