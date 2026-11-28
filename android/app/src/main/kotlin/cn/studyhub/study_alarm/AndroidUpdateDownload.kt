package cn.studyhub.study_alarm

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

private const val UPDATE_DIRECTORY = "study-alarm-updates"
private const val METADATA = "metadata"
private const val DOWNLOAD_ID = "downloadId"

internal class AndroidUpdateDownload(private val context: Context) {
    private val manager = context.getSystemService(DownloadManager::class.java)
    private val store = context.getSharedPreferences(UPDATE_DIRECTORY, Context.MODE_PRIVATE)

    fun clearInstalled(build: Long) = synchronized(lock) {
        pending()?.takeIf { it.build <= build }?.let(::clear)
    }

    fun status(build: Long): Map<String, Any>? = synchronized(lock) {
        clearInstalled(build)
        pending()?.let(::snapshot)
    }

    @Suppress("DEPRECATION")
    fun start(metadata: String, installed: Long): Map<String, Any> = synchronized(lock) {
        val next = Artifact(metadata)
        require(next.build > installed) { "更新包版本必须高于当前版本。" }
        pending()?.let { previous ->
            if (previous.key == next.key) {
                val state = snapshot(previous)
                if (state["phase"] != "failed") return state
            }
            clear(previous)
        }
        check(store.edit().putString(METADATA, metadata).commit()) { "无法保存更新下载任务。" }
        val request = DownloadManager.Request(next.url)
            .setTitle(next.title)
            .setMimeType("application/octet-stream")
            .setDestinationInExternalFilesDir(context, Environment.DIRECTORY_DOWNLOADS, "${next.key}.part")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setVisibleInDownloadsUi(false)
        val id = manager.enqueue(request)
        check(id >= 0) { "无法启动系统下载。" }
        store.edit().putLong(DOWNLOAD_ID, id).commit()
        snapshot(next)
    }

    fun prepare(build: Long): File = synchronized(lock) {
        val artifact = pending()
        require(artifact != null && artifact.build == build) { "更新包不存在，请重新下载。" }
        val target = verified(artifact)
        val cached = target.isFile
        if (cached && matchesArtifact(target, artifact)) return target
        if (cached) check(target.delete()) { "无法移除损坏的更新包。" }
        val job = job(artifact)
        require(job?.status == DownloadManager.STATUS_SUCCESSFUL) {
            if (cached) "更新包大小或 SHA-256 校验失败，请重新下载。"
            else "更新包尚未下载完成。"
        }
        val staging = File(target.parentFile, "verify.part")
        val digest = MessageDigest.getInstance("SHA-256")
        target.parentFile?.mkdirs()
        try {
            var received = 0L
            ParcelFileDescriptor.AutoCloseInputStream(manager.openDownloadedFile(job.id)).use { input ->
                staging.outputStream().buffered().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        received += count
                        if (received > artifact.size) break
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                    }
                }
            }
            if (received != artifact.size || !digest.digest().contentEquals(artifact.digest)) {
                manager.remove(job.id)
                throw IllegalStateException("更新包大小或 SHA-256 校验失败，请重新下载。")
            }
            check(staging.renameTo(target)) { "无法保存已校验的更新包。" }
            manager.remove(job.id)
            target
        } finally {
            staging.delete()
        }
    }

    private fun pending() = store.getString(METADATA, null)?.let(::Artifact)

    private fun verified(artifact: Artifact) =
        File(context.filesDir, "$UPDATE_DIRECTORY/${artifact.key}/update.apk")

    private fun matchesArtifact(file: File, artifact: Artifact): Boolean {
        if (file.length() != artifact.size) return false
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().contentEquals(artifact.digest)
    }

    private fun clear(artifact: Artifact) {
        job(artifact)?.let { manager.remove(it.id) }
        val target = verified(artifact)
        target.delete()
        File(target.parentFile, "verify.part").delete()
        target.parentFile?.delete()
        store.edit().clear().commit()
    }

    private fun snapshot(artifact: Artifact): Map<String, Any> {
        val target = verified(artifact)
        val download = job(artifact)
        val phase = when {
            target.isFile && target.length() == artifact.size -> "ready"
            download == null -> "failed"
            download.received > artifact.size || download.total > 0 && download.total != artifact.size -> {
                manager.remove(download.id)
                "failed"
            }
            download.status == DownloadManager.STATUS_SUCCESSFUL -> "ready"
            download.status == DownloadManager.STATUS_PAUSED -> "paused"
            download.status == DownloadManager.STATUS_PENDING -> "queued"
            download.status == DownloadManager.STATUS_RUNNING -> "active"
            else -> "failed"
        }
        return mapOf(
            "metadata" to artifact.metadata,
            "phase" to phase,
            "received" to if (phase == "ready") artifact.size else download?.received ?: 0L,
        )
    }

    private fun job(artifact: Artifact): Job? {
        val id = store.getLong(DOWNLOAD_ID, -1)
        val query = DownloadManager.Query()
        if (id >= 0) query.setFilterById(id)
        manager.query(query)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (id < 0) {
                    val title = cursor.getString(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_TITLE))
                    val url = cursor.getString(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_URI))
                    if (title != artifact.title || url != artifact.url.toString()) continue
                }
                return Job(
                    cursor.getLong(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_ID)),
                    cursor.getInt(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)),
                    cursor.getLong(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                    cursor.getLong(cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                )
            }
        }
        return null
    }

    private data class Job(val id: Long, val status: Int, val received: Long, val total: Long)

    private class Artifact(val metadata: String) {
        private val fields = JSONObject(metadata)
        val build = fields.getLong("build")
        val size = fields.getLong("size")
        val url = Uri.parse(fields.getString("url"))
        private val hash = fields.getString("sha256")
        val key = "$build-$hash"
        val title = "学习台 ${fields.getString("version")} 更新 ($build)"

        init {
            require(build > 0 && size > 0 && hash.matches(Regex("[a-f0-9]{64}")) &&
                url.scheme == "https" && !url.host.isNullOrEmpty() && url.userInfo == null) {
                "更新包信息无效。"
            }
        }

        val digest: ByteArray
            get() = hash.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    }

    private companion object {
        val lock = Any()
    }
}
