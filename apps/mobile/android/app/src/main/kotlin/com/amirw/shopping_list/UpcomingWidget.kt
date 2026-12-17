package com.amirw.shopping_list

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
import org.json.JSONArray
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.roundToLong

/// The home-screen Upcoming widget: the next few events, soonest first, filed
/// under their day, each row the same height and printed in the event's ink.
///
/// Dart hands over a snapshot whenever the calendar changes or the app comes
/// back ([save]). Between those, the widget keeps itself honest: it drops
/// what has ended and moves its day labels on, waking at the next start, end
/// or midnight rather than on a fixed beat.
class UpcomingWidget : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) {
        render(context, manager, intArrayOf(id))
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TICK) {
            refresh(context)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onDisabled(context: Context) {
        context.getSystemService(AlarmManager::class.java).cancel(tick(context))
    }

    private data class Event(
        val title: String,
        val start: Long,
        val end: Long,
        val ink: Int,
        val place: String?,
    )

    companion object {
        const val ACTION_OPEN_CALENDAR = "com.amirw.shopping_list.OPEN_CALENDAR"
        private const val ACTION_TICK = "com.amirw.shopping_list.UPCOMING_TICK"
        private const val PREFS = "spindle_widget"
        private const val KEY_ROWS = "upcoming_rows"

        /// What a row needs to hold two lines of type, with its gap.
        private const val ROW_DP = 51
        private const val DAY_DP = 22
        private const val DAY_FIRST_DP = 12
        private const val CHROME_DP = 46
        private const val MAX_ROWS = 8

        /// Under way, the burn creeps; this is how often it is redrawn.
        private const val UNDERWAY_REDRAW_MS = 10 * 60 * 1000L

        fun save(context: Context, rows: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_ROWS, rows)
                .apply()
            refresh(context)
        }

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, UpcomingWidget::class.java))
            if (ids.isEmpty()) return
            render(context, manager, ids)
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val now = System.currentTimeMillis()
            val events = load(context).filter { it.end > now }
            for (id in ids) {
                manager.updateAppWidget(id, build(context, manager.getAppWidgetOptions(id), events, now))
            }
            scheduleNext(context, events, now)
        }

        private fun load(context: Context): List<Event> {
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY_ROWS, null) ?: return emptyList()
            return try {
                val array = JSONArray(raw)
                (0 until array.length()).map { i ->
                    val row = array.getJSONObject(i)
                    Event(
                        title = row.getString("title"),
                        start = row.getLong("start"),
                        end = row.getLong("end"),
                        ink = row.getLong("ink").toInt(),
                        place = if (row.isNull("place")) null else row.getString("place"),
                    )
                }.sortedBy { it.start }
            } catch (e: Exception) {
                emptyList()
            }
        }

        /// Portrait height is the max-height option; landscape is the min.
        private fun usableHeight(options: Bundle): Int {
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
            return (if (height > 0) height else 180) - CHROME_DP
        }

        private sealed interface Entry {
            data class Day(val label: String, val first: Boolean) : Entry
            data class Row(val event: Event) : Entry
        }

        /// Day rules and rows, in order, until the next would not fit; then
        /// blank rows for what is left, so a short week keeps the row height.
        private fun pack(events: List<Event>, height: Int, now: Long): Pair<List<Entry?>, Int> {
            val entries = mutableListOf<Entry?>()
            var used = 0
            var rows = 0
            var day: String? = null
            for (event in events) {
                val label = groupOf(event, now)
                val opens = label != day
                val rule = if (!opens) 0 else if (entries.isEmpty()) DAY_FIRST_DP else DAY_DP
                if (used + rule + ROW_DP > height && rows > 0) break
                if (opens) {
                    entries.add(Entry.Day(label, first = entries.isEmpty()))
                    day = label
                }
                entries.add(Entry.Row(event))
                used += rule + ROW_DP
                rows++
                if (rows == MAX_ROWS) break
            }
            repeat(((height - used) / ROW_DP).coerceAtLeast(0)) { entries.add(null) }
            return entries to rows
        }

        private fun build(
            context: Context,
            options: Bundle,
            events: List<Event>,
            now: Long,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_upcoming)
            views.setOnClickPendingIntent(R.id.root, openCalendar(context))
            views.removeAllViews(R.id.rows)

            if (events.isEmpty()) {
                views.setViewVisibility(R.id.more, View.GONE)
                views.setViewVisibility(R.id.rows, View.GONE)
                views.setViewVisibility(R.id.empty, View.VISIBLE)
                return views
            }
            views.setViewVisibility(R.id.rows, View.VISIBLE)
            views.setViewVisibility(R.id.empty, View.GONE)

            val (entries, shown) = pack(events, usableHeight(options), now)
            val more = events.size - shown
            views.setViewVisibility(R.id.more, if (more > 0) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.more, "+$more")

            for (entry in entries) {
                when (entry) {
                    is Entry.Day -> {
                        val rule = RemoteViews(context.packageName, R.layout.widget_upcoming_day)
                        rule.setTextViewText(R.id.day_label, entry.label.uppercase(Locale.getDefault()))
                        if (entry.first) {
                            val density = context.resources.displayMetrics.density
                            rule.setViewPadding(R.id.day_rule, (4 * density).toInt(), 0, (2 * density).toInt(), 0)
                        }
                        views.addView(R.id.rows, rule)
                    }
                    is Entry.Row -> {
                        val row = RemoteViews(context.packageName, R.layout.widget_upcoming_row)
                        fill(row, entry.event, now)
                        views.addView(R.id.rows, row)
                    }
                    null -> {
                        val row = RemoteViews(context.packageName, R.layout.widget_upcoming_row)
                        row.setViewVisibility(R.id.row, View.INVISIBLE)
                        views.addView(R.id.rows, row)
                    }
                }
            }
            return views
        }

        private fun fill(row: RemoteViews, event: Event, now: Long) {
            val clock = SimpleDateFormat("HH:mm", Locale.getDefault())
            val start = clock.format(Date(event.start))
            val underway = event.start <= now
            row.setInt(R.id.fill, "setColorFilter", event.ink)
            row.setTextViewText(R.id.time, start)
            row.setTextViewText(R.id.length, if (underway) "NOW" else length(event))
            row.setTextViewText(R.id.title, event.title)
            row.setTextViewText(
                R.id.detail,
                event.place ?: "$start–${clock.format(Date(event.end))}",
            )
            row.setContentDescription(R.id.row, "${dayLabel(event, now)} $start, ${event.title}")
            row.setViewVisibility(R.id.burn, if (underway) View.VISIBLE else View.GONE)
            if (underway) {
                val span = (event.end - event.start).coerceAtLeast(1)
                row.setProgressBar(R.id.burn, 1000, ((now - event.start) * 1000 / span).toInt(), false)
            }
        }

        /// `45M`, `2H`, `1H30` — the app's own shorthand.
        private fun length(event: Event): String {
            val minutes = ((event.end - event.start) / 60_000L).toInt()
            val hours = minutes / 60
            val rest = minutes % 60
            return when {
                hours == 0 -> "${rest}M"
                rest == 0 -> "${hours}H"
                else -> "${hours}H" + rest.toString().padStart(2, '0')
            }
        }

        /// What is under way files under today, whenever it began.
        private fun groupOf(event: Event, now: Long): String =
            if (event.start <= now) "Today" else dayLabel(event, now)

        /// `Now`, `Today`, `Tomorrow`, or `Mon 12` — the same words as the app.
        private fun dayLabel(event: Event, now: Long): String {
            if (event.start <= now) return "Now"
            val days = ((startOfDay(event.start) - startOfDay(now)) / 86_400_000.0).roundToLong()
            return when {
                days <= 0 -> "Today"
                days == 1L -> "Tomorrow"
                else -> SimpleDateFormat("EEE d", Locale.getDefault()).format(Date(event.start))
            }
        }

        private fun startOfDay(at: Long): Long = Calendar.getInstance().apply {
            timeInMillis = at
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        /// Not a wakeup alarm: nobody reads a widget with the screen off, and
        /// the next unlock catches up.
        private fun scheduleNext(context: Context, events: List<Event>, now: Long) {
            var next = startOfDay(now) + 86_400_000L + 60_000L
            for (event in events) {
                if (event.start > now) next = minOf(next, event.start)
                if (event.end > now) next = minOf(next, event.end)
                if (event.start <= now) next = minOf(next, now + UNDERWAY_REDRAW_MS)
            }
            context.getSystemService(AlarmManager::class.java)
                .set(AlarmManager.RTC, next + 1000L, tick(context))
        }

        private fun tick(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, UpcomingWidget::class.java).setAction(ACTION_TICK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun openCalendar(context: Context): PendingIntent = PendingIntent.getActivity(
            context,
            1,
            Intent(context, MainActivity::class.java)
                .setAction(ACTION_OPEN_CALENDAR)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
