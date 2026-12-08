package cn.studyhub.study_alarm

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

internal object StudyReminderSchedule {
    const val timetableAction = "cn.studyhub.study_alarm.OPEN_TIMETABLE"
    private fun prefs(context: Context) = context.getSharedPreferences("study-reminders", Context.MODE_PRIVATE)
    private fun profile(context: Context) = (context.applicationContext as StudyProfileApplication).activeProfile

    fun allowed(context: Context): Boolean =
        (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
            context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    private fun alarm(context: Context, id: Int) = PendingIntent.getBroadcast(
        context, id, Intent(context, StudyReminderReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun openApp(context: Context, timetable: Boolean = false) = PendingIntent.getActivity(
        context, 27321, Intent(context, MainActivity::class.java).apply {
            if (timetable) action = timetableAction
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        },
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun save(context: Context, payload: String) {
        require(payload.length <= 800000)
        val snapshot = JSONObject(payload)
        require(snapshot.getJSONArray("events").length() <= 1150)
        snapshot.put("profile", profile(context))
        prefs(context).edit().putString("plan", snapshot.toString()).apply()
        reschedule(context)
        TimetableWidgets.update(context)
    }

    fun snapshot(context: Context): JSONObject = try {
        JSONObject(prefs(context).getString("plan", "{}") ?: "{}").let {
            if (it.optString("profile") == profile(context)) it else JSONObject()
        }
    } catch (_: Exception) {
        JSONObject()
    }

    fun exactAllowed(context: Context): Boolean =
        Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    fun reschedule(context: Context) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val deadlines = alarm(context, 27320)
        val courses = alarm(context, 27324)
        val activities = alarm(context, 27325)
        alarms.cancel(deadlines)
        alarms.cancel(courses)
        alarms.cancel(activities)
        if (!allowed(context)) return
        val snapshot = snapshot(context)
        val rows = snapshot.optJSONArray("events") ?: return
        val now = System.currentTimeMillis()
        val allowedNow = afterQuiet(now, snapshot.optInt("quietStart", 0), snapshot.optInt("quietEnd", 0))
        val preferences = prefs(context)
        val sentKey = "sent-${profile(context)}"
        val sent = try { JSONObject(preferences.getString(sentKey, "{}") ?: "{}") } catch (_: Exception) { JSONObject() }
        sent.keys().asSequence().filter { sent.optLong(it) <= now }.toList().forEach { sent.remove(it) }
        for ((category, pending) in listOf(
            "deadline" to deadlines, "course" to courses, "activity" to activities,
        )) {
            val course = category == "course"
            val activity = category == "activity"
            var next = Long.MAX_VALUE
            val titles = mutableListOf<String>()
            val completed = mutableMapOf<String, Long>()
            for (index in 0 until rows.length()) {
                val row = rows.optJSONObject(index) ?: continue
                if (row.optBoolean("course") != course || row.optBoolean("activity") != activity) continue
                val id = row.optString("id")
                val expiry = row.optLong("expires")
                val whenAt = row.optLong("when")
                if (id.length != 64 || whenAt <= 0 || expiry <= now || whenAt >= expiry || sent.has(id) || id in completed) continue
                val deliverAt = if (whenAt <= now) allowedNow else whenAt
                if (deliverAt >= expiry) continue
                if (deliverAt <= now) {
                    titles.add(row.optString("title"))
                    completed[id] = expiry
                } else {
                    next = minOf(next, deliverAt)
                }
            }
            if (completed.isNotEmpty() && notify(context, course, activity, titles)) {
                completed.forEach { (id, expiry) -> sent.put(id, expiry) }
            }
            if (next != Long.MAX_VALUE) {
                if (course && exactAllowed(context)) {
                    try {
                        alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
                        continue
                    } catch (_: SecurityException) {}
                }
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
            }
        }
        preferences.edit().putString(sentKey, sent.toString()).apply()
    }

    private fun notify(context: Context, course: Boolean, activity: Boolean, titles: List<String>): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        val channel = if (activity) "study-activities" else if (course) "study-classes" else "study-deadlines"
        val title = if (activity) "超星课堂活动" else if (course) "上课提醒" else "截止提醒"
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                channel, if (course || activity) title else "作业截止提醒",
                if (course || activity) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_DEFAULT,
            ))
        }
        val message = if (titles.size == 1) titles.single() else if (course) {
            "${titles.size} 门次即将开课\n" + titles.take(4).joinToString("\n")
        } else if (activity) {
            "${titles.size} 项课堂活动进行中\n" + titles.take(4).joinToString("\n")
        } else {
            "${titles.size} 项作业临期，打开学习台查看。"
        }
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else Notification.Builder(context)
        return try {
            manager.notify(if (activity) 27325 else if (course) 27324 else 27320, builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("学习台 · $title").setContentText(titles.singleOrNull() ?: message.substringBefore('\n'))
                .setStyle(Notification.BigTextStyle().bigText(message))
                .setContentIntent(openApp(context, course)).setAutoCancel(true).build())
            true
        } catch (_: SecurityException) { false }
    }

    private fun afterQuiet(now: Long, start: Int, end: Int): Long {
        if (start !in 0..23 || end !in 0..23 || start == end) return now
        val local = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai"))
        local.timeInMillis = now
        val hour = local.get(Calendar.HOUR_OF_DAY)
        val overnight = start > end
        if (if (overnight) hour >= start || hour < end else hour >= start && hour < end) {
            if (overnight && hour >= start) local.add(Calendar.DAY_OF_MONTH, 1)
            local.set(Calendar.HOUR_OF_DAY, end)
            local.set(Calendar.MINUTE, 0)
            local.set(Calendar.SECOND, 0)
            local.set(Calendar.MILLISECOND, 0)
            return local.timeInMillis
        }
        return now
    }
}

class StudyReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TimetableWidgets.refreshAction) {
            StudyReminderSchedule.reschedule(context)
        }
        TimetableWidgets.update(context)
    }
}
