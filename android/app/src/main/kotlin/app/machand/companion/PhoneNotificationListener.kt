package app.machand.companion

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/** The system hands every notification of the phone to this once the owner has granted Notification Access (006). */
class PhoneNotificationListener : NotificationListenerService() {
    override fun onCreate() {
        super.onCreate()
        NotificationHub.start(this)
    }

    override fun onListenerConnected() = NotificationHub.connected(this)

    override fun onListenerDisconnected() = NotificationHub.disconnected()

    override fun onNotificationPosted(sbn: StatusBarNotification, rankingMap: RankingMap) {
        val ranking = Ranking()
        val importance = if (rankingMap.getRanking(sbn.key, ranking)) ranking.importance else android.app.NotificationManager.IMPORTANCE_DEFAULT
        runCatching { NotificationHub.posted(sbn, importance) }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification, rankingMap: RankingMap, reason: Int) {
        NotificationHub.removed(sbn.key)
    }
}
