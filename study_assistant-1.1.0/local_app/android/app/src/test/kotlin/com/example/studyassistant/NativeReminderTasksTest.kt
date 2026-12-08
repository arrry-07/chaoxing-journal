package com.example.studyassistant

import com.example.studyassistant.pigeon.FlutterError
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeReminderTasksTest {
    @Test
    fun executePigeonPreservesReminderHistoryExceptionErrorCode() {
        val tasks = NativeReminderTasks(
            worker = { runnable -> runnable.run() },
            dispatch = { action -> action() },
        )
        var capturedError: Throwable? = null
        tasks.executePigeon<Unit>({ result ->
            capturedError = result.exceptionOrNull()
        }) {
            throw ReminderHistoryException("stale_history_generation", "提醒历史代数已变更")
        }

        assertTrue(capturedError is FlutterError)
        val flutterError = capturedError as FlutterError
        assertEquals("stale_history_generation", flutterError.code)
        assertEquals("提醒历史代数已变更", flutterError.message)
        assertNull(flutterError.details)
    }

    @Test
    fun executePigeonMapsGenericExceptionToBackgroundReminderError() {
        val tasks = NativeReminderTasks(
            worker = { runnable -> runnable.run() },
            dispatch = { action -> action() },
        )
        var capturedError: Throwable? = null
        tasks.executePigeon<Unit>({ result ->
            capturedError = result.exceptionOrNull()
        }) {
            throw IllegalStateException("boom")
        }

        assertTrue(capturedError is FlutterError)
        val flutterError = capturedError as FlutterError
        assertEquals("background_reminder_error", flutterError.code)
        assertEquals("boom", flutterError.message)
        assertNull(flutterError.details)
    }
}
