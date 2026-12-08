package com.example.studyassistant

import android.os.Build
import android.provider.Settings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PermissionSettingsIntentsTest {
    private val pkg = "com.example.studyassistant"
    private val flattenedListener = "$pkg/com.example.studyassistant.ChaoxingNotificationListener"

    @Test
    fun legacySuccessExcludesAppDetailsFallbackAndUnavailable() {
        assertTrue(PermissionSettingsIntents.isLegacySuccess(SettingsOpenOutcome.DIRECT))
        assertTrue(PermissionSettingsIntents.isLegacySuccess(SettingsOpenOutcome.LIST_FALLBACK))
        assertFalse(PermissionSettingsIntents.isLegacySuccess(SettingsOpenOutcome.APP_DETAILS_FALLBACK))
        assertFalse(PermissionSettingsIntents.isLegacySuccess(SettingsOpenOutcome.UNAVAILABLE))
    }

    @Test
    fun batterySettingsPreferAppDetailsThenBatteryListAndNeverDirectRequest() {
        val attempts = mutableListOf<SettingsIntentSpec>()
        val firstOutcome = PermissionSettingsIntents.openBatterySettings(pkg) { spec ->
            attempts.add(spec)
            true
        }
        assertEquals(SettingsOpenOutcome.APP_DETAILS_FALLBACK, firstOutcome)
        assertEquals(1, attempts.size)
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, attempts[0].action)
        assertEquals("package:$pkg", attempts[0].dataUri)

        attempts.clear()
        val fallbackOutcome = PermissionSettingsIntents.openBatterySettings(pkg) { spec ->
            attempts.add(spec)
            spec.action == Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
        }
        assertEquals(SettingsOpenOutcome.LIST_FALLBACK, fallbackOutcome)
        assertEquals(
            listOf(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
            ),
            attempts.map { it.action },
        )
        assertTrue(
            attempts.none { it.action == Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS },
        )

        val unavailableOutcome = PermissionSettingsIntents.openBatterySettings(pkg) { false }
        assertEquals(SettingsOpenOutcome.UNAVAILABLE, unavailableOutcome)
    }

    @Test
    fun notificationListenerDetailUsesFlattenedComponentNameOnApi30Plus() {
        val attempts = mutableListOf<SettingsIntentSpec>()
        val direct = PermissionSettingsIntents.openNotificationListenerSettings(
            sdkInt = Build.VERSION_CODES.R,
            packageName = pkg,
            flattenedComponentName = flattenedListener,
        ) { spec ->
            attempts.add(spec)
            true
        }
        assertEquals(SettingsOpenOutcome.DIRECT, direct)
        assertEquals(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS, attempts.single().action)
        assertEquals(
            flattenedListener,
            attempts.single().extras[Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME],
        )

        attempts.clear()
        val listFallback = PermissionSettingsIntents.openNotificationListenerSettings(
            sdkInt = Build.VERSION_CODES.R,
            packageName = pkg,
            flattenedComponentName = flattenedListener,
        ) { spec ->
            attempts.add(spec)
            spec.action == Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
        }
        assertEquals(SettingsOpenOutcome.LIST_FALLBACK, listFallback)
        assertEquals(
            listOf(
                Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS,
                Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS,
            ),
            attempts.map { it.action },
        )

        attempts.clear()
        val preApi30 = PermissionSettingsIntents.openNotificationListenerSettings(
            sdkInt = Build.VERSION_CODES.Q,
            packageName = pkg,
            flattenedComponentName = flattenedListener,
        ) { spec ->
            attempts.add(spec)
            spec.action == Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
        }
        assertEquals(SettingsOpenOutcome.LIST_FALLBACK, preApi30)
        assertEquals(
            listOf(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS),
            attempts.map { it.action },
        )
    }
}
