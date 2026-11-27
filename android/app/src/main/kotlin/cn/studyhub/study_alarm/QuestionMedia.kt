package cn.studyhub.study_alarm

import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import kotlin.math.roundToInt

private const val outputRate = 16000

internal fun registerQuestionMedia(activity: MainActivity, messenger: BinaryMessenger) {
    val jobs = mutableMapOf<String, AtomicBoolean>()
    MethodChannel(messenger, "study_alarm/question_media").setMethodCallHandler { call, result ->
        val id = call.argument<String>("id")
        if (call.method == "cancel") {
            jobs[id]?.set(true)
            result.success(null)
            return@setMethodCallHandler
        }
        if (call.method != "decode") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        val path = call.argument<String>("path")
        val directory = call.argument<String>("directory")
        val audio = call.argument<Boolean>("audio") == true
        val frames = call.argument<Boolean>("frames") == true
        val durationMs = call.argument<Number>("durationMs")?.toLong()
        if (id == null || path == null || directory == null || jobs.containsKey(id)) {
            result.error("ARGUMENT", "Invalid local media job", null)
            return@setMethodCallHandler
        }
        val stop = AtomicBoolean(false)
        jobs[id] = stop
        thread(name = "question-media") {
            val data = try {
                val target = File(directory)
                val hasAudio = audio && runCatching {
                    decodeAudio(path, File(target, "audio.pcm"), stop)
                }.getOrDefault(false)
                val times = if (frames && !stop.get()) {
                    runCatching { decodeFrames(path, target, durationMs, stop) }.getOrDefault(emptyList())
                } else {
                    emptyList()
                }
                mapOf("audio" to hasAudio, "times" to times)
            } finally {
                activity.runOnUiThread { jobs.remove(id) }
            }
            activity.runOnUiThread { result.success(data) }
        }
    }
}

private fun decodeAudio(path: String, output: File, stop: AtomicBoolean): Boolean {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: return false
        extractor.selectTrack(track)
        val format = extractor.getTrackFormat(track)
        val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        try {
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var feeding = true
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var phase = 0
            var sum = 0
            var count = 0
            var total = 0
            var lastRead = System.nanoTime()
            output.outputStream().buffered().use { pcm ->
                while (!stop.get() && System.nanoTime() - lastRead < 5_000_000_000L) {
                    if (feeding) {
                        val index = codec.dequeueInputBuffer(10_000)
                        if (index >= 0) {
                            val buffer = codec.getInputBuffer(index) ?: return false
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0) {
                                codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                feeding = false
                            } else {
                                if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED != 0) return false
                                codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                    val index = codec.dequeueOutputBuffer(info, 10_000)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val current = codec.outputFormat
                        rate = current.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = current.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if (current.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            current.getInteger(MediaFormat.KEY_PCM_ENCODING) != AudioFormat.ENCODING_PCM_16BIT) return false
                        if (rate !in 4000..192000 || channels !in 1..16) return false
                        phase = 0
                        sum = 0
                        count = 0
                    }
                    if (index < 0) continue
                    lastRead = System.nanoTime()
                    if (info.size > 0) {
                        val buffer = codec.getOutputBuffer(index) ?: return false
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        val samples = buffer.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                        while (samples.remaining() >= channels) {
                            var mixed = 0
                            repeat(channels) { mixed += samples.get() }
                            sum += mixed / channels
                            count++
                            phase += outputRate
                            if (phase < rate) continue
                            val value = sum / count
                            while (phase >= rate) {
                                pcm.write(value and 255)
                                pcm.write((value ushr 8) and 255)
                                phase -= rate
                                if (++total > outputRate * 1200) return false
                            }
                            sum = 0
                            count = 0
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return total > 0
                }
            }
            return false
        } finally {
            codec.release()
        }
    } finally {
        extractor.release()
    }
}

private fun decodeFrames(path: String, directory: File, durationHint: Long?, stop: AtomicBoolean): List<Long> {
    val reader = MediaMetadataRetriever()
    try {
        reader.setDataSource(path)
        if (reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") return emptyList()
        val duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            ?.takeIf { it > 0 } ?: durationHint ?: 0L
        val times = if (duration < 3000) listOf(duration / 2) else listOf(0.08, 0.36, 0.64, 0.92).map {
            (duration * it).toLong()
        }
        val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: return emptyList()
        val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: return emptyList()
        if (width <= 0 || height <= 0 || width.toLong() * height > 16_000_000) return emptyList()
        val scale = minOf(1.0, 1280.0 / maxOf(width, height))
        val scaledWidth = maxOf(1, (width * scale).roundToInt())
        val scaledHeight = maxOf(1, (height * scale).roundToInt())
        val captured = mutableListOf<Long>()
        for (time in times) {
            if (stop.get()) break
            val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                reader.getScaledFrameAtTime(time * 1000, MediaMetadataRetriever.OPTION_CLOSEST, scaledWidth, scaledHeight)
            } else {
                reader.getFrameAtTime(time * 1000, MediaMetadataRetriever.OPTION_CLOSEST)
            } ?: continue
            try {
                val fitted = minOf(1f, 1280f / maxOf(bitmap.width, bitmap.height))
                val image = if (fitted == 1f) bitmap else Bitmap.createBitmap(
                    bitmap, 0, 0, bitmap.width, bitmap.height,
                    Matrix().apply { setScale(fitted, fitted) }, true,
                )
                try {
                    val saved = File(directory, "frame-${captured.size}.jpg").outputStream().use {
                        image.compress(Bitmap.CompressFormat.JPEG, 87, it)
                    }
                    if (saved) captured.add(time)
                } finally {
                    if (image !== bitmap) image.recycle()
                }
            } finally {
                bitmap.recycle()
            }
        }
        return captured
    } finally {
        reader.release()
    }
}
