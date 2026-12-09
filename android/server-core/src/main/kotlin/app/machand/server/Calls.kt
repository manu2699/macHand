package app.machand.server

import app.andmac.proto.CallAction
import app.andmac.proto.CallState

/** What 008 says about reading a call out of a notification, as pure functions (the phone's hub calls them; the JVM tests check them). */
object CallLogic {
    /** `Notification.EXTRA_CALL_TYPE` values (API 31). */
    const val TYPE_INCOMING = 1
    const val TYPE_ONGOING = 2
    const val TYPE_SCREENING = 3

    /** [callType] is 0 when the notification has none. Without it, a full-screen intent means it is ringing. */
    fun stateOf(callType: Int, hasFullScreenIntent: Boolean): CallState = when (callType) {
        TYPE_INCOMING, TYPE_SCREENING -> CallState.CALL_STATE_RINGING
        TYPE_ONGOING -> CallState.CALL_STATE_ONGOING
        else -> if (hasFullScreenIntent) CallState.CALL_STATE_RINGING else CallState.CALL_STATE_ONGOING
    }

    /** The caller: the person's name, else the title. */
    fun callerOf(personName: String?, title: String): String = personName?.takeIf { it.isNotBlank() } ?: title

    private val NUMBER = Regex("""\+?\d[\d\s().-]{5,}\d""")

    /** A phone number the notification shows apart from the [caller]; empty when there is none or it is the caller. */
    fun numberIn(caller: String, vararg texts: String?): String {
        val digits = caller.filter { it.isDigit() }
        for (t in texts) {
            val m = NUMBER.find(t.orEmpty())?.value?.trim() ?: continue
            if (m.filter { it.isDigit() } != digits) return m
        }
        return ""
    }

    private val ANSWER = listOf("answer", "accept")
    private val DECLINE = listOf("decline", "reject", "dismiss")
    private val HANG_UP = listOf("hang up", "hangup", "end call", "end")

    /** The last resort for finding a notification action: its title, case ignored. */
    fun matchesTitle(action: CallAction, title: String): Boolean {
        val t = title.trim().lowercase()
        val words = when (action) {
            CallAction.CALL_ACTION_ANSWER -> ANSWER
            CallAction.CALL_ACTION_DECLINE -> DECLINE
            CallAction.CALL_ACTION_HANG_UP -> HANG_UP
            else -> return false
        }
        return t in words
    }

    /** The action to ask for in this state: ringing declines, ongoing hangs up. */
    fun endAction(state: CallState) =
        if (state == CallState.CALL_STATE_RINGING) CallAction.CALL_ACTION_DECLINE else CallAction.CALL_ACTION_HANG_UP
}
