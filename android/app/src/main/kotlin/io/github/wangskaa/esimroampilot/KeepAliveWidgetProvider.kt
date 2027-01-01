package io.github.wangskaa.esimroampilot

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal data class KeepAliveWidgetRow(
    val text: String,
    val progressPct: Int?,
    val urgent: Boolean,
)

internal data class KeepAliveWidgetState(
    val badge: String,
    val lines: List<String>,
    val footer: String,
    val urgent: Boolean,
    val rows: List<KeepAliveWidgetRow> = emptyList(),
)

/**
 * Home-screen AppWidget showing overseas SIM keep-alive countdowns, balances,
 * and expiring counts synced from Flutter's CardLedgerService.
 */
class KeepAliveWidgetProvider : AppWidgetProvider() {
    companion object {
        @JvmStatic
        fun requestUpdate(context: Context) {
            val appCtx = context.applicationContext
            val manager = AppWidgetManager.getInstance(appCtx)
            val component = ComponentName(appCtx, KeepAliveWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (id in ids) {
                updateWidget(appCtx, manager, id)
            }
        }

        internal fun parseState(rawJson: String?): KeepAliveWidgetState {
            if (rawJson.isNullOrBlank()) {
                return KeepAliveWidgetState(
                    badge = "待录入",
                    lines = listOf("打开 App「保号账本」添加海外卡周期"),
                    footer = "点击进入 SimPilot",
                    urgent = false,
                )
            }
            return try {
                val obj = JSONObject(rawJson)
                val total = obj.optInt("totalCards", 0)
                val expired = obj.optInt("expiredCount", 0)
                val due7 = obj.optInt("expiring7DaysCount", 0)
                val badge = when {
                    expired > 0 -> "已过期 $expired · 7天内 $due7"
                    due7 > 0 -> "7天内到期 $due7 张"
                    total > 0 -> "在管 $total 张 · 正常"
                    else -> "暂无排期"
                }
                val lines = mutableListOf<String>()
                val rows = mutableListOf<KeepAliveWidgetRow>()
                val items = obj.optJSONArray("items")
                if (items != null) {
                    val count = minOf(items.length(), 3)
                    for (i in 0 until count) {
                        val row = items.optJSONObject(i) ?: continue
                        val label = row.optString("label", "").ifBlank {
                            row.optString("iccid", "SIM")
                        }
                        val hasDays = row.has("daysLeft") && !row.isNull("daysLeft")
                        val cycleDays = row.optInt("cycleDays", 180).coerceAtLeast(1)
                        val daysLeft = if (hasDays) row.optInt("daysLeft", 0) else null
                        val daysTag = if (daysLeft != null) {
                            when {
                                daysLeft < 0 -> "已过期 ${-daysLeft}天"
                                daysLeft == 0 -> "今日到期"
                                else -> "剩 ${daysLeft}天"
                            }
                        } else {
                            "未设日期"
                        }
                        val bal = row.optString("balanceText", "")
                        val line = if (bal.isNotBlank()) {
                            "$label · $bal  [$daysTag]"
                        } else {
                            "$label  [$daysTag]"
                        }
                        val pct = if (daysLeft != null) {
                            if (daysLeft <= 0) 6
                            else ((daysLeft * 100) / cycleDays).coerceIn(8, 100)
                        } else {
                            null
                        }
                        val rowUrgent = daysLeft != null && daysLeft <= 7
                        lines.add(line)
                        rows.add(
                            KeepAliveWidgetRow(
                                text = line,
                                progressPct = pct,
                                urgent = rowUrgent,
                            ),
                        )
                    }
                }
                if (lines.isEmpty()) {
                    val emptyMsg = "暂未配置保号截止日期，点此前往登记"
                    lines.add(emptyMsg)
                    rows.add(KeepAliveWidgetRow(text = emptyMsg, progressPct = null, urgent = false))
                }
                val updatedAt = obj.optLong("updatedAtMs", 0L)
                val timeStr = if (updatedAt > 0L) {
                    SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(updatedAt))
                } else {
                    ""
                }
                val dormant = obj.optInt("dormantCount", 0)
                val footer = buildString {
                    if (dormant > 0) append("待激活库 $dormant 张 · ")
                    if (timeStr.isNotBlank()) append("更新 $timeStr · ")
                    append("点击管理")
                }
                KeepAliveWidgetState(
                    badge = badge,
                    lines = lines,
                    footer = footer,
                    urgent = expired > 0 || due7 > 0,
                    rows = rows,
                )
            } catch (_: Exception) {
                KeepAliveWidgetState(
                    badge = "同步异常",
                    lines = listOf("点击打开 SimPilot 刷新保号账本"),
                    footer = "点击进入 SimPilot",
                    urgent = false,
                )
            }
        }

        internal fun badgeBackgroundRes(urgent: Boolean): Int =
            if (urgent) R.drawable.keepalive_widget_badge_urgent_bg
            else R.drawable.keepalive_widget_badge_bg

        private fun setDynamicTextColor(
            views: RemoteViews,
            context: Context,
            viewId: Int,
            colorResId: Int,
        ) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                views.setColor(viewId, "setTextColor", colorResId)
            } else {
                views.setTextColor(viewId, context.getColor(colorResId))
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val prefs = context.getSharedPreferences(
                SecureVaultPlugin.WIDGET_PREFS,
                Context.MODE_PRIVATE,
            )
            val state = parseState(prefs.getString(SecureVaultPlugin.WIDGET_SUMMARY_KEY, null))
            val maxHeightDp = runCatching {
                manager.getAppWidgetOptions(appWidgetId)
                    .getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
            }.getOrDefault(0)
            val maxVisibleRows = when {
                maxHeightDp in 1..114 -> 1
                maxHeightDp in 115..138 -> 2
                else -> 3
            }

            val views = RemoteViews(context.packageName, R.layout.keepalive_widget)
            views.setTextViewText(R.id.widget_badge, state.badge)
            views.setInt(R.id.widget_badge, "setBackgroundResource", badgeBackgroundRes(state.urgent))
            setDynamicTextColor(
                views,
                context,
                R.id.widget_badge,
                if (state.urgent) R.color.pilot_widget_badge_urgent
                else R.color.pilot_widget_badge_ok,
            )
            val rowBoxIds = intArrayOf(R.id.widget_row_1, R.id.widget_row_2, R.id.widget_row_3)
            val lineIds = intArrayOf(R.id.widget_line_1, R.id.widget_line_2, R.id.widget_line_3)
            val progIds = intArrayOf(R.id.widget_prog_1, R.id.widget_prog_2, R.id.widget_prog_3)
            val progWarnIds = intArrayOf(
                R.id.widget_prog_warn_1,
                R.id.widget_prog_warn_2,
                R.id.widget_prog_warn_3,
            )
            val visibleRowLimit = minOf(state.lines.size, maxVisibleRows)
            for (i in lineIds.indices) {
                if (i < visibleRowLimit) {
                    views.setViewVisibility(rowBoxIds[i], View.VISIBLE)
                    views.setTextViewText(lineIds[i], state.lines[i])
                    val rowMeta = state.rows.getOrNull(i)
                    val isUrgentRow = rowMeta?.urgent == true
                    setDynamicTextColor(
                        views,
                        context,
                        lineIds[i],
                        if (isUrgentRow) R.color.pilot_widget_badge_urgent
                        else if (i == 0) R.color.pilot_widget_text_primary
                        else R.color.pilot_widget_text_secondary,
                    )
                    if (rowMeta?.progressPct != null) {
                        val activeProgId = if (isUrgentRow) progWarnIds[i] else progIds[i]
                        val inactiveProgId = if (isUrgentRow) progIds[i] else progWarnIds[i]
                        views.setViewVisibility(inactiveProgId, View.GONE)
                        views.setViewVisibility(activeProgId, View.VISIBLE)
                        views.setProgressBar(activeProgId, 100, rowMeta.progressPct, false)
                    } else {
                        views.setViewVisibility(progIds[i], View.GONE)
                        views.setViewVisibility(progWarnIds[i], View.GONE)
                    }
                } else {
                    views.setViewVisibility(rowBoxIds[i], View.GONE)
                }
            }
            views.setTextViewText(R.id.widget_footer, state.footer)

            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launchIntent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            val pendingIntent = PendingIntent.getActivity(
                context,
                appWidgetId,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.keepalive_widget_root, pendingIntent)
            manager.updateAppWidget(appWidgetId, views)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            updateWidget(context, appWidgetManager, id)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateWidget(context, appWidgetManager, appWidgetId)
    }
}
