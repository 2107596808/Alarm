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
import java.io.File
import kotlin.concurrent.thread

class UpdateFileProvider : FileProvider()

internal fun registerAppUpdate(activity: FlutterActivity, messenger: BinaryMessenger) {
    MethodChannel(messenger, "study_alarm/update").setMethodCallHandler { call, result ->
        when (call.method) {
            "version" -> {
                val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
                val arch = when (Build.SUPPORTED_ABIS.firstOrNull()) {
                    "arm64-v8a" -> "aarch64"
                    "armeabi-v7a" -> "armv7"
                    "x86_64" -> "x86_64"
                    "x86" -> "i686"
                    else -> "unknown"
                }
                result.success(mapOf("name" to info.versionName, "build" to info.buildCode, "arch" to arch))
            }
            "installApk" -> {
                val path = call.argument<String>("path")
                val build = call.argument<Number>("build")?.toLong()
                if (path == null || build == null) {
                    result.error("invalid_apk", "缺少更新包或版本信息。", null)
                } else {
                    thread(name = "verify-app-update") {
                        val apk = runCatching { checkedApk(activity, path, build) }
                        activity.runOnUiThread {
                            apk.fold(
                                onSuccess = { installApk(activity, it, result) },
                                onFailure = { result.error("invalid_apk", it.message, null) },
                            )
                        }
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
private fun checkedApk(activity: FlutterActivity, path: String, build: Long): File {
    val apk = File(path).canonicalFile
    val updates = File(activity.cacheDir, "study-alarm-updates").canonicalFile
    require(apk.name == "update.apk" && apk.parentFile?.parentFile == updates && apk.isFile) {
        "更新包不存在，请重新下载。"
    }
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
