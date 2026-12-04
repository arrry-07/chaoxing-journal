package com.example.studyassistant

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Keeps old notification PendingIntents usable across in-place upgrades.
 * Published notifications have opened [ReminderClickActivity] since v1.6.72+54.
 *
 * Retire this receiver after the stable channel reaches 1.99.0 or later,
 * at least two more formal releases ship, and 30 days elapse from promotion.
 * First move the three Intent constants verbatim to the activity or router
 * and update all callers and tests.
 */
class ReminderClickReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_CLICK) return
        ReminderClickRouter.launch(
            context,
            ReminderClickRouter.resolve(
                context,
                intent.getStringExtra(EXTRA_ACCOUNT_HASH),
                intent.getStringExtra(EXTRA_ASSIGNMENT_ID),
            ),
        )
    }

    companion object {
        const val ACTION_CLICK =
            "com.example.studyassistant.action.ASSIGNMENT_NOTIFICATION_CLICK"
        const val EXTRA_ACCOUNT_HASH = "accountHash"
        const val EXTRA_ASSIGNMENT_ID = "assignmentId"
    }
}
