package cn.studyhub.study_alarm

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Rect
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

class MainActivity : FlutterActivity() {
    private val microphoneRequestCode = 27318
    private var microphoneResult: MethodChannel.Result? = null

    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerAppUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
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
