package app.machand.server

import app.machand.server.AppGroups.Group
import app.machand.server.AppGroups.Hint
import app.machand.server.AppGroups.Reason
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class AppGroupsTest {
    @Test
    fun curatedPackagesWinOverAndroidsCategoryAndTheSystemFlag() {
        // Samsung Messages and the dialer are system apps, but they belong with messaging.
        assertEquals(Group.Messaging, AppGroups.group("com.samsung.android.messaging", Hint.Other, system = true))
        assertEquals(Group.Messaging, AppGroups.group("com.samsung.android.dialer", Hint.Other, system = true))
        // WhatsApp calls itself social; it is messaging here.
        assertEquals(Group.Messaging, AppGroups.group("com.whatsapp", Hint.Social, system = false))
        assertEquals(Group.Social, AppGroups.group("com.instagram.android", Hint.Other, system = false))
        assertEquals(Group.Work, AppGroups.group("com.google.android.gm", Hint.Productivity, system = true))
    }

    @Test
    fun unknownAppsFallBackToTheSystemFlagThenTheCategory() {
        assertEquals(Group.System, AppGroups.group("com.sec.android.app.clockpackage", Hint.Productivity, system = true))
        assertEquals(Group.System, AppGroups.group("android", Hint.Other, system = false))
        assertEquals(Group.Social, AppGroups.group("com.example.forum", Hint.Social, system = false))
        assertEquals(Group.Work, AppGroups.group("com.example.notes", Hint.Productivity, system = false))
        assertEquals(Group.Other, AppGroups.group("com.example.shop", Hint.Other, system = false))
    }

    @Test
    fun essentialsAreMessagingCallsMailCalendarAndBanksThatPostedLately() {
        assertEquals(Reason.Messaging, AppGroups.essential("com.whatsapp", postedRecently = false))
        assertEquals(Reason.Calls, AppGroups.essential("com.google.android.dialer", postedRecently = false))
        assertEquals(Reason.Email, AppGroups.essential("com.google.android.gm", postedRecently = false))
        assertEquals(Reason.Calendar, AppGroups.essential("com.google.android.calendar", postedRecently = false))
        assertEquals(Reason.DirectMessages, AppGroups.essential("com.instagram.android", postedRecently = false))
        assertEquals(Reason.WorkChat, AppGroups.essential("com.slack", postedRecently = false))
        // A quiet chat app or bank is not pushed; one that notifies is.
        assertNull(AppGroups.essential("com.discord", postedRecently = false))
        assertEquals(Reason.Messaging, AppGroups.essential("com.discord", postedRecently = true))
        assertNull(AppGroups.essential("com.snapwork.hdfc", postedRecently = false))
        assertEquals(Reason.Banking, AppGroups.essential("com.snapwork.hdfc", postedRecently = true))
        assertNull(AppGroups.essential("com.reddit.frontpage", postedRecently = true))
    }

    @Test
    fun everySuggestedAppIsAnEssential() {
        NotificationRules.SUGGESTED.forEach { kotlin.test.assertNotNull(AppGroups.essential(it, postedRecently = false), it) }
    }
}
