package cn.studyhub.study_alarm

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException

class StudyBackgroundSync : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var job: JobParameters? = null
    private var engine: FlutterEngine? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (activities != 0 || owner != null) return false
        owner = this
        job = params
        val loader = FlutterInjector.instance().flutterLoader()
        try {
            loader.startInitialization(applicationContext)
            loader.ensureInitializationCompleteAsync(applicationContext, null, main) {
                if (job !== params || activities != 0) return@ensureInitializationCompleteAsync
                try {
                    val active = FlutterEngine(applicationContext)
                    engine = active
                    val profile = (application as StudyProfileApplication).activeProfile
                    MethodChannel(active.dartExecutor.binaryMessenger, "study_alarm/background_sync")
                        .setMethodCallHandler { call, result ->
                            if (job !== params || activities != 0) {
                                result.error("BACKGROUND_SYNC", "Application is active", null)
                                return@setMethodCallHandler
                            }
                            when (call.method) {
                                "profile" -> result.success(profile)
                                "pending" -> result.success(readSnapshot(this, profile))
                                "publish" -> try {
                                    val data = call.argument<String>("data") ?: error("Missing snapshot")
                                    val reminders = call.argument<String>("reminders") ?: error("Missing reminders")
                                    writeSnapshot(this, profile, data)
                                    StudyReminderSchedule.save(this, reminders)
                                    result.success(null)
                                } catch (_: Exception) {
                                    result.error("BACKGROUND_SYNC", "Could not save background snapshot", null)
                                }
                                "finished" -> {
                                    result.success(null)
                                    main.post { if (job === params) stop(complete = true) }
                                }
                                else -> result.notImplemented()
                            }
                        }
                    active.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "studyBackgroundSync"),
                    )
                } catch (_: Exception) {
                    stop(complete = true)
                }
            }
            main.postDelayed({ if (job === params) stop(complete = true) }, 95_000)
        } catch (_: Exception) {
            stop(complete = false)
            return false
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (job === params) stop(complete = false)
        return false
    }

    override fun onDestroy() {
        stop(complete = false)
        super.onDestroy()
    }

    private fun stop(complete: Boolean) {
        val previous = job
        job = null
        if (owner === this) owner = null
        main.removeCallbacksAndMessages(null)
        engine?.destroy()
        engine = null
        if (complete && previous != null) jobFinished(previous, false)
    }

    companion object {
        private const val jobId = 27323
        private const val interval = 30 * 60 * 1000L
        private const val limit = 5 * 1024 * 1024
        private var activities = 0
        private var owner: StudyBackgroundSync? = null

        fun appOpened() {
            activities++
            owner?.stop(complete = true)
        }

        fun appClosed() {
            activities = maxOf(0, activities - 1)
        }

        fun schedule(context: Context, enabled: Boolean) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (!enabled) {
                scheduler.cancel(jobId)
            } else if (scheduler.getPendingJob(jobId) == null) {
                val plan = JobInfo.Builder(jobId, ComponentName(context, StudyBackgroundSync::class.java))
                    .setPeriodic(interval).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true).setRequiresBatteryNotLow(true).build()
                check(scheduler.schedule(plan) == JobScheduler.RESULT_SUCCESS)
            }
        }

        private fun snapshot(context: Context, profile: String): AtomicFile {
            require(profile.isEmpty() || Regex("^[0-9a-f]{24}$").matches(profile))
            return AtomicFile(File(context.filesDir, "study-background-${profile.ifEmpty { "default" }}.json"))
        }

        private fun readSnapshot(context: Context, profile: String): String? = try {
            val file = snapshot(context, profile)
            if (file.baseFile.length() > limit) null else file.readFully().toString(Charsets.UTF_8)
        } catch (_: FileNotFoundException) { null }
          catch (_: java.io.IOException) { null }

        fun takeSnapshot(context: Context, profile: String) = readSnapshot(context, profile).also {
            snapshot(context, profile).delete()
        }

        private fun writeSnapshot(context: Context, profile: String, data: String) {
            val bytes = data.toByteArray(Charsets.UTF_8)
            require(bytes.size <= limit)
            val file = snapshot(context, profile)
            val output = file.startWrite()
            try {
                output.write(bytes)
                file.finishWrite(output)
            } catch (error: Exception) {
                file.failWrite(output)
                throw error
            }
        }
    }
}
