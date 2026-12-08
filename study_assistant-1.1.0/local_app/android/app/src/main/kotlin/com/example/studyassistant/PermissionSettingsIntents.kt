package com.example.studyassistant

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

enum class SettingsOpenOutcome(val wireValue: String) {
    DIRECT("direct"),
    LIST_FALLBACK("listFallback"),
    APP_DETAILS_FALLBACK("appDetailsFallback"),
    UNAVAILABLE("unavailable"),
}

data class SettingsIntentSpec(
    val action: String,
    val dataUri: String? = null,
    val extras: Map<String, String> = emptyMap(),
)

object PermissionSettingsIntents {
    fun isLegacySuccess(outcome: SettingsOpenOutcome): Boolean =
        outcome == SettingsOpenOutcome.DIRECT ||
            outcome == SettingsOpenOutcome.LIST_FALLBACK

    fun appDetailsSpec(packageName: String): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            dataUri = "package:$packageName",
        )

    fun appNotificationSpec(packageName: String): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_APP_NOTIFICATION_SETTINGS,
            extras = mapOf(Settings.EXTRA_APP_PACKAGE to packageName),
        )

    fun exactAlarmSpec(packageName: String): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
            dataUri = "package:$packageName",
        )

    fun notificationChannelSpec(
        packageName: String,
        channelId: String,
    ): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS,
            extras = mapOf(
                Settings.EXTRA_APP_PACKAGE to packageName,
                Settings.EXTRA_CHANNEL_ID to channelId,
            ),
        )

    fun batteryOptimizationListSpec(): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
        )

    fun notificationListenerDetailSpec(
        flattenedComponentName: String,
    ): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS,
            extras = mapOf(
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME to flattenedComponentName,
            ),
        )

    fun notificationListenerListSpec(): SettingsIntentSpec =
        SettingsIntentSpec(
            action = Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS,
        )

    fun openNotificationSettings(
        sdkInt: Int,
        packageName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome {
        if (sdkInt >= Build.VERSION_CODES.O &&
            launcher(appNotificationSpec(packageName))
        ) {
            return SettingsOpenOutcome.DIRECT
        }
        return openAppDetailsFallback(packageName, launcher)
    }

    fun openExactAlarmSettings(
        sdkInt: Int,
        packageName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome {
        if (sdkInt >= Build.VERSION_CODES.S &&
            launcher(exactAlarmSpec(packageName))
        ) {
            return SettingsOpenOutcome.DIRECT
        }
        return openAppDetailsFallback(packageName, launcher)
    }

    fun openNotificationChannelSettings(
        sdkInt: Int,
        packageName: String,
        channelId: String?,
        hasChannel: (String) -> Boolean,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome {
        if (sdkInt >= Build.VERSION_CODES.O && !channelId.isNullOrBlank()) {
            if (hasChannel(channelId) &&
                launcher(notificationChannelSpec(packageName, channelId))
            ) {
                return SettingsOpenOutcome.DIRECT
            }
            if (launcher(appNotificationSpec(packageName))) {
                return SettingsOpenOutcome.LIST_FALLBACK
            }
        }
        return openAppDetailsFallback(packageName, launcher)
    }

    fun openBatterySettings(
        packageName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome {
        if (launcher(appDetailsSpec(packageName))) {
            return SettingsOpenOutcome.APP_DETAILS_FALLBACK
        }
        if (launcher(batteryOptimizationListSpec())) {
            return SettingsOpenOutcome.LIST_FALLBACK
        }
        return SettingsOpenOutcome.UNAVAILABLE
    }

    fun openNotificationListenerSettings(
        sdkInt: Int,
        packageName: String,
        flattenedComponentName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome {
        if (sdkInt >= Build.VERSION_CODES.R &&
            launcher(notificationListenerDetailSpec(flattenedComponentName))
        ) {
            return SettingsOpenOutcome.DIRECT
        }
        if (launcher(notificationListenerListSpec())) {
            return SettingsOpenOutcome.LIST_FALLBACK
        }
        return openAppDetailsFallback(packageName, launcher)
    }

    fun openAppSettings(
        packageName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome =
        if (launcher(appDetailsSpec(packageName))) {
            SettingsOpenOutcome.DIRECT
        } else {
            SettingsOpenOutcome.UNAVAILABLE
        }

    private fun openAppDetailsFallback(
        packageName: String,
        launcher: (SettingsIntentSpec) -> Boolean,
    ): SettingsOpenOutcome =
        if (launcher(appDetailsSpec(packageName))) {
            SettingsOpenOutcome.APP_DETAILS_FALLBACK
        } else {
            SettingsOpenOutcome.UNAVAILABLE
        }

    fun toIntent(spec: SettingsIntentSpec): Intent {
        val intent = Intent(spec.action)
        spec.dataUri?.let { intent.setData(Uri.parse(it)) }
        for ((key, value) in spec.extras) {
            intent.putExtra(key, value)
        }
        return intent
    }
}
