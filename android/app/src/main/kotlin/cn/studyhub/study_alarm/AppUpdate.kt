package cn.studyhub.study_alarm

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import kotlin.concurrent.thread

class UpdateFileProvider : FileProvider()

internal fun registerAppUpdate(activity: FlutterActivity, messenger: BinaryMessenger) {
    val context = activity.applicationContext
    val downloads = AndroidUpdateDownload(context)
    fun installed() = context.packageManager.getPackageInfo(context.packageName, 0)
    thread(name = "cleanup-app-update") {
        runCatching { downloads.clearInstalled(installed().buildCode) }
    }
    val channel = MethodChannel(
        messenger,
        "study_alarm/update",
        StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue(),
    )
    channel.setMethodCallHandler { call, result ->
        when (call.method) {
            "version" -> {
                val info = installed()
                val arch = when (Build.SUPPORTED_ABIS.firstOrNull()) {
                    "arm64-v8a" -> "aarch64"
                    "armeabi-v7a" -> "armv7"
                    "x86_64" -> "x86_64"
                    "x86" -> "i686"
                    else -> "unknown"
                }
                result.success(mapOf("name" to info.versionName, "build" to info.buildCode, "arch" to arch))
            }
            "androidUpdateStatus", "downloadAndroidUpdate" -> {
                runCatching {
                    val build = installed().buildCode
                    if (call.method == "androidUpdateStatus") downloads.status(build)
                    else downloads.start(call.arguments<String>() ?: "", build)
                }.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("update_download", "无法读取或启动安卓更新下载。", null) },
                )
            }
            "installApk" -> {
                val build = call.argument<Number>("build")?.toLong()
                if (build == null || build <= installed().buildCode) {
                    result.error("invalid_apk", "缺少更新包或版本信息。", null)
                } else {
                    val prepared = runCatching {
                        val apk = downloads.prepare(build)
                        try {
                            checkedApk(activity, apk, build)
                        } catch (error: IllegalArgumentException) {
                            apk.delete()
                            throw error
                        }
                    }
                    activity.runOnUiThread {
                        prepared.fold(
                            onSuccess = { installApk(activity, it, result) },
                            onFailure = { result.error("invalid_apk", it.message, null) },
                        )
                    }
                }
            }
            else -> result.notImplemented()
        }
    }
}

@Suppress("DEPRECATION")
private val PackageInfo.buildCode: Long
    get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) longVersionCode else versionCode.toLong()

@Suppress("DEPRECATION")
private fun checkedApk(activity: FlutterActivity, apk: File, build: Long): File {
    val manager = activity.packageManager
    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        PackageManager.GET_SIGNATURES
    }
    val installed = manager.getPackageInfo(activity.packageName, flags)
    val incoming = manager.getPackageArchiveInfo(apk.path, flags)
    require(incoming != null && incoming.packageName == installed.packageName &&
        incoming.buildCode == build && build > installed.buildCode) {
        "更新包的应用标识或版本与清单不符。"
    }
    fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
    } else {
        info.signatures?.toSet().orEmpty()
    }
    val expected = signers(installed)
    require(expected.isNotEmpty() && signers(incoming) == expected) {
        "更新包签名与当前应用不一致。"
    }
    return apk
}

private fun installApk(activity: FlutterActivity, apk: File, result: MethodChannel.Result) {
    try {
        if (!activity.hasWindowFocus()) {
            result.error("installer_unavailable", "更新包已保留，返回学习台后可继续安装。", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.fromParts("package", activity.packageName, null)))
            result.success(false)
            return
        }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(intent)
        result.success(true)
    } catch (_: Exception) {
        result.error("installer_unavailable", "无法打开系统安装器。", null)
    }
}
