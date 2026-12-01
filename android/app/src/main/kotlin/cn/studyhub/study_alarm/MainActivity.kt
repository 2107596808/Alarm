package cn.studyhub.study_alarm

import android.Manifest
import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.Settings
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
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val microphoneRequestCode = 27318
    private var microphoneResult: MethodChannel.Result? = null
    private val notificationRequestCode = 27322
    private var notificationResult: MethodChannel.Result? = null
    private val documentRequestCode = 27319
    private val backupInputLimit = 32 * 1024 * 1024
    private var pendingDocument: DocumentRequest? = null
    @Volatile private var pickedDocuments = emptyMap<String, Uri>()
    private var remindersChannel: MethodChannel? = null
    private var openTimetable = false

    private class DocumentRequest(
        val result: MethodChannel.Result,
        val cancelled: Any?,
        val io: (List<Uri>) -> Any,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        StudyBackgroundSync.appOpened()
        openTimetable = intent?.action == StudyReminderSchedule.timetableAction
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == StudyReminderSchedule.timetableAction) {
            openTimetable = true
            remindersChannel?.invokeMethod("openTimetable", null)
        }
    }

    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerAppUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
        registerQuestionMedia(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/background_sync")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "schedule" -> {
                            StudyBackgroundSync.schedule(this, call.arguments == true)
                            result.success(null)
                        }
                        "take" -> result.success(StudyBackgroundSync.takeSnapshot(this, (application as StudyProfileApplication).activeProfile))
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("BACKGROUND_SYNC", "Cannot read or schedule background synchronization", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/profiles")
            .setMethodCallHandler { call, result ->
                val profiles = application as StudyProfileApplication
                when (call.method) {
                    "current" -> result.success(mapOf("id" to profiles.activeProfile, "available" to (Build.VERSION.SDK_INT >= 28)))
                    "select" -> {
                        val id = call.arguments as? String
                        if (id != null && profiles.selectProfile(id)) result.success(null)
                        else result.error("PROFILE", "Could not select the study profile", null)
                    }
                    "quit" -> {
                        StudyBackgroundSync.schedule(this, false)
                        CookieManager.getInstance().flush()
                        StudyReminderSchedule.save(this, """{"events":[],"summary":"重新打开学习台，加载当前档案。"}""")
                        result.success(null)
                        finishAndRemoveTask()
                        Handler(Looper.getMainLooper()).postDelayed({ android.os.Process.killProcess(android.os.Process.myPid()) }, 300)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/reminders")
            .also { remindersChannel = it }
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> try {
                        StudyReminderSchedule.save(this, call.arguments as String)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("REMINDERS", "Cannot save notification schedule", null)
                    }
                    "requestPermission" -> {
                        if (notificationResult != null) result.success(false)
                        else if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                            result.success(StudyReminderSchedule.allowed(this))
                        } else {
                            notificationResult = result
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), notificationRequestCode)
                        }
                    }
                    "takeTimetableLaunch" -> {
                        result.success(openTimetable)
                        openTimetable = false
                    }
                    "exactAlarmAllowed" -> result.success(StudyReminderSchedule.exactAllowed(this))
                    "openExactAlarmSettings" -> try {
                        if (Build.VERSION.SDK_INT >= 31 && !StudyReminderSchedule.exactAllowed(this)) {
                            startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName")))
                        }
                        result.success(null)
                    } catch (_: ActivityNotFoundException) {
                        result.error("REMINDERS", "Alarm permission settings unavailable", null)
                    }
                    "pinWidget" -> {
                        val widgets = AppWidgetManager.getInstance(this)
                        val provider = when (call.arguments) {
                            "today" -> StudyWidget::class.java
                            "next" -> NextClassWidget::class.java
                            else -> null
                        }
                        val pinned = if (provider != null && Build.VERSION.SDK_INT >= 26 && widgets.isRequestPinAppWidgetSupported) {
                            val preview = Bundle().apply {
                                putParcelable(AppWidgetManager.EXTRA_APPWIDGET_PREVIEW, TimetableWidgets.preview(
                                    this@MainActivity, provider == NextClassWidget::class.java,
                                ))
                            }
                            try {
                                widgets.requestPinAppWidget(ComponentName(this, provider), preview, null)
                            } catch (_: IllegalStateException) { false }
                        } else { false }
                        result.success(pinned)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/assignment_export")
            .setMethodCallHandler { call, result ->
                if (call.method == "save") {
                    chooseFileDestination(call.argument<String>("path"), "zip", "application/zip", "study-assignment-", result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "study_alarm/backup_file")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> chooseFileDestination(
                        call.argument<String>("path"), "json", "application/json", "study-backup-", result,
                    )
                    "saveCalendar" -> chooseFileDestination(
                        call.argument<String>("path"), "ics", "text/calendar", "study-backup-", result,
                    )
                    "open" -> chooseBackupSources(
                        call.argument<Boolean>("multiple") == true,
                        call.argument<List<String>>("mimeTypes").orEmpty(),
                        result,
                    )
                    "read" -> readBackupSource(call.argument<String>("document"), call.argument<Int>("limit"), result)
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

    private fun chooseFileDestination(
        path: String?,
        extension: String,
        mime: String,
        directoryPrefix: String,
        result: MethodChannel.Result,
    ) {
        val file = try {
            path?.let { File(it).canonicalFile }
        } catch (_: IOException) {
            null
        }
        val parent = file?.parentFile
        if (file == null || !file.isFile || file.extension != extension ||
            parent == null || parent.parentFile != cacheDir.canonicalFile ||
            !parent.name.startsWith(directoryPrefix)) {
            result.error("DOCUMENT", "Missing export file", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, file.name)
        }
        chooseDocument(intent, result, cancelled = false) { uris ->
            val output = contentResolver.openOutputStream(uris.single(), "w") ?: throw IOException()
            output.use { stream -> file.inputStream().use { input -> input.copyTo(stream) } }
            true
        }
    }

    private fun chooseBackupSources(multiple: Boolean, mimeTypes: List<String>, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            if (mimeTypes.isNotEmpty()) putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        }
        chooseDocument(intent, result, cancelled = null) { uris ->
            val picked = if (multiple) uris else uris.take(1)
            if (picked.size > 128 || picked.any { it.scheme != "content" }) throw IOException()
            val grants = picked.associateBy { UUID.randomUUID().toString() }
            val rows = grants.entries.mapIndexed { index, (key, uri) ->
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                }
                mapOf("document" to key, "name" to (name?.takeIf { it.isNotBlank() } ?: "文件 ${index + 1}"))
            }
            pickedDocuments = grants
            rows
        }
    }

    private fun readBackupSource(document: String?, limit: Int?, result: MethodChannel.Result) {
        val uri = document?.let { pickedDocuments[it] }
        if (uri == null || limit == null || limit !in 1..backupInputLimit) {
            result.error("DOCUMENT", "Missing or invalid selected document", null)
            return
        }
        Thread {
            var tooLarge = false
            val bytes = try {
                val input = contentResolver.openInputStream(uri) ?: throw IOException()
                input.use {
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = it.read(buffer, 0, minOf(buffer.size, limit - output.size() + 1))
                        if (count <= 0) break
                        if (count > limit - output.size()) {
                            tooLarge = true
                            break
                        }
                        output.write(buffer, 0, count)
                    }
                    if (tooLarge) null else output.toByteArray()
                }
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            }
            runOnUiThread {
                when {
                    tooLarge -> result.error("FILE_LIMIT", "Selected file exceeds the limit", null)
                    bytes == null -> result.error("DOCUMENT", "Could not read selected file", null)
                    else -> result.success(bytes)
                }
            }
        }.start()
    }

    private fun chooseDocument(
        intent: Intent,
        result: MethodChannel.Result,
        cancelled: Any?,
        io: (List<Uri>) -> Any,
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
        val clip = data?.clipData
        val uris = if (clip != null) {
            (0 until minOf(clip.itemCount, 129)).mapNotNull { clip.getItemAt(it).uri }.distinct()
        } else {
            listOfNotNull(data?.data)
        }
        if (resultCode != Activity.RESULT_OK || uris.isEmpty()) {
            pendingDocument = null
            request.result.success(request.cancelled)
            return
        }
        Thread {
            val value = try {
                request.io(uris)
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
        if (requestCode == notificationRequestCode) {
            notificationResult?.success(StudyReminderSchedule.allowed(this))
            notificationResult = null
            return
        }
        if (requestCode != microphoneRequestCode) return
        val result = microphoneResult
        microphoneResult = null
        result?.success(
            permissions.singleOrNull() == Manifest.permission.RECORD_AUDIO &&
                grantResults.singleOrNull() == PackageManager.PERMISSION_GRANTED,
        )
    }

    override fun onDestroy() {
        StudyBackgroundSync.appClosed()
        remindersChannel = null
        notificationResult?.success(false)
        notificationResult = null
        microphoneResult?.success(false)
        microphoneResult = null
        pendingDocument?.let { it.result.success(it.cancelled) }
        pendingDocument = null
        pickedDocuments = emptyMap()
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
