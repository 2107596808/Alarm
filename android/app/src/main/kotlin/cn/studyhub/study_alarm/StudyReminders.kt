package cn.studyhub.study_alarm

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.widget.RemoteViews
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

internal object StudyReminderSchedule {
    private const val channel = "study-deadlines"
    private fun prefs(context: Context) = context.getSharedPreferences("study-reminders", Context.MODE_PRIVATE)
    private fun profile(context: Context) = (context.applicationContext as StudyProfileApplication).activeProfile

    fun allowed(context: Context): Boolean =
        (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
            context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    private fun alarm(context: Context) = PendingIntent.getBroadcast(
        context, 27320, Intent(context, StudyReminderReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun openApp(context: Context) = PendingIntent.getActivity(
        context, 27321, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun save(context: Context, payload: String) {
        require(payload.length <= 200000)
        val snapshot = JSONObject(payload)
        require(snapshot.getJSONArray("events").length() <= 300)
        snapshot.put("profile", profile(context))
        prefs(context).edit().putString("plan", snapshot.toString()).apply()
        reschedule(context)
        StudyWidget.update(context)
    }

    private fun snapshot(context: Context): JSONObject = try {
        JSONObject(prefs(context).getString("plan", "{}") ?: "{}").let {
            if (it.optString("profile") == profile(context)) it else JSONObject()
        }
    } catch (_: Exception) {
        JSONObject()
    }

    fun summary(context: Context) = snapshot(context).optString("summary", "打开学习台，加载今日课表和临期作业。")

    fun reschedule(context: Context) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val pending = alarm(context)
        alarms.cancel(pending)
        if (!allowed(context)) return
        val snapshot = snapshot(context)
        val rows = snapshot.optJSONArray("events") ?: return
        val now = System.currentTimeMillis()
        val allowedNow = afterQuiet(now, snapshot.optInt("quietStart", 0), snapshot.optInt("quietEnd", 0))
        val preferences = prefs(context)
        val sentKey = "sent-${profile(context)}"
        val sent = try { JSONObject(preferences.getString(sentKey, "{}") ?: "{}") } catch (_: Exception) { JSONObject() }
        sent.keys().asSequence().filter { sent.optLong(it) <= now }.toList().forEach { sent.remove(it) }
        var next = Long.MAX_VALUE
        val titles = mutableListOf<String>()
        val completed = mutableListOf<Pair<String, Long>>()
        for (index in 0 until rows.length()) {
            val row = rows.optJSONObject(index) ?: continue
            val id = row.optString("id")
            val expiry = row.optLong("expires")
            val whenAt = row.optLong("when")
            if (id.length != 64 || whenAt <= 0 || expiry <= now || whenAt >= expiry || sent.has(id)) continue
            val deliverAt = if (whenAt <= now) allowedNow else whenAt
            if (deliverAt >= expiry) continue
            if (deliverAt <= now) {
                titles.add(row.optString("title").take(150))
                completed.add(id to expiry)
            } else {
                next = minOf(next, deliverAt)
            }
        }
        if (completed.isNotEmpty()) {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel(channel, "作业截止提醒", NotificationManager.IMPORTANCE_DEFAULT))
            }
            val message = if (titles.size == 1) titles.single() else "${titles.size} 项作业临期，打开学习台查看。"
            @Suppress("DEPRECATION")
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else Notification.Builder(context)
            try {
                manager.notify(27320, builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                    .setContentTitle("学习台 · 截止提醒").setContentText(message)
                    .setStyle(Notification.BigTextStyle().bigText(message))
                    .setContentIntent(openApp(context)).setAutoCancel(true).build())
                completed.forEach { (id, expiry) -> sent.put(id, expiry) }
            } catch (_: SecurityException) { return }
        }
        preferences.edit().putString(sentKey, sent.toString()).apply()
        if (next != Long.MAX_VALUE) alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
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
        StudyReminderSchedule.reschedule(context)
        StudyWidget.update(context)
    }
}

class StudyWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        update(context)
    }

    companion object {
        fun update(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, StudyWidget::class.java))
            if (ids.isEmpty()) return
            val views = RemoteViews(context.packageName, R.layout.study_widget)
            views.setTextViewText(R.id.study_widget_summary, StudyReminderSchedule.summary(context))
            views.setOnClickPendingIntent(R.id.study_widget_root, StudyReminderSchedule.openApp(context))
            manager.updateAppWidget(ids, views)
        }
    }
}
