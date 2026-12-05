package com.example.studyassistant

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit
import kotlin.math.ceil
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

class AssignmentWidgetProvider : AppWidgetProvider() {
    private data class WidgetRowIds(
        val containerId: Int,
        val titleId: Int,
        val metaId: Int,
        val dividerId: Int? = null,
    )

    private val rowSlots = listOf(
        WidgetRowIds(R.id.assignment_row_1, R.id.assignment_title_1, R.id.assignment_meta_1),
        WidgetRowIds(
            R.id.assignment_row_2,
            R.id.assignment_title_2,
            R.id.assignment_meta_2,
            R.id.assignment_divider_2,
        ),
        WidgetRowIds(
            R.id.assignment_row_3,
            R.id.assignment_title_3,
            R.id.assignment_meta_3,
            R.id.assignment_divider_3,
        ),
        WidgetRowIds(
            R.id.assignment_row_4,
            R.id.assignment_title_4,
            R.id.assignment_meta_4,
            R.id.assignment_divider_4,
        ),
        WidgetRowIds(
            R.id.assignment_row_5,
            R.id.assignment_title_5,
            R.id.assignment_meta_5,
            R.id.assignment_divider_5,
        ),
        WidgetRowIds(
            R.id.assignment_row_6,
            R.id.assignment_title_6,
            R.id.assignment_meta_6,
            R.id.assignment_divider_6,
        ),
    )

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_WIDGET_REFRESH) {
            refreshAll(context)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            val options = appWidgetManager.getAppWidgetOptions(appWidgetId)
            appWidgetManager.updateAppWidget(appWidgetId, buildViews(context, options))
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        appWidgetManager.updateAppWidget(appWidgetId, buildViews(context, newOptions))
    }

    internal fun buildViews(context: Context, options: Bundle?): RemoteViews {
        val configuration = context.resources.configuration
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val items = loadItems(prefs)
        val meta = AssignmentWidgetLayoutPolicy.resolveSnapshotMeta(
            hasAuthenticatedKey = prefs.contains("assignment_authenticated"),
            rawAuthenticated = prefs.getBoolean("assignment_authenticated", true),
            rawRangeLabel = prefs.getString("assignment_range_label", null),
            hasTotalCountKey = prefs.contains("assignment_total_count"),
            rawTotalCount = prefs.all["assignment_total_count"] as? Number,
            snapshotLength = items.length(),
        )
        val themeMode = AssignmentWidgetLayoutPolicy.resolveThemeMode(
            prefs.getString(KEY_THEME_MODE, null),
        )
        val savedAt = prefs.getString("assignment_snapshot_at", null)
        val stamp = try {
            savedAt?.let {
                OffsetDateTime.parse(it)
                    .atZoneSameInstant(ZoneId.of("Asia/Shanghai"))
                    .format(DateTimeFormatter.ofPattern("M/d HH:mm"))
            }
        } catch (error: DateTimeException) {
            Log.w(TAG, "snapshot_time_parse_failed:${error.javaClass.simpleName}")
            null
        }
        val availableRows = minOf(rowSlots.size, items.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            options?.containsKey(AppWidgetManager.OPTION_APPWIDGET_SIZES) == true &&
            meta.authenticated && availableRows > 1
        ) {
            // Some launchers report grid sizes larger than the area they render.
            // Let the host choose a layout using its measured content size,
            // including a footerless 1-row fallback below minimumHeightDp(1)
            // so compact 110dp cells never clip the first row or overflow label.
            val variants = linkedMapOf<SizeF, RemoteViews>(
                SizeF(0f, 0f) to renderViews(
                    context,
                    1,
                    items,
                    meta,
                    stamp,
                    themeMode,
                    showFooter = false,
                ),
            )
            for (rows in 1..availableRows) {
                val height = AssignmentWidgetLayoutPolicy.minimumHeightDp(
                    rows,
                    configuration.fontScale,
                )
                variants[SizeF(0f, height)] = renderViews(
                    context,
                    rows,
                    items,
                    meta,
                    stamp,
                    themeMode,
                    showFooter = true,
                )
            }
            return RemoteViews(variants)
        }
        val effectiveHeight = AssignmentWidgetLayoutPolicy.effectiveHeightDp(
            isPortrait = configuration.orientation != Configuration.ORIENTATION_LANDSCAPE,
            minHeightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0) ?: 0,
            maxHeightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0) ?: 0,
        )
        val maxRows = AssignmentWidgetLayoutPolicy.visibleRowCount(
            effectiveHeight, configuration.fontScale,
        )
        val showFooter = AssignmentWidgetLayoutPolicy.canShowFooter(
            effectiveHeight, configuration.fontScale,
        )
        return renderViews(context, maxRows, items, meta, stamp, themeMode, showFooter)
    }

    private fun renderViews(
        context: Context,
        maxRows: Int,
        items: JSONArray,
        meta: WidgetSnapshotMeta,
        stamp: String?,
        themeMode: WidgetThemeMode,
        showFooter: Boolean,
    ): RemoteViews {
        val tier = when {
            maxRows <= 2 -> 2
            maxRows <= 4 -> 4
            else -> 6
        }
        val layoutId = when (tier) {
            6 -> R.layout.assignment_widget_large
            4 -> R.layout.assignment_widget_medium
            else -> R.layout.assignment_widget
        }
        val views = RemoteViews(context.packageName, layoutId)
        val slots = rowSlots.take(tier)
        applyThemePalette(context, views, slots, themeMode)
        views.setTextViewText(
            R.id.widget_header,
            AssignmentWidgetLayoutPolicy.headerText(
                authenticated = meta.authenticated,
                rangeLabel = meta.rangeLabel,
                totalCount = meta.totalCount,
            ),
        )
        views.setTextViewText(R.id.widget_updated_at, stamp ?: "待同步")

        val homePendingIntent = createPendingIntent(
            context = context,
            requestCode = 0,
            deepLink = "studyassistant://assignments",
        )
        views.setOnClickPendingIntent(R.id.assignment_widget_root, homePendingIntent)
        views.setOnClickPendingIntent(R.id.widget_header_row, homePendingIntent)
        views.setOnClickPendingIntent(R.id.widget_footer, homePendingIntent)
        views.setOnClickPendingIntent(
            R.id.widget_refresh_button,
            if (meta.authenticated) createRefreshPendingIntent(context) else homePendingIntent,
        )

        if (!meta.authenticated || items.length() == 0) {
            val first = slots[0]
            views.setViewVisibility(first.containerId, View.VISIBLE)
            views.setTextViewText(
                first.titleId,
                if (!meta.authenticated) "尚未登录学习通" else "当前范围暂无作业",
            )
            views.setTextViewText(
                first.metaId,
                if (!meta.authenticated) "打开 App 登录并同步学习通" else "打开 App 同步学习通",
            )
            applyMetaTextColor(context, views, first.metaId, urgent = false, themeMode = themeMode)
            views.setOnClickPendingIntent(first.containerId, homePendingIntent)
            for (index in 1 until slots.size) {
                setRowVisibility(views, slots[index], View.GONE)
            }
            views.setViewVisibility(R.id.widget_footer, View.GONE)
            return views
        }

        val shownCount = minOf(maxRows, items.length())
        for (index in slots.indices) {
            val slot = slots[index]
            if (index >= shownCount) {
                setRowVisibility(views, slot, View.GONE)
                continue
            }
            val item = items.getJSONObject(index)
            val resolvedRemaining = remainingText(item)
            val urgent = AssignmentWidgetLayoutPolicy.isUrgent(
                urgencyLevel = item.optString("urgencyLevel"),
                remainingText = resolvedRemaining,
            )
            setRowVisibility(views, slot, View.VISIBLE)
            views.setTextViewText(slot.titleId, item.optString("title"))
            views.setTextViewText(slot.metaId, itemMeta(item, resolvedRemaining))
            applyMetaTextColor(context, views, slot.metaId, urgent = urgent, themeMode = themeMode)
            val rowPendingIntent = createPendingIntent(
                context = context,
                requestCode = index + 1,
                deepLink = item.optString("deepLinkUrl", "studyassistant://assignments"),
            )
            views.setOnClickPendingIntent(slot.containerId, rowPendingIntent)
        }

        val overflow = if (showFooter) {
            AssignmentWidgetLayoutPolicy.overflowText(
                totalCount = meta.totalCount,
                shownCount = shownCount,
            )
        } else {
            null
        }
        if (overflow != null) {
            views.setTextViewText(R.id.widget_footer, overflow)
            views.setViewVisibility(R.id.widget_footer, View.VISIBLE)
        } else {
            views.setViewVisibility(R.id.widget_footer, View.GONE)
        }
        return views
    }

    private fun setRowVisibility(views: RemoteViews, slot: WidgetRowIds, visibility: Int) {
        slot.dividerId?.let { views.setViewVisibility(it, visibility) }
        views.setViewVisibility(slot.containerId, visibility)
    }

    private fun applyThemePalette(
        context: Context,
        views: RemoteViews,
        slots: List<WidgetRowIds>,
        themeMode: WidgetThemeMode,
    ) {
        when (themeMode) {
            WidgetThemeMode.SYSTEM -> {
                views.setInt(
                    R.id.assignment_widget_root,
                    "setBackgroundResource",
                    R.drawable.assignment_widget_background,
                )
                views.setImageViewResource(R.id.widget_refresh_button, R.drawable.ic_widget_refresh)
                applyBackgroundColorRes(context, views, R.id.widget_header_divider, R.color.widget_border)
                applyTextColorRes(context, views, R.id.widget_header, R.color.widget_ink)
                applyTextColorRes(context, views, R.id.widget_updated_at, R.color.widget_muted)
                applyTextColorRes(context, views, R.id.widget_footer, R.color.widget_muted)
                for (slot in slots) {
                    applyTextColorRes(context, views, slot.titleId, R.color.widget_ink)
                    slot.dividerId?.let {
                        applyBackgroundColorRes(context, views, it, R.color.widget_divider)
                    }
                }
            }
            WidgetThemeMode.LIGHT -> {
                views.setInt(
                    R.id.assignment_widget_root,
                    "setBackgroundResource",
                    R.drawable.assignment_widget_background_light,
                )
                views.setImageViewResource(
                    R.id.widget_refresh_button,
                    R.drawable.ic_widget_refresh_light,
                )
                val ink = context.getColor(R.color.widget_light_ink)
                val muted = context.getColor(R.color.widget_light_muted)
                val border = context.getColor(R.color.widget_light_border)
                val divider = context.getColor(R.color.widget_light_divider)
                views.setInt(R.id.widget_header_divider, "setBackgroundColor", border)
                views.setTextColor(R.id.widget_header, ink)
                views.setTextColor(R.id.widget_updated_at, muted)
                views.setTextColor(R.id.widget_footer, muted)
                for (slot in slots) {
                    views.setTextColor(slot.titleId, ink)
                    slot.dividerId?.let { views.setInt(it, "setBackgroundColor", divider) }
                }
            }
            WidgetThemeMode.DARK -> {
                views.setInt(
                    R.id.assignment_widget_root,
                    "setBackgroundResource",
                    R.drawable.assignment_widget_background_dark,
                )
                views.setImageViewResource(
                    R.id.widget_refresh_button,
                    R.drawable.ic_widget_refresh_dark,
                )
                val ink = context.getColor(R.color.widget_dark_ink)
                val muted = context.getColor(R.color.widget_dark_muted)
                val border = context.getColor(R.color.widget_dark_border)
                val divider = context.getColor(R.color.widget_dark_divider)
                views.setInt(R.id.widget_header_divider, "setBackgroundColor", border)
                views.setTextColor(R.id.widget_header, ink)
                views.setTextColor(R.id.widget_updated_at, muted)
                views.setTextColor(R.id.widget_footer, muted)
                for (slot in slots) {
                    views.setTextColor(slot.titleId, ink)
                    slot.dividerId?.let { views.setInt(it, "setBackgroundColor", divider) }
                }
            }
        }
    }

    private fun applyMetaTextColor(
        context: Context,
        views: RemoteViews,
        viewId: Int,
        urgent: Boolean,
        themeMode: WidgetThemeMode,
    ) {
        when (themeMode) {
            WidgetThemeMode.SYSTEM -> applyTextColorRes(
                context,
                views,
                viewId,
                if (urgent) R.color.widget_urgent else R.color.widget_muted,
            )
            WidgetThemeMode.LIGHT -> views.setTextColor(
                viewId,
                context.getColor(
                    if (urgent) R.color.widget_light_urgent else R.color.widget_light_muted,
                ),
            )
            WidgetThemeMode.DARK -> views.setTextColor(
                viewId,
                context.getColor(
                    if (urgent) R.color.widget_dark_urgent else R.color.widget_dark_muted,
                ),
            )
        }
    }

    private fun applyTextColorRes(context: Context, views: RemoteViews, id: Int, color: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColor(id, "setTextColor", color)
        } else {
            views.setTextColor(id, context.getColor(color))
        }
    }

    private fun applyBackgroundColorRes(context: Context, views: RemoteViews, id: Int, color: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColor(id, "setBackgroundColor", color)
        } else {
            views.setInt(id, "setBackgroundColor", context.getColor(color))
        }
    }

    private fun createRefreshPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, AssignmentWidgetProvider::class.java)
            .setAction(ACTION_WIDGET_REFRESH)
        return PendingIntent.getBroadcast(
            context,
            REQUEST_CODE_REFRESH,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun createPendingIntent(
        context: Context,
        requestCode: Int,
        deepLink: String,
    ): PendingIntent {
        val intent = Intent(Intent.ACTION_VIEW, normalizeDeepLink(deepLink))
            .setPackage(context.packageName)
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun itemMeta(item: JSONObject, resolvedRemaining: String): String =
        AssignmentWidgetLayoutPolicy.formatItemMeta(
            deadlineText = item.optString("deadlineText"),
            resolvedRemaining = resolvedRemaining,
            courseName = item.optString("courseName"),
            deadlineSource = item.optString("deadlineSource"),
        )

    private fun remainingText(item: JSONObject): String {
        val fallback = item.optString("remainingText")
        val raw = item.optString("deadlineAt")
        if (raw.isEmpty() || raw == "null") return fallback
        val anchorAt = try {
            val instant = try {
                OffsetDateTime.parse(raw).toInstant()
            } catch (_: DateTimeParseException) {
                LocalDateTime.parse(raw).atZone(ZoneId.systemDefault()).toInstant()
            }
            instant.toEpochMilli()
        } catch (error: DateTimeException) {
            Log.w(TAG, "anchor_time_parse_failed:${error.javaClass.simpleName}")
            return fallback
        } catch (error: ArithmeticException) {
            Log.w(TAG, "anchor_time_out_of_range:${error.javaClass.simpleName}")
            return fallback
        }
        return AssignmentWidgetTimeText.remainingText(
            anchorAtMillis = anchorAt,
            eventKind = item.optString("eventKind", "deadline"),
            nowMillis = System.currentTimeMillis(),
            fallback = fallback,
        )
    }

    private fun normalizeDeepLink(target: String): Uri =
        Uri.parse(AssignmentWidgetLayoutPolicy.normalizeDeepLinkString(target))

    private fun loadItems(prefs: android.content.SharedPreferences): JSONArray {
        val raw = prefs.getString("assignment_snapshot", "[]") ?: "[]"
        return try {
            JSONArray(raw)
        } catch (error: JSONException) {
            Log.w(TAG, "snapshot_parse_failed:${error.javaClass.simpleName}")
            JSONArray()
        }
    }

    companion object {
        private const val TAG = "AssignmentWidgetProvider"
        private const val PREFS_NAME = "HomeWidgetPreferences"
        private const val KEY_THEME_MODE = "assignment_theme_mode"
        private const val REQUEST_CODE_REFRESH = 100
        internal const val ACTION_WIDGET_REFRESH =
            "com.example.studyassistant.action.WIDGET_REFRESH"

        fun clearForUnauthenticated(context: Context) {
            val saved = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putString("assignment_snapshot", "[]")
                .putBoolean("assignment_authenticated", false)
                .putInt("assignment_total_count", 0)
                .remove("assignment_snapshot_at")
                .commit()
            refreshAll(context)
            check(saved) { "小组件隐私状态保存失败" }
        }

        /**
         * Refreshes every active home-screen instance from saved preferences after
         * package replacement, boot reconciliation, or system time changes.
         */
        fun refreshAll(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, AssignmentWidgetProvider::class.java),
                )
                if (ids.isNotEmpty()) {
                    AssignmentWidgetProvider().onUpdate(context, manager, ids)
                }
            } catch (error: RuntimeException) {
                Log.w(TAG, "refresh_failed:${error.javaClass.simpleName}")
            }
        }
    }
}

internal enum class WidgetThemeMode {
    SYSTEM,
    LIGHT,
    DARK,
}

internal data class WidgetSnapshotMeta(
    val authenticated: Boolean,
    val rangeLabel: String,
    val totalCount: Int,
)

internal object AssignmentWidgetLayoutPolicy {
    fun resolveThemeMode(rawThemeMode: String?): WidgetThemeMode =
        when (rawThemeMode?.trim()?.lowercase()) {
            "light" -> WidgetThemeMode.LIGHT
            "dark" -> WidgetThemeMode.DARK
            else -> WidgetThemeMode.SYSTEM
        }
    fun effectiveHeightDp(isPortrait: Boolean, minHeightDp: Int, maxHeightDp: Int): Int {
        return if (isPortrait) {
            when {
                maxHeightDp > 0 -> maxHeightDp
                minHeightDp > 0 -> minHeightDp
                else -> 0
            }
        } else {
            when {
                minHeightDp > 0 -> minHeightDp
                maxHeightDp > 0 -> maxHeightDp
                else -> 0
            }
        }
    }

    fun tierForHeightDp(heightDp: Int): Int {
        val rows = visibleRowCount(heightDp, 1.0f)
        return when {
            rows <= 2 -> 2
            rows <= 4 -> 4
            else -> 6
        }
    }

    fun visibleRowCount(heightDp: Int, fontScale: Float): Int {
        if (heightDp <= 0) return 2
        val safeScale = safeFontScale(fontScale)
        return (6 downTo 2).firstOrNull {
            heightDp >= minimumHeightDp(it, safeScale)
        } ?: 1
    }

    fun canShowFooter(heightDp: Int, fontScale: Float): Boolean {
        if (heightDp <= 0) return true
        return heightDp >= minimumHeightDp(1, safeFontScale(fontScale))
    }

    fun minimumHeightDp(rows: Int, fontScale: Float): Float {
        val safeScale = safeFontScale(fontScale)
        // Account for the 48dp header/refresh chrome, 48dp minimum touch rows,
        // 12sp metadata/footer, and CJK line metrics at large font scales.
        // Fixed chrome: 4dp top + 1dp divider + 6dp footer gap + 8dp bottom = 19dp.
        val headerDp = maxOf(48f, 14f + 18f * safeScale)
        val chromeDp = 19f + headerDp + 18f * safeScale
        val rowDp = maxOf(49f, 12f + 36f * safeScale)
        return ceil(chromeDp + rows * rowDp)
    }

    private fun safeFontScale(fontScale: Float): Float =
        fontScale.takeIf { it.isFinite() && it > 0f } ?: 1.0f

    fun headerText(authenticated: Boolean, rangeLabel: String, totalCount: Int): String {
        if (!authenticated) return "课业手记 · 未登录"
        val label = rangeLabel.ifBlank { "待完成" }
        return "$label $totalCount 项"
    }

    fun overflowText(totalCount: Int, shownCount: Int): String? {
        val hidden = totalCount - shownCount
        return if (hidden > 0) "还有 $hidden 项未展示 · 点击查看全部" else null
    }

    fun isUrgent(urgencyLevel: String, remainingText: String): Boolean {
        if (remainingText == "已开考" ||
            remainingText.contains("已逾期") ||
            remainingText.contains("已截止")
        ) {
            return false
        }
        return urgencyLevel == "critical"
    }

    fun formatItemMeta(
        deadlineText: String,
        resolvedRemaining: String,
        courseName: String,
        deadlineSource: String = "official",
    ): String {
        val formattedDeadline = if (deadlineSource == "manual") {
            if (deadlineText.isNotEmpty()) "手动 $deadlineText" else "手动"
        } else {
            deadlineText
        }
        return listOf(formattedDeadline, resolvedRemaining, courseName)
            .filter { it.isNotEmpty() }
            .joinToString(" · ")
    }

    fun normalizeDeepLinkString(target: String): String {
        val trimmed = target.trim()
        if (trimmed.isEmpty() || trimmed.any { it.isISOControl() || it.isWhitespace() }) {
            return "studyassistant:///assignments"
        }
        if (trimmed == "studyassistant://assignments" ||
            trimmed == "studyassistant:///assignments"
        ) {
            return "studyassistant:///assignments"
        }
        val twoSlashPrefix = "studyassistant://assignments/"
        if (trimmed.startsWith(twoSlashPrefix)) {
            val suffix = trimmed.removePrefix(twoSlashPrefix)
            if (suffix.isNotEmpty() && suffix != "." && suffix != ".." && !suffix.contains('/')) {
                return "studyassistant:///assignments/$suffix"
            }
            return "studyassistant:///assignments"
        }
        val threeSlashPrefix = "studyassistant:///assignments/"
        if (trimmed.startsWith(threeSlashPrefix)) {
            val suffix = trimmed.removePrefix(threeSlashPrefix)
            if (suffix.isNotEmpty() && suffix != "." && suffix != ".." && !suffix.contains('/')) {
                return trimmed
            }
            return "studyassistant:///assignments"
        }
        return "studyassistant:///assignments"
    }

    fun resolveSnapshotMeta(
        hasAuthenticatedKey: Boolean,
        rawAuthenticated: Boolean,
        rawRangeLabel: String?,
        hasTotalCountKey: Boolean,
        rawTotalCount: Number?,
        snapshotLength: Int,
    ): WidgetSnapshotMeta {
        val authenticated = if (hasAuthenticatedKey) rawAuthenticated else true
        val rangeLabel = rawRangeLabel?.takeIf { it.isNotBlank() } ?: "待完成"
        val totalCount = if (!authenticated) {
            0
        } else if (hasTotalCountKey && rawTotalCount != null) {
            maxOf(rawTotalCount.toInt(), snapshotLength)
        } else {
            snapshotLength
        }
        return WidgetSnapshotMeta(
            authenticated = authenticated,
            rangeLabel = rangeLabel,
            totalCount = totalCount,
        )
    }
}

internal object AssignmentWidgetTimeText {
    private const val MILLIS_PER_DAY = 86_400_000L
    private val beijing = ZoneId.of("Asia/Shanghai")

    fun remainingText(
        anchorAtMillis: Long?,
        eventKind: String,
        nowMillis: Long,
        fallback: String,
    ): String {
        if (anchorAtMillis == null) return fallback
        val examStart = eventKind == "examStart"
        val remainingMillis = anchorAtMillis - nowMillis
        if (remainingMillis <= 0) return if (examStart) "已开考" else "已截止"
        val minutes = ceil(remainingMillis / 60000.0).toLong()
        val label = when {
            minutes < 60 -> "${minutes}分钟"
            remainingMillis < MILLIS_PER_DAY -> "${ceil(minutes / 60.0).toLong()}小时"
            else -> {
                val start = Instant.ofEpochMilli(nowMillis).atZone(beijing).toLocalDate()
                val end = Instant.ofEpochMilli(anchorAtMillis).atZone(beijing).toLocalDate()
                "${ChronoUnit.DAYS.between(start, end).coerceAtLeast(1)}天"
            }
        }
        return if (examStart) "距开考 $label" else label
    }
}
