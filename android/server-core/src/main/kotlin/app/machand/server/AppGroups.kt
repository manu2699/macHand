package app.machand.server

/**
 * The tabs of the phone's Choose apps page (006/008): what kind of app each one is, and whether it is one of the
 * essentials the page recommends. Pure, so the JVM tests can check it; the phone passes in what Android knows
 * about the app ([Hint] from `ApplicationInfo.category`, whether it is a system app, whether it posted lately).
 */
object AppGroups {
    enum class Group(val label: String) {
        Messaging("Messaging"), Social("Social"), Work("Work & email"), Other("Shopping & other"), System("System"),
    }

    /** What `ApplicationInfo.category` says, folded to what the tabs need. */
    enum class Hint { Social, Productivity, News, Other }

    /** Why an app is recommended: shown under its name on the Essentials tab. */
    enum class Reason(val label: String) {
        Messaging("Messaging"), Calls("Calls"), Email("Email"), Calendar("Calendar"),
        DirectMessages("Direct messages"), WorkChat("Work chat"), Banking("Banking"),
    }

    private val messaging = setOf(
        "com.whatsapp", "com.whatsapp.w4b", "org.telegram.messenger", "org.telegram.messenger.web", "org.thoughtcrime.securesms",
        "com.google.android.apps.messaging", "com.samsung.android.messaging", "com.android.mms", "com.facebook.orca",
        "com.viber.voip", "jp.naver.line.android", "com.tencent.mm", "com.discord", "com.kakao.talk", "im.vector.app",
        "com.google.android.apps.dynamite", "com.skype.raider",
    )
    private val calls = setOf(
        "com.google.android.dialer", "com.samsung.android.dialer", "com.android.dialer", "com.samsung.android.incallui",
        "com.truecaller", "com.google.android.apps.tachyon",
    )
    private val email = setOf(
        "com.google.android.gm", "com.microsoft.office.outlook", "com.samsung.android.email.provider", "com.yahoo.mobile.client.android.mail",
        "ch.protonmail.android", "me.proton.android.mail", "com.readdle.spark", "com.fastmail.app",
    )
    private val calendar = setOf(
        "com.google.android.calendar", "com.samsung.android.calendar", "com.microsoft.office.outlook.calendar",
    )
    private val work = setOf(
        "com.slack", "com.microsoft.teams", "com.google.android.apps.docs", "com.google.android.apps.meetings",
        "us.zoom.videomeetings", "com.atlassian.android.jira.core", "com.linear", "com.notion.id", "com.asana.app",
        "com.microsoft.office.officehubrow", "com.todoist", "com.trello",
    )
    private val social = setOf(
        "com.instagram.android", "com.instagram.barcelona", "com.facebook.katana", "com.facebook.lite", "com.twitter.android",
        "com.snapchat.android", "com.reddit.frontpage", "com.linkedin.android", "com.google.android.youtube",
        "com.zhiliaoapp.musically", "com.ss.android.ugc.trill", "com.pinterest", "com.tumblr", "org.joinmastodon.android",
        "xyz.blueskyweb.app", "com.bereal.ft", "tv.twitch.android.app", "com.quora.android",
    )
    /** Package-name pieces that mark a bank or payments app (their one-time codes and alerts are worth seeing). */
    private val banking = listOf(
        "bank", ".upi", "paytm", "phonepe", "nbu.paisa", "sbi.", "hdfc", "icici", "axisbank", "axis.mobile", "kotak", "chase", "wellsfargo",
        "revolut", "monzo", "transferwise", "paypal", "venmo", "squareup.cash", "amex", "citibank", "citi.mobile", "barclays", "starling",
    )

    fun isBanking(pkg: String): Boolean = banking.any { pkg.contains(it, ignoreCase = true) }

    fun group(pkg: String, hint: Hint, system: Boolean): Group = when {
        pkg in messaging || pkg in calls -> Group.Messaging
        pkg in email || pkg in calendar || pkg in work -> Group.Work
        pkg in social -> Group.Social
        pkg in NotificationRules.QUIET_BY_DEFAULT || system -> Group.System
        hint == Hint.Social -> Group.Social
        hint == Hint.Productivity -> Group.Work
        else -> Group.Other
    }

    /**
     * Why [pkg] is an essential, or null. The suggested list (on by default) is always essential; banks count only
     * when they have posted lately, so a payments app that never notifies is not pushed on the owner.
     */
    fun essential(pkg: String, postedRecently: Boolean): Reason? = when {
        pkg in calls -> Reason.Calls
        pkg in coreMessaging || (pkg in messaging && postedRecently) -> Reason.Messaging
        pkg == "com.instagram.android" -> Reason.DirectMessages
        pkg in email -> Reason.Email
        pkg in calendar -> Reason.Calendar
        pkg in NotificationRules.SUGGESTED -> Reason.WorkChat
        isBanking(pkg) && postedRecently -> Reason.Banking
        else -> null
    }

    /** Messaging apps recommended whether or not they posted lately. */
    private val coreMessaging = setOf(
        "com.whatsapp", "com.whatsapp.w4b", "org.telegram.messenger", "org.thoughtcrime.securesms",
        "com.google.android.apps.messaging", "com.samsung.android.messaging", "com.android.mms",
    )
}
