# 006 — Notifications mirror

- **Status:** Accepted (Phase 3, first item)
- **Date:** 2026-12-09
- **Scope:** Showing the phone's notifications on the Mac, and acting on them from there.

## Decision

### Phone (Android companion)
- A `NotificationListenerService` (`PhoneNotificationListener`) feeds `NotificationHub`, which the server reads
  through the `NotificationBridge` interface in `server-core` (so the server stays testable on a JVM).
- **Access** is Notification Access, granted by the owner on a system screen (an app cannot grant it). Home
  shows a card with "Open settings" until it is granted. A `ContentObserver` on `enabled_notification_listeners`
  notices a revoke; the phone then posts a tap-to-fix notification and sends `NOTIFICATION_ACCESS_REVOKED` to
  the Mac. After a reinstall the hub calls `requestRebind` so the listener comes back without a trip to Settings.
- **What is mirrored:** not ongoing / foreground-service / group-summary notifications, not media, progress,
  service, system or status categories, nothing below `IMPORTANCE_DEFAULT` (silent), not this app's own, no
  empty ones. Per-app switches are kept on the phone (explicit on/off sets; default is on, except `android` and
  `systemui`). The Mac edits the same rules through `/notifications/prefs`: there is one source of truth.
- **Queue:** while no Mac has an event stream open, up to 50 notifications wait for 10 minutes in memory (oldest
  dropped first, a repost of the same key replaces). The next stream gets them in its first frame, marked
  `replayed`. Dismissed-on-phone entries leave the queue.
- **Actions** (`POST /notifications/action`): dismiss = `cancelNotification`; reply = fire the notification's
  own `RemoteInput` action with the text; open = fire its content intent (with the Android 14 background
  activity start opt-in).

### Protocol (`proto/andmac.proto`, capability `notifications`)
- Phone → Mac, on the existing `/events` stream (001): `Event.notifications_posted`, `notifications_removed`,
  `notification_access`. Events are merged into one frame per burst.
- Mac → phone, unary: `/notifications/list` (what the shade holds now, used on connect to reconcile),
  `/notifications/action`, `/notifications/apps`, `/notifications/prefs`, `/notifications/access`.
- Notification identity is the Android `StatusBarNotification.key`.

### Mac
- `NotificationLog` (AndMacCore, unit tested) keeps the list, unread state and what was dismissed here. A
  dismissed notification stays gone only while its content is the same: chat apps repost the same key for the
  next message, and that is news. The list is saved to `~/Library/Application Support/macHand/notifications.json`.
- `PhoneNotifications` (app) turns changes into banners through `UNUserNotificationCenter`
  (`threadIdentifier` = package, categories `phone.reply` and `phone.plain`, actions Reply / Dismiss /
  Open on phone) and removes a banner when the phone cancels the notification. At most 5 banners per burst, so
  a replay after a long absence does not flood. Things found on connect that the Mac never saw count as new,
  except on the very first look at a phone.
- UI: Notifications is its own item in a Phone group of the sidebar (shown when the phone has the
  capability), a bell with the unread count in the toolbar, no menu-bar item. Settings ▸ Notifications has the
  switches and the per-app list.
- Privacy: "Hide message text in banners" (off by default) replaces the body with "New notification".
- "Dismissing here also dismisses on the phone" is a switch (on by default).

## Known limits
- **Silence phone alerts while the Mac is in use** is not built: Android lets a listener only cancel another
  app's notification, not mute its alert. The switch is in Settings, disabled.
- **Banners need a code-signed build.** On a Mac with no signing identity, `requestAuthorization` fails with
  `UNErrorDomain 1`; the app then falls back to plain `osascript` banners without buttons. Reply, Dismiss and
  Open on phone from a banner are therefore unverified on this machine. The same actions work from the panel.
- The window is replaced by the welcome screen while the phone is disconnected, so the panel's
  "disconnected, cached backlog" state is not reachable yet.
- Open on phone relies on the phone letting a background app start the activity; verify per OEM.
- Messages (SMS) and Clipboard come later and need no change to this design: they add events and routes.
