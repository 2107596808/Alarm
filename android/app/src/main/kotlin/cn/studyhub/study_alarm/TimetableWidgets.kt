package cn.studyhub.study_alarm

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.util.TypedValue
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
    private val courseColors = listOf(
        R.drawable.timetable_card_mint to R.color.timetable_widget_on_mint,
        R.drawable.timetable_card_lilac to R.color.timetable_widget_on_lilac,
        R.drawable.timetable_card_apricot to R.color.timetable_widget_on_apricot,
        R.drawable.timetable_card_blue to R.color.timetable_widget_on_blue,
    )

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
            val views = forSizes(manager.getAppWidgetOptions(id), 148f) { height ->
                todayViews(context, now, knownToday, today, height).apply {
                    setOnClickPendingIntent(android.R.id.background, click)
                }
            }
            manager.updateAppWidget(id, views)
        }

        for (id in nextIds) {
            val views = forSizes(manager.getAppWidgetOptions(id), 132f) { height ->
                nextViews(context, now, next, knownToday, height).apply {
                    setOnClickPendingIntent(android.R.id.background, click)
                }
            }
            manager.updateAppWidget(id, views)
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
        val upcoming = if (nextIds.isNotEmpty()) classes else today
        for (item in upcoming) {
            val start = item.optLong("start")
            val end = item.optLong("end")
            if (start > now) refreshAt = minOf(refreshAt, start)
            if (end > now) refreshAt = minOf(refreshAt, end)
        }
        if (StudyReminderSchedule.exactAllowed(context)) {
            try {
                alarms.setExact(AlarmManager.RTC, refreshAt, refresh)
                return
            } catch (_: SecurityException) {}
        }
        alarms.set(AlarmManager.RTC, refreshAt, refresh)
    }

    private fun forSizes(options: Bundle, defaultHeight: Float, render: (Float) -> RemoteViews): RemoteViews {
        if (Build.VERSION.SDK_INT >= 31) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            val valid = sizes.orEmpty().filter { it.width > 0f && it.height > 0f }.distinct()
            if (valid.isNotEmpty()) {
                return RemoteViews(valid.associateWith { render(it.height) })
            }
        }
        return render(options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, defaultHeight.toInt()).toFloat())
    }

    private fun todayViews(
        context: Context,
        now: Long,
        knownToday: Boolean,
        today: List<JSONObject>,
        height: Float,
    ): RemoteViews = RemoteViews(context.packageName, R.layout.study_widget).apply {
        val fontScale = context.resources.configuration.fontScale.coerceAtLeast(1f)
        val compact = height < 155f * fontScale
        val remaining = today.count { it.optLong("end") > now }
        setTextViewText(R.id.study_widget_date, format(now, "dd"))
        setTextViewText(R.id.study_widget_weekday, format(now, "M月 · EEE"))
        setTextViewText(R.id.study_widget_status, when {
            today.isEmpty() -> ""
            remaining == 0 -> "今日已上完"
            else -> "剩余 $remaining 门课"
        })
        if (compact) setTextViewTextSize(R.id.study_widget_date, TypedValue.COMPLEX_UNIT_SP, 26f)

        val headerHeight = (if (compact) 29 else 37) * fontScale + 19
        val rowHeight = (if (compact) 28 else 44) * fontScale + 13
        val roomCount = ((height - headerHeight) / rowHeight).toInt().coerceIn(1, 6)
        val limit = if (today.size > roomCount) {
            ((height - headerHeight - 15 * fontScale) / rowHeight).toInt().coerceIn(1, 6)
        } else {
            roomCount
        }
        val offset = if (remaining > 0 && today.size > limit) {
            today.indexOfFirst { it.optLong("end") > now }.coerceAtMost(today.size - limit)
        } else {
            0
        }
        removeAllViews(R.id.study_widget_rows)
        today.drop(offset).take(limit).forEach { item ->
            val time = item.optString("time")
            val label = if (item.optLong("start") <= now && item.optLong("end") > now) {
                "${time.substringBefore('–')}\n上课中"
            } else if (compact) {
                time.substringBefore('–')
            } else {
                time
            }
            addView(R.id.study_widget_rows, courseCard(context, item, label, compact))
        }
        val footer = when {
            today.isEmpty() -> if (knownToday) "今天没有课程" else "同步课表后显示课程"
            today.size > limit -> "另有 ${today.size - limit} 门课 · 点按查看"
            else -> ""
        }
        setTextViewText(R.id.study_widget_footer, footer)
        setViewVisibility(R.id.study_widget_footer, if (footer.isEmpty()) View.GONE else View.VISIBLE)
    }

    private fun nextViews(
        context: Context,
        now: Long,
        next: JSONObject?,
        knownToday: Boolean,
        height: Float,
    ): RemoteViews = RemoteViews(context.packageName, R.layout.next_class_widget).apply {
        val compact = height < 155f * context.resources.configuration.fontScale.coerceAtLeast(1f)
        val start = next?.optLong("start") ?: 0L
        val end = next?.optLong("end") ?: 0L
        val inClass = next != null && start <= now
        setTextViewText(R.id.study_widget_heading, if (inClass) "上课中" else context.getString(R.string.study_widget_next))
        setViewVisibility(R.id.study_widget_next_time, if (next == null) View.GONE else View.VISIBLE)
        setViewVisibility(R.id.study_widget_next_card, if (next == null) View.GONE else View.VISIBLE)
        setViewVisibility(R.id.study_widget_spacer, if (next == null || compact) View.GONE else View.VISIBLE)
        setViewVisibility(R.id.study_widget_status, if (next == null) View.VISIBLE else View.GONE)
        setTextViewText(R.id.study_widget_weekday, "")
        removeAllViews(R.id.study_widget_next_card)
        if (next == null) {
            setTextViewText(R.id.study_widget_status, if (knownToday) "暂无后续课程" else "同步课表后显示课程")
        } else {
            val day = if (format(start, "yyyy-MM-dd") == format(now, "yyyy-MM-dd")) "今天" else format(start, "M月d日")
            setTextViewText(R.id.study_widget_weekday, day)
            setTextViewText(R.id.study_widget_clock, format(if (inClass) end else start, "HH:mm"))
            setTextViewText(R.id.study_widget_clock_label, if (inClass) "下课" else "开课")
            if (compact) setTextViewTextSize(R.id.study_widget_clock, TypedValue.COMPLEX_UNIT_SP, 28f)
            setViewPadding(R.id.study_widget_next_card, 0, 0, 0, 0)
            addView(R.id.study_widget_next_card, courseCard(context, next, "", compact))
        }
    }

    private fun courseCard(context: Context, lesson: JSONObject, time: String, compact: Boolean): RemoteViews {
        val title = lesson.optString("title")
        val room = lesson.optString("room")
        val (background, accent) = courseColors[Math.floorMod(title.hashCode(), courseColors.size)]
        return RemoteViews(context.packageName, R.layout.study_widget_row).apply {
            setImageViewResource(R.id.study_widget_card, background)
            setTextViewText(R.id.study_widget_class, title)
            setTextViewText(R.id.study_widget_room, room)
            setTextViewText(R.id.study_widget_time, time)
            if (Build.VERSION.SDK_INT >= 31) {
                setColor(R.id.study_widget_time, "setTextColor", accent)
            } else {
                setTextColor(R.id.study_widget_time, context.getColor(accent))
            }
            setViewVisibility(R.id.study_widget_room, if (room.isBlank()) View.GONE else View.VISIBLE)
            setViewVisibility(R.id.study_widget_time, if (time.isBlank()) View.GONE else View.VISIBLE)
            if (compact) {
                setTextViewTextSize(R.id.study_widget_class, TypedValue.COMPLEX_UNIT_SP, 14f)
                setInt(R.id.study_widget_room, "setMaxLines", 1)
                setInt(R.id.study_widget_card_content, "setMinimumHeight",
                    (37 * context.resources.displayMetrics.density).toInt())
            }
        }
    }

    fun preview(context: Context, next: Boolean): RemoteViews {
        val now = System.currentTimeMillis()
        val first = Calendar.getInstance(zone).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 10)
            set(Calendar.MINUTE, 25)
        }.timeInMillis
        fun lesson(title: String, room: String, start: Long): JSONObject {
            val end = start + 45 * 60_000L
            return JSONObject()
                .put("title", title)
                .put("room", room)
                .put("start", start)
                .put("end", end)
                .put("time", "${format(start, "HH:mm")}–${format(end, "HH:mm")}")
        }
        val math = lesson("高等数学", "教学四号楼 203", first)
        val english = lesson("大学英语", "教学二号楼 214", first + 4 * 60 * 60_000L)
        val previewTime = first - 15 * 60_000L
        return if (next) {
            nextViews(context, previewTime, math, true, 180f)
        } else {
            todayViews(context, previewTime, true, listOf(math, english), 182f)
        }
    }

    private fun format(time: Long, pattern: String): String =
        SimpleDateFormat(pattern, Locale.CHINA).apply { timeZone = zone }.format(Date(time))
}
