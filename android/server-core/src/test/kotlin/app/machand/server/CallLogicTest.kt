package app.machand.server

import app.andmac.proto.CallAction
import app.andmac.proto.CallState
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CallLogicTest {
    @Test
    fun stateComesFromTheCallTypeThenFromTheFullScreenIntent() {
        assertEquals(CallState.CALL_STATE_RINGING, CallLogic.stateOf(1, false))
        assertEquals(CallState.CALL_STATE_RINGING, CallLogic.stateOf(3, false))
        assertEquals(CallState.CALL_STATE_ONGOING, CallLogic.stateOf(2, true))
        assertEquals(CallState.CALL_STATE_RINGING, CallLogic.stateOf(0, true))
        assertEquals(CallState.CALL_STATE_ONGOING, CallLogic.stateOf(0, false))
    }

    @Test
    fun callerIsThePersonElseTheTitleAndNumberOnlyWhenSeparate() {
        assertEquals("Ann Lee", CallLogic.callerOf("Ann Lee", "Incoming call"))
        assertEquals("+44 20 7946 0958", CallLogic.callerOf(null, "+44 20 7946 0958"))
        assertEquals("", CallLogic.numberIn("+44 20 7946 0958", "Incoming call", "+44 20 7946 0958"))
        assertEquals("+44 20 7946 0958", CallLogic.numberIn("Ann Lee", "Incoming call · +44 20 7946 0958"))
        assertEquals("", CallLogic.numberIn("Ann Lee", "Incoming call", null))
    }

    @Test
    fun actionsAreFoundByTitleAsALastResort() {
        assertTrue(CallLogic.matchesTitle(CallAction.CALL_ACTION_ANSWER, " Answer "))
        assertTrue(CallLogic.matchesTitle(CallAction.CALL_ACTION_DECLINE, "DECLINE"))
        assertTrue(CallLogic.matchesTitle(CallAction.CALL_ACTION_HANG_UP, "Hang up"))
        assertTrue(CallLogic.matchesTitle(CallAction.CALL_ACTION_HANG_UP, "End call"))
        assertFalse(CallLogic.matchesTitle(CallAction.CALL_ACTION_ANSWER, "Decline"))
        assertFalse(CallLogic.matchesTitle(CallAction.CALL_ACTION_UNKNOWN, "Answer"))
        assertEquals(CallAction.CALL_ACTION_DECLINE, CallLogic.endAction(CallState.CALL_STATE_RINGING))
        assertEquals(CallAction.CALL_ACTION_HANG_UP, CallLogic.endAction(CallState.CALL_STATE_ONGOING))
    }
}
