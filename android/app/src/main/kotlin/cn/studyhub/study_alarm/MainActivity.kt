package cn.studyhub.study_alarm

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebView
import androidx.webkit.CookieManagerCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
    private val microphoneRequestCode = 27318
    private var microphoneResult: MethodChannel.Result? = null
    private val documentRequestCode = 27319
    private var pendingDocument: DocumentRequest? = null
    private val aiConfigLimit = 64 * 1024

    private class DocumentRequest(
        val result: MethodChannel.Result,
        val cancelled: Any?,
        val io: (Uri) -> Any,
    )

    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerAppUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
        registerQuestionMedia(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/assignment_export")
            .setMethodCallHandler { call, result ->
                if (call.method == "save") {
                    chooseAssignmentDestination(call.argument<String>("path"), result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/ai_config")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> chooseAiConfig(result)
                    "save" -> chooseAiConfigDestination(call.arguments as? ByteArray, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/web_view")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "copyVisibleWebView" -> copyVisibleWebView(result)
                    "requestMicrophonePermission" -> requestMicrophonePermission(result)
                    "readCookies" -> {
                        val url = call.argument<String>("url")
                        if (url == null) {
                            result.error("ARGUMENT", "Missing cookie URL", null)
                        } else {
                            result.success(cookieHeaders(url))
                        }
                    }
                    "writeCookie" -> {
                        val url = call.argument<String>("url")
                        val header = call.argument<String>("header")
                        if (url == null || header == null) {
                            result.error("ARGUMENT", "Missing cookie URL or header", null)
                        } else {
                            val manager = CookieManager.getInstance()
                            manager.setCookie(url, header) { accepted ->
                                if (accepted) manager.flush()
                                result.success(accepted)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun chooseAssignmentDestination(path: String?, result: MethodChannel.Result) {
        val file = try {
            path?.let { File(it).canonicalFile }
        } catch (_: IOException) {
            null
        }
        if (file == null || !file.isFile || file.extension != "zip" ||
            file.parentFile?.parentFile != cacheDir.canonicalFile) {
            result.error("ASSIGNMENT", "Missing assignment archive", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/zip"
            putExtra(Intent.EXTRA_TITLE, file.name)
        }
        chooseDocument(intent, result, cancelled = false) { uri ->
            val output = contentResolver.openOutputStream(uri, "w") ?: throw IOException()
            output.use { stream -> file.inputStream().use { input -> input.copyTo(stream) } }
            true
        }
    }

    private fun chooseAiConfig(result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/json", "text/plain", "application/octet-stream"),
            )
        }
        chooseDocument(intent, result, cancelled = null) { uri ->
            val input = contentResolver.openInputStream(uri) ?: throw IOException()
            val bytes = ByteArray(aiConfigLimit + 1)
            var length = 0
            input.use {
                while (length < bytes.size) {
                    val read = it.read(bytes, length, bytes.size - length)
                    if (read <= 0) break
                    length += read
                }
            }
            bytes.copyOf(length)
        }
    }

    private fun chooseAiConfigDestination(bytes: ByteArray?, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty() || bytes.size > aiConfigLimit) {
            result.error("AI_CONFIG", "Invalid AI configuration file size", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, "StudyAlarm-AI.json")
        }
        chooseDocument(intent, result, cancelled = false) { uri ->
            val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
            output.use { it.write(bytes) }
            true
        }
    }

    private fun chooseDocument(
        intent: Intent,
        result: MethodChannel.Result,
        cancelled: Any?,
        io: (Uri) -> Any,
    ) {
        if (pendingDocument != null || isFinishing || isDestroyed) {
            result.success(cancelled)
            return
        }
        pendingDocument = DocumentRequest(result, cancelled, io)
        try {
            startActivityForResult(intent, documentRequestCode)
        } catch (_: ActivityNotFoundException) {
            pendingDocument = null
            result.error("DOCUMENT", "No document picker available", null)
        } catch (_: SecurityException) {
            pendingDocument = null
            result.error("DOCUMENT", "Could not open document picker", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != documentRequestCode) return
        val request = pendingDocument ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pendingDocument = null
            request.result.success(request.cancelled)
            return
        }
        Thread {
            val value = try {
                request.io(uri)
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            }
            runOnUiThread {
                if (pendingDocument !== request) return@runOnUiThread
                pendingDocument = null
                if (value != null) {
                    request.result.success(value)
                } else {
                    request.result.error("DOCUMENT", "Could not read or write document", null)
                }
            }
        }.start()
    }

    private fun requestMicrophonePermission(result: MethodChannel.Result) {
        val permission = Manifest.permission.RECORD_AUDIO
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (microphoneResult != null || isFinishing || isDestroyed) {
            result.success(false)
            return
        }
        microphoneResult = result
        requestPermissions(arrayOf(permission), microphoneRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != microphoneRequestCode) return
        val result = microphoneResult
        microphoneResult = null
        result?.success(
            permissions.singleOrNull() == Manifest.permission.RECORD_AUDIO &&
                grantResults.singleOrNull() == PackageManager.PERMISSION_GRANTED,
        )
    }

    override fun onDestroy() {
        microphoneResult?.success(false)
        microphoneResult = null
        pendingDocument?.let { it.result.success(it.cancelled) }
        pendingDocument = null
        super.onDestroy()
    }

    private fun cookieHeaders(url: String): List<String> {
        val manager = CookieManager.getInstance()
        return if (WebViewFeature.isFeatureSupported(WebViewFeature.GET_COOKIE_INFO)) {
            CookieManagerCompat.getCookieInfo(manager, url)
        } else {
            manager.getCookie(url)?.split(';')?.map { it.trim() }.orEmpty()
        }
    }

    private fun visibleWebView(view: View): WebView? {
        if (!view.isShown || view.width == 0 || view.height == 0) return null
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (index in view.childCount - 1 downTo 0) {
                visibleWebView(view.getChildAt(index))?.let { return it }
            }
        }
        return null
    }

    private fun copyVisibleWebView(result: MethodChannel.Result) {
        val decor = window.decorView
        val webView = visibleWebView(decor)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || webView == null) {
            result.success(null)
            return
        }
        webView.postVisualStateCallback(0L, object : WebView.VisualStateCallback() {
            override fun onComplete(requestId: Long) {
                webView.postOnAnimation { copyWebViewPixels(decor, webView, result) }
            }
        })
    }

    private fun copyWebViewPixels(decor: View, webView: WebView, result: MethodChannel.Result) {
        val point = IntArray(2)
        webView.getLocationInWindow(point)
        val bounds = Rect(
            point[0], point[1],
            point[0] + webView.width, point[1] + webView.height,
        )
        if (!bounds.intersect(0, 0, decor.width, decor.height)) {
            result.success(null)
            return
        }
        val bitmap = Bitmap.createBitmap(bounds.width(), bounds.height(), Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(window, bounds, bitmap, { code ->
                val bytes = if (code == PixelCopy.SUCCESS) {
                    ByteArrayOutputStream().use { output ->
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                        output.toByteArray()
                    }
                } else {
                    null
                }
                bitmap.recycle()
                result.success(bytes)
            }, Handler(Looper.getMainLooper()))
        } catch (_: IllegalArgumentException) {
            bitmap.recycle()
            result.success(null)
        }
    }
}
