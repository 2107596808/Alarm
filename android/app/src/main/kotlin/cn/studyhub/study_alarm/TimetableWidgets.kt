package cn.studyhub.study_alarm

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class StudyWidget : TimetableWidgetProvider()
class NextClassWidget : TimetableWidgetProvider()

abstract class TimetableWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        TimetableWidgets.update(context)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        TimetableWidgets.update(context)

    override fun onDisabled(context: Context) = TimetableWidgets.update(context)
}

internal object TimetableWidgets {
    const val refreshAction = "cn.studyhub.study_alarm.REFRESH_TIMETABLE"
    private val zone = TimeZone.getTimeZone("Asia/Shanghai")

    fun update(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val todayIds = manager.getAppWidgetIds(ComponentName(context, StudyWidget::class.java))
        val nextIds = manager.getAppWidgetIds(ComponentName(context, NextClassWidget::class.java))
        val alarms = context.getSystemService(AlarmManager::class.java)
        val refresh = PendingIntent.getBroadcast(
            context, 27325, Intent(context, StudyReminderReceiver::class.java).setAction(refreshAction),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        alarms.cancel(refresh)
        if (todayIds.isEmpty() && nextIds.isEmpty()) return

        val now = System.currentTimeMillis()
        val date = format(now, "yyyy-MM-dd")
        val snapshot = StudyReminderSchedule.snapshot(context)
        val days = snapshot.optJSONArray("days")
        val knownToday = days != null && (0 until days.length()).any { days.optString(it) == date }
        val lessons = snapshot.optJSONArray("lessons")
        val classes = (0 until (lessons?.length() ?: 0)).mapNotNull { lessons?.optJSONObject(it) }
        val today = classes.filter { it.optString("date") == date }
        val next = classes.firstOrNull { it.optLong("end") > now }
        val click = StudyReminderSchedule.openApp(context, timetable = true)

        for (id in todayIds) {
            val options = manager.getAppWidgetOptions(id)
            val space = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 160)
            val limit = ((space - 52) / 38).coerceIn(1, 5)
            val views = RemoteViews(context.packageName, R.layout.study_widget)
            views.setTextViewText(R.id.study_widget_heading,
                "今日课表 · ${format(now, "M月d日")}" + if (today.isNotEmpty()) " · ${today.size} 门次" else "")
            views.removeAllViews(R.id.study_widget_rows)
            today.take(limit).forEach { item ->
                val row = RemoteViews(context.packageName, R.layout.study_widget_row)
                row.setTextViewText(R.id.study_widget_time, item.optString("time"))
                row.setTextViewText(R.id.study_widget_class, classLabel(item))
                views.addView(R.id.study_widget_rows, row)
            }
            val footer = when {
                today.isEmpty() -> if (knownToday) "今天没有课程" else "今日课表尚未同步"
                today.size > limit -> "还有 ${today.size - limit} 门次"
                else -> ""
            }
            views.setTextViewText(R.id.study_widget_footer, footer)
            views.setViewVisibility(R.id.study_widget_footer, if (footer.isEmpty()) View.GONE else View.VISIBLE)
            views.setOnClickPendingIntent(R.id.study_widget_root, click)
            manager.updateAppWidget(id, views)
        }

        if (nextIds.isNotEmpty()) {
            val views = RemoteViews(context.packageName, R.layout.next_class_widget)
            val start = next?.optLong("start") ?: 0L
            views.setTextViewText(R.id.study_widget_heading,
                if (next != null && start <= now) "上课中" else context.getString(R.string.study_widget_next))
            views.setTextViewText(R.id.study_widget_class, next?.optString("title") ?: "暂无后续已同步课程")
            views.setTextViewText(R.id.study_widget_time, next?.let {
                val day = if (it.optString("date") == date) "今天" else format(start, "M月d日")
                "$day ${it.optString("time")}"
            }.orEmpty())
            val room = next?.optString("room").orEmpty()
            views.setTextViewText(R.id.study_widget_footer, room)
            views.setViewVisibility(R.id.study_widget_footer, if (room.isEmpty()) View.GONE else View.VISIBLE)
            views.setOnClickPendingIntent(R.id.study_widget_root, click)
            manager.updateAppWidget(nextIds, views)
        }

        val nextMidnight = Calendar.getInstance(zone).apply {
            timeInMillis = now
            add(Calendar.DATE, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        var refreshAt = nextMidnight
        if (nextIds.isNotEmpty() && next != null) {
            val start = next.optLong("start")
            refreshAt = minOf(refreshAt, if (start > now) start else next.optLong("end"))
        }
        alarms.set(AlarmManager.RTC, refreshAt, refresh)
    }

    private fun classLabel(item: JSONObject) = listOf(item.optString("title"), item.optString("room"))
        .filter(String::isNotBlank).joinToString(" · ")

    private fun format(time: Long, pattern: String): String =
        SimpleDateFormat(pattern, Locale.CHINA).apply { timeZone = zone }.format(Date(time))
}
