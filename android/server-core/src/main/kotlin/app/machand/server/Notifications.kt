package app.machand.server

import app.andmac.proto.CallActionRequest
import app.andmac.proto.Event
import app.andmac.proto.ItemResult
import app.andmac.proto.NotificationActionRequest
import app.andmac.proto.NotificationAppList
import app.andmac.proto.NotificationPrefsRequest
import app.andmac.proto.NotificationState

/** The phone's notifications as the server sees them (006). Implemented on Android; [NoNotifications] elsewhere. */
interface NotificationBridge {
    /**
     * Starts sending [Event]s that carry notifications (posted, removed, access) to [onEvent], after first handing
     * over what was queued while no Mac listened. Close to stop.
     */
    fun subscribe(onEvent: (Event) -> Unit): AutoCloseable

    fun state(): NotificationState
    fun act(request: NotificationActionRequest): List<ItemResult>
    fun apps(): NotificationAppList
    fun setPrefs(request: NotificationPrefsRequest): NotificationAppList

    /** Asks the owner, on the phone, to turn Notification Access back on. */
    fun requestAccess()

    /** Answers, declines or hangs up a call on the phone (008). `error` non-empty = nothing happened. */
    fun callAction(request: CallActionRequest): ItemResult = ItemResult(id = request.key, error = "calls are not available")
}

object NoNotifications : NotificationBridge {
    override fun subscribe(onEvent: (Event) -> Unit) = AutoCloseable { }
    override fun state() = NotificationState()
    override fun act(request: NotificationActionRequest) = emptyList<ItemResult>()
    override fun apps() = NotificationAppList()
    override fun setPrefs(request: NotificationPrefsRequest) = NotificationAppList()
    override fun requestAccess() {}
}

/** Merges notification news into one event, so a burst is one frame. */
fun Event.mergedWith(other: Event): Event = copy(
    notifications_posted = notifications_posted + other.notifications_posted,
    notifications_removed = notifications_removed + other.notifications_removed,
    clipboard = clipboard + other.clipboard,
    drops_offered = drops_offered + other.drops_offered,
    drops_withdrawn = drops_withdrawn + other.drops_withdrawn,
    calls = calls + other.calls,
    battery_percent = if (other.battery_percent != 0) other.battery_percent else battery_percent,
    file_sharing = if (other.file_sharing != app.andmac.proto.FileSharingState.FILE_SHARING_UNKNOWN) other.file_sharing else file_sharing,
    notification_access = if (other.notification_access != app.andmac.proto.NotificationAccess.NOTIFICATION_ACCESS_UNKNOWN)
        other.notification_access else notification_access,
)
