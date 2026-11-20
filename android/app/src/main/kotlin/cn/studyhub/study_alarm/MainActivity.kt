package cn.studyhub.study_alarm

import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerAppUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/web_view")
            .setMethodCallHandler { call, result ->
                if (call.method == "copyVisibleWebView") {
                    copyVisibleWebView(result)
                } else {
                    result.notImplemented()
                }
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
