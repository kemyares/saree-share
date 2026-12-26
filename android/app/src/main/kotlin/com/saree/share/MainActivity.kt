package com.saree.share

import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "com.saree.share/apk"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledApps" -> {
                        try {
                            val apps = getInstalledUserApps()
                            result.success(apps)
                        } catch (e: Exception) {
                            result.error("APK_ERROR", e.localizedMessage, null)
                        }
                    }
                    else -> result.notImplemented()
                }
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

    private fun getInstalledUserApps(): List<Map<String, Any?>> {
        val pm = packageManager
        val packages = pm.getInstalledApplications(PackageManager.GET_META_DATA)
        val result = mutableListOf<Map<String, Any?>>()

        for (appInfo in packages) {
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            if (isSystem) continue

            val apkPath = appInfo.sourceDir ?: continue
            val apkFile = File(apkPath)
            if (!apkFile.exists()) continue

            val label = pm.getApplicationLabel(appInfo).toString()
            val iconBytes = try {
                drawableToPngBytes(pm.getApplicationIcon(appInfo))
            } catch (_: Exception) {
                null
            }

            result.add(
                mapOf(
                    "name" to label,
                    "packageName" to appInfo.packageName,
                    "apkPath" to apkPath,
                    "sizeBytes" to apkFile.length(),
                    "iconBytes" to iconBytes
                )
            )
        }

        return result.sortedBy { (it["name"] as String).lowercase() }
    }
}
