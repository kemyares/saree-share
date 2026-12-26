package com.saree.share

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "com.saree.share/apk"
    private val pendingSharedFiles = mutableListOf<Map<String, Any>>()
    private val pendingLock = Any()
    private val shareExecutor = Executors.newSingleThreadExecutor()
    private var methodChannel: MethodChannel? = null
    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledApps" -> {
                        Thread {
                            try {
                                val apps = getInstalledUserApps()
                                runOnUiThread { result.success(apps) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("APK_ERROR", e.localizedMessage, null)
                                }
                            }
                        }.start()
                    }
                    "getSharedFiles" -> {
                        val copy = synchronized(pendingLock) {
                            val drained = pendingSharedFiles.toList()
                            pendingSharedFiles.clear()
                            drained
                        }
                        result.success(copy)
                    }
                    "startHotspot" -> startLocalHotspot(result)
                    "stopHotspot" -> {
                        hotspotReservation?.close()
                        hotspotReservation = null
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
        }

        // Cold start: Dart also checks once in initState, and getSharedFiles
        // drains the queue atomically, so notifying here cannot duplicate.
        handleShareIntent(intent)
    }

    @Suppress("DEPRECATION")
    private fun startLocalHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("UNSUPPORTED", "Requires Android 8.0+", null)
            return
        }
        try {
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            hotspotReservation?.close()
            wifiManager.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        super.onStarted(reservation)
                        hotspotReservation = reservation
                        val config = reservation.wifiConfiguration
                        val ssid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            reservation.softApConfiguration.ssid ?: config?.SSID ?: ""
                        } else {
                            config?.SSID ?: ""
                        }
                        val password = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            reservation.softApConfiguration.passphrase ?: config?.preSharedKey ?: ""
                        } else {
                            config?.preSharedKey ?: ""
                        }
                        runOnUiThread {
                            result.success(mapOf("ssid" to ssid, "password" to password))
                        }
                    }

                    override fun onFailed(reason: Int) {
                        super.onFailed(reason)
                        runOnUiThread {
                            result.error("HOTSPOT_FAILED", "Reason code: $reason", null)
                        }
                    }

                    override fun onStopped() {
                        super.onStopped()
                        hotspotReservation = null
                    }
                },
                Handler(Looper.getMainLooper())
            )
        } catch (e: Exception) {
            result.error("HOTSPOT_ERROR", e.localizedMessage, null)
        }
    }

    override fun onDestroy() {
        hotspotReservation?.close()
        hotspotReservation = null
        shareExecutor.shutdown()
        methodChannel = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    @Suppress("DEPRECATION")
    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> {
                val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                listOfNotNull(uri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list: ArrayList<Uri>? =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    } else {
                        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                    }
                list ?: emptyList()
            }
            else -> emptyList()
        }
        if (uris.isEmpty()) return

        // Copy off the main thread so sharing a large file cannot freeze
        // the UI or trigger an ANR, then notify Flutter on the main thread
        // so files shared while the app is already running appear at once.
        shareExecutor.execute {
            var addedAny = false
            for (uri in uris) {
                if (copyUriToCache(uri)) addedAny = true
            }
            if (addedAny) {
                runOnUiThread {
                    methodChannel?.invokeMethod("sharedFilesReady", null)
                }
            }
        }
    }

    private fun sanitizeSharedFileName(rawName: String?): String {
        val fallback = "shared_${System.currentTimeMillis()}"
        if (rawName.isNullOrBlank()) return fallback
        // Strip any path components (traversal) and unsafe characters.
        var name = rawName.substringAfterLast('/').substringAfterLast('\\')
        name = name.replace(Regex("[\\u0000-\\u001F\\u007F<>:\"|?*]"), "_").trim()
        name = name.trim('.', ' ')
        if (name.isBlank()) return fallback
        if (name.length > 180) {
            val dot = name.lastIndexOf('.')
            name = if (dot > 0 && name.length - dot <= 16) {
                name.substring(0, 180 - (name.length - dot)) + name.substring(dot)
            } else {
                name.substring(0, 180)
            }
        }
        return name
    }

    /** Reserves a unique cache file so duplicate names never overwrite. */
    private fun reserveUniqueCacheFile(fileName: String): File? {
        val dot = fileName.lastIndexOf('.')
        val base = if (dot > 0) fileName.substring(0, dot) else fileName
        val ext = if (dot > 0) fileName.substring(dot) else ""
        synchronized(pendingLock) {
            var candidate = File(cacheDir, fileName)
            var counter = 1
            while (!candidate.createNewFile()) {
                candidate = File(cacheDir, "$base ($counter)$ext")
                counter++
                if (counter > 1000) return null
            }
            return candidate
        }
    }

    private fun copyUriToCache(uri: Uri): Boolean {
        var outFile: File? = null
        return try {
            var rawName: String? = null
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (cursor.moveToFirst() && nameIndex >= 0) {
                    rawName = cursor.getString(nameIndex)
                }
            }
            val displayName = sanitizeSharedFileName(rawName)
            val reserved = reserveUniqueCacheFile(displayName) ?: return false
            outFile = reserved
            val input = contentResolver.openInputStream(uri)
            if (input == null) {
                reserved.delete()
                return false
            }
            input.use { stream ->
                FileOutputStream(reserved).use { output ->
                    stream.copyTo(output)
                }
            }
            synchronized(pendingLock) {
                pendingSharedFiles.add(
                    mapOf(
                        "name" to displayName,
                        "path" to reserved.absolutePath,
                        "sizeBytes" to reserved.length()
                    )
                )
            }
            true
        } catch (_: Exception) {
            outFile?.delete()
            false
        }
    }

    private fun drawableToPngBytes(drawable: Drawable): ByteArray? {
        return try {
            val size = 96
            val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
                Bitmap.createScaledBitmap(drawable.bitmap, size, size, true)
            } else {
                val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bmp)
                drawable.setBounds(0, 0, canvas.width, canvas.height)
                drawable.draw(canvas)
                bmp
            }
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 85, stream)
            stream.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun getInstalledUserApps(): List<Map<String, Any?>> {
        val pm = packageManager
        val packages = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
        } else {
            pm.getInstalledApplications(0)
        }

        val result = mutableListOf<Map<String, Any?>>()
        val seen = mutableSetOf<String>()

        for (appInfo in packages) {
            val pkg = appInfo.packageName ?: continue
            if (pkg == packageName || !seen.add(pkg)) continue

            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val isUpdatedSystem = (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
            val hasLaunchIntent = pm.getLaunchIntentForPackage(pkg) != null

            // Show all user apps, updated system apps, and launchable apps
            if (isSystem && !isUpdatedSystem && !hasLaunchIntent) continue

            val apkPath = appInfo.publicSourceDir ?: appInfo.sourceDir ?: continue
            val apkFile = File(apkPath)
            val sizeBytes = try {
                if (apkFile.exists()) apkFile.length() else 0L
            } catch (_: Exception) {
                0L
            }

            val label = try {
                pm.getApplicationLabel(appInfo).toString()
            } catch (_: Exception) {
                pkg
            }

            val iconBytes = try {
                drawableToPngBytes(pm.getApplicationIcon(appInfo))
            } catch (_: Exception) {
                null
            }

            result.add(
                mapOf(
                    "name" to label,
                    "packageName" to pkg,
                    "apkPath" to apkPath,
                    "sizeBytes" to sizeBytes,
                    "iconBytes" to iconBytes
                )
            )
        }

        return result.sortedBy { (it["name"] as String).lowercase() }
    }
}
