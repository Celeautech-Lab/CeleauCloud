package com.celeautech.celeau_cloud

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * Tells whether the device is a TV; installation of a downloaded update (after the user's consent), opening a
 * downloaded file and saving one to Downloads.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "celeaucloud/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(isTv())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "celeaucloud/installer")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "canInstall" -> result.success(
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                                packageManager.canRequestPackageInstalls()
                        )
                        "openInstallSettings" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        Uri.parse("package:$packageName")
                                    )
                                )
                            }
                            result.success(null)
                        }
                        "install" -> {
                            install(call.argument<String>("path"))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("installer", e.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "celeaucloud/files")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "open" -> result.success(open(call.argument<String>("path")))
                        "saveToDownloads" -> saveToDownloads(
                            call.argument<String>("path"),
                            call.argument<String>("name"),
                            result
                        )
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("files", e.message, null)
                }
            }
    }

    /** A television: the app is then driven by a remote control. */
    private fun isTv(): Boolean {
        val modes = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        return modes.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    private fun install(path: String?) {
        val updates = File(cacheDir, "updates").canonicalFile
        val file = File(requireNotNull(path)).canonicalFile
        // Only the file the app just downloaded and verified.
        require(file.parentFile == updates && file.isFile) { "Unknown file" }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    private fun mimeType(name: String): String =
        MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"

    /** A file the app itself downloaded, inside [folder] of its cache. */
    private fun cached(path: String?, folder: File): File {
        val file = File(requireNotNull(path)).canonicalFile
        require(file.path.startsWith(folder.canonicalPath + File.separator) && file.isFile) {
            "Unknown file"
        }
        return file
    }

    /** False when no application can show this type of file. */
    private fun open(path: String?): Boolean {
        val file = cached(path, File(cacheDir, "open"))
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, mimeType(file.name))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    /** Public Downloads folder through MediaStore: no permission needed. */
    private fun saveToDownloads(path: String?, name: String?, result: MethodChannel.Result) {
        // Before Android 10 this needs a storage permission: not asked for.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(null)
            return
        }
        val source = cached(path, cacheDir)
        val displayName = requireNotNull(name)
        thread {
            try {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType(displayName))
                    put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = checkNotNull(
                    contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ) { "Android refused to create the file" }
                try {
                    checkNotNull(contentResolver.openOutputStream(uri)).use { output ->
                        source.inputStream().use { it.copyTo(output) }
                    }
                    values.clear()
                    values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                    contentResolver.update(uri, values, null, null)
                } catch (e: Exception) {
                    contentResolver.delete(uri, null, null)
                    throw e
                }
                runOnUiThread { result.success("Downloads/$displayName") }
            } catch (e: Exception) {
                runOnUiThread { result.error("files", e.message, null) }
            }
        }
    }
}

/** Own class so it never clashes with the providers of plugins. */
class UpdateFileProvider : FileProvider()
