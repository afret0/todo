package com.afreto.todo

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var shareChannel: MethodChannel? = null
    private val pendingSharedImages = mutableListOf<Map<String, Any>>()
    private var dartReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        collectSharedImages(intent, notify = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        collectSharedImages(intent, notify = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "todo/share")
        shareChannel = channel
        channel.setMethodCallHandler { call, result ->
            if (call.method == "takePending") {
                dartReady = true
                val items = ArrayList(pendingSharedImages)
                pendingSharedImages.clear()
                result.success(items)
                return@setMethodCallHandler
            }
            result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "todo/update")
            .setMethodCallHandler { call, result ->
                if (call.method == "openUrl") {
                    val intent = Intent(
                        Intent.ACTION_VIEW,
                        Uri.parse(call.argument<String>("url")!!)
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                    result.success("ok")
                    return@setMethodCallHandler
                }
                if (call.method != "installApk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (!packageManager.canRequestPackageInstalls()) {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                    result.success("need_permission")
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")!!
                val uri = FileProvider.getUriForFile(
                    this, "$packageName.update_provider", File(path)
                )
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                startActivity(intent)
                result.success("ok")
            }
    }

    private fun collectSharedImages(intent: Intent?, notify: Boolean) {
        if (intent == null) return
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(
                IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
            )
            Intent.ACTION_SEND_MULTIPLE ->
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    ?: emptyList()
            else -> return
        }
        intent.removeExtra(Intent.EXTRA_STREAM)
        if (uris.isEmpty()) {
            Log.i("todo", "skip, 分享 intent 无图片 Uri, action: ${intent.action}")
            return
        }
        Thread {
            val items = uris.mapNotNull { readSharedImage(it) }
            runOnUiThread {
                if (items.isEmpty()) return@runOnUiThread
                pendingSharedImages.addAll(items)
                Log.i("todo", "done, 分享图片就绪, count: ${items.size}, " +
                    "notify: $notify, dartReady: $dartReady")
                if (notify || dartReady) shareChannel?.invokeMethod("pending", null)
            }
        }.start()
    }

    private fun readSharedImage(uri: Uri): Map<String, Any>? {
        val bytes = try {
            contentResolver.openInputStream(uri)?.use { it.readBytes() }
        } catch (err: Exception) {
            Log.e("todo", "fail, 读取分享图片失败, uri: $uri, err: $err")
            null
        }
        if (bytes == null || bytes.isEmpty()) {
            Log.i("todo", "skip, 分享图片字节流为空, uri: $uri")
            return null
        }
        return mapOf("name" to sharedImageName(uri), "bytes" to bytes)
    }

    private fun sharedImageName(uri: Uri): String {
        val display = try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        } catch (err: Exception) {
            Log.i("todo", "skip, 分享图片显示名查询失败改用时间戳名, uri: $uri, err: $err")
            null
        }
        if (!display.isNullOrBlank()) return display
        val mime = contentResolver.getType(uri) ?: "image/jpeg"
        var ext = mime.substringAfter('/', "jpeg")
        if (ext == "jpeg") ext = "jpg"
        return "分享图片-${System.currentTimeMillis()}.$ext"
    }
}
