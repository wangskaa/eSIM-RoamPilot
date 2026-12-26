package io.github.wangskaa.esimroampilot

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal data class KeepAliveWidgetState(
    val badge: String,
    val lines: List<String>,
    val footer: String,
    val urgent: Boolean,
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
                val items = obj.optJSONArray("items")
                if (items != null) {
                    val count = minOf(items.length(), 3)
                    for (i in 0 until count) {
                        val row = items.optJSONObject(i) ?: continue
                        val label = row.optString("label", "").ifBlank {
                            row.optString("iccid", "SIM")
                        }
                        val hasDays = row.has("daysLeft") && !row.isNull("daysLeft")
                        val statusOrb = if (hasDays) {
                            val d = row.optInt("daysLeft", 0)
                            when {
                                d < 0 -> "🔴"
                                d <= 7 -> "🟡"
                                else -> "🟢"
                            }
                        } else {
                            "⚪"
                        }
                        val daysTag = if (hasDays) {
                            val d = row.optInt("daysLeft", 0)
                            when {
                                d < 0 -> "已过期 ${-d}天"
                                d == 0 -> "今日到期"
                                else -> "剩 ${d}天"
                            }
                        } else {
                            "未设日期"
                        }
                        val bal = row.optString("balanceText", "")
                        val line = if (bal.isNotBlank()) {
                            "$statusOrb $label  [$daysTag]  $bal"
                        } else {
                            "$statusOrb $label  [$daysTag]"
                        }
                        lines.add(line)
                    }
                }
                if (lines.isEmpty()) {
                    lines.add("暂未配置保号截止日期，点此前往登记")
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
            val views = RemoteViews(context.packageName, R.layout.keepalive_widget)
            views.setTextViewText(R.id.widget_badge, state.badge)
            views.setTextColor(
                R.id.widget_badge,
                context.getColor(
                    if (state.urgent) R.color.pilot_widget_badge_urgent
                    else R.color.pilot_widget_badge_ok,
                ),
            )
            val lineIds = intArrayOf(R.id.widget_line_1, R.id.widget_line_2, R.id.widget_line_3)
            for (i in lineIds.indices) {
                if (i < state.lines.size) {
                    views.setViewVisibility(lineIds[i], View.VISIBLE)
                    views.setTextViewText(lineIds[i], state.lines[i])
                } else {
                    views.setViewVisibility(lineIds[i], View.GONE)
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
}
