package app.machand.server

import app.andmac.proto.NotificationApp
import app.andmac.proto.NotificationPrefsRequest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NotificationRulesTest {
    @Test
    fun onlyChosenAndSuggestedAppsAreMirrored() {
        val r = NotificationRules()
        assertTrue(r.allows("com.whatsapp"))
        assertFalse(r.allows("com.example.game"))
        assertFalse(r.allows("android"))
        val chosen = r.apply(NotificationPrefsRequest(rules = listOf(NotificationApp(package_name = "com.example.game", enabled = true))))
        assertTrue(chosen.allows("com.example.game"))
        // An explicit off beats the suggested list.
        val muted = r.apply(NotificationPrefsRequest(rules = listOf(NotificationApp(package_name = "com.whatsapp", enabled = false))))
        assertFalse(muted.allows("com.whatsapp"))
    }

    @Test
    fun newAppsOnTurnsBackTheOldDefaultExceptTheSystem() {
        val r = NotificationRules(newAppsOn = true)
        assertTrue(r.allows("com.example.game"))
        assertFalse(r.allows("com.android.systemui"))
        assertFalse(r.copy(off = setOf("com.example.game")).allows("com.example.game"))
    }

    @Test
    fun prefsFieldsRoundTripThroughTheRequest() {
        val r = NotificationRules().apply(NotificationPrefsRequest(set_new_apps_on = true, new_apps_on = true, set_calls_enabled = true, calls_enabled = false))
        assertTrue(r.newAppsOn)
        assertFalse(r.callsEnabled)
        // A request that sets nothing leaves everything as it was.
        assertEquals(r, r.apply(NotificationPrefsRequest(new_apps_on = false, calls_enabled = true)))
        val list = r.list(listOf("com.whatsapp" to "WhatsApp", "com.example.game" to "Game"), mirrorEnabled = true)
        assertTrue(list.new_apps_on)
        assertFalse(list.calls_enabled)
        assertEquals(listOf(true, true), list.apps.map { it.enabled })
        assertEquals(listOf(true, false), list.apps.map { it.suggested })
    }

    @Test
    fun migrationKeepsOffsKeepsOnsAndTurnsOnSuggestedInstalledApps() {
        val installed = setOf("com.whatsapp", "com.google.android.gm", "org.telegram.messenger", "com.example.game", "com.example.bank")
        val m = NotificationRules.migrate(
            on = setOf("com.example.game"),
            off = setOf("org.telegram.messenger", "com.example.noisy"),
            installed = installed,
        )
        assertFalse(m.newAppsOn)
        assertTrue(m.allows("com.example.game"))        // was explicitly on
        assertTrue(m.allows("com.whatsapp"))            // suggested and installed
        assertTrue(m.allows("com.google.android.gm"))
        assertFalse(m.allows("org.telegram.messenger")) // explicit off wins
        assertFalse(m.allows("com.example.bank"))       // was on only by default
        assertEquals(setOf("org.telegram.messenger", "com.example.noisy"), m.off)
        assertEquals(setOf("com.example.game", "com.whatsapp", "com.google.android.gm"), m.on)
    }
}
