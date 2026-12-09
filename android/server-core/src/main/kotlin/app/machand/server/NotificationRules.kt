package app.machand.server

import app.andmac.proto.NotificationApp
import app.andmac.proto.NotificationAppList
import app.andmac.proto.NotificationPrefsRequest

/**
 * Which apps' notifications go to the Mac (008): only chosen apps, plus a built-in suggested list. Pure, so the JVM
 * tests can check the rules and the one-time migration from 006's "everything unless switched off".
 */
data class NotificationRules(
    /** Switched on by the owner (or by the migration). */
    val on: Set<String> = emptySet(),
    /** Switched off by the owner: wins over the suggested list. */
    val off: Set<String> = emptySet(),
    /** An app with no rule of its own is mirrored. 008: false. */
    val newAppsOn: Boolean = false,
    /** Calls are shown on the Mac; not subject to the per-app rules. */
    val callsEnabled: Boolean = true,
) {
    fun allows(pkg: String): Boolean = when {
        pkg in on -> true
        pkg in off -> false
        pkg in SUGGESTED -> true
        else -> newAppsOn && pkg !in QUIET_BY_DEFAULT
    }

    /** What a [NotificationPrefsRequest] changes: app rules, `new_apps_on` and `calls_enabled`. The mirror switch is not a rule. */
    fun apply(request: NotificationPrefsRequest): NotificationRules {
        var r = this
        for (rule in request.rules) {
            r = if (rule.enabled) r.copy(on = r.on + rule.package_name, off = r.off - rule.package_name)
            else r.copy(on = r.on - rule.package_name, off = r.off + rule.package_name)
        }
        if (request.set_new_apps_on) r = r.copy(newAppsOn = request.new_apps_on)
        if (request.set_calls_enabled) r = r.copy(callsEnabled = request.calls_enabled)
        return r
    }

    /** The list the Mac and the phone's own screen show: every [installed] app (package to label), switched or not. */
    fun list(installed: List<Pair<String, String>>, mirrorEnabled: Boolean) = NotificationAppList(
        mirror_enabled = mirrorEnabled,
        apps = installed.map { (pkg, name) -> NotificationApp(package_name = pkg, name = name, enabled = allows(pkg), suggested = pkg in SUGGESTED) },
        new_apps_on = newAppsOn,
        calls_enabled = callsEnabled,
    )

    companion object {
        /** Messaging, mail, work chat, and the dialers (for missed calls). */
        val SUGGESTED = setOf(
            "com.whatsapp", "com.whatsapp.w4b", "org.telegram.messenger", "org.thoughtcrime.securesms",
            "com.google.android.apps.messaging", "com.samsung.android.messaging",
            "com.google.android.gm", "com.microsoft.office.outlook",
            "com.slack", "com.microsoft.teams",
            "com.google.android.dialer", "com.samsung.android.dialer",
        )

        /** Never mirrored on the strength of "new apps on": the system's own chatter. */
        val QUIET_BY_DEFAULT = setOf("android", "com.android.systemui")

        /** The version of the rules' meaning. 0 = 006 (everything unless off); 1 = 008 (only chosen apps). */
        const val VERSION = 1

        /**
         * The one-time move from 006 to 008: `new_apps_on` goes false, every explicit off stays off, and what is
         * on is the explicit ons plus the suggested apps that are installed. Apps that were on only by default
         * become off.
         */
        fun migrate(on: Set<String>, off: Set<String>, installed: Set<String>, callsEnabled: Boolean = true) = NotificationRules(
            on = (on + SUGGESTED.filter { it in installed }) - off,
            off = off,
            newAppsOn = false,
            callsEnabled = callsEnabled,
        )
    }
}
