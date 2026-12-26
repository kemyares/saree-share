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

class MainActivity : FlutterActivity() {
    private val channelName = "com.saree.share/apk"
    private var pendingSharedFiles = mutableListOf<Map<String, Any>>()
    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handleShareIntent(intent)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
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
                        val copy = pendingSharedFiles.toList()
                        pendingSharedFiles.clear()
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
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                uri?.let { copyUriToCache(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                uris?.forEach { copyUriToCache(it) }
            }
        }
    }

    private fun copyUriToCache(uri: Uri) {
        try {
            var fileName = "shared_${System.currentTimeMillis()}"
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (cursor.moveToFirst() && nameIndex >= 0) {
                    fileName = cursor.getString(nameIndex) ?: fileName
                }
            }
            val outFile = File(cacheDir, fileName)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            if (outFile.exists()) {
                pendingSharedFiles.add(
                    mapOf(
                        "name" to fileName,
                        "path" to outFile.absolutePath,
                        "sizeBytes" to outFile.length()
                    )
                )
            }
        } catch (_: Exception) {}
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
