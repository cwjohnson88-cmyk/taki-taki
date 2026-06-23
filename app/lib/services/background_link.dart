/// BackgroundLink — runs an Android foreground service (persistent notification)
/// while a Phone Link conversation is connected, so the OS keeps the connection,
/// microphone, and audio alive when the app is backgrounded (you switch to Maps
/// or Photos and keep talking through the earbuds).
///
/// Simplest mode: no Dart task runs in the service — it exists only to keep the
/// process foregrounded. Every call is guarded so a failure never crashes the app
/// (and on iOS it's a no-op-ish best effort).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class BackgroundLink {
  BackgroundLink._();

  static bool _inited = false;

  static void _ensureInit() {
    if (_inited) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'kalam_link',
        channelName: 'Kalam connection',
        channelDescription: 'Keeps your Phone Link conversation connected.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    _inited = true;
  }

  /// Start the foreground service for an active conversation with [peer].
  static Future<void> start(String peer) async {
    try {
      _ensureInit();
      // Android 13+ needs notification permission for the FGS notification.
      final NotificationPermission perm =
          await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(
        notificationTitle: 'Kalam — connected',
        notificationText:
            peer.isEmpty ? 'Conversation active' : 'Talking with $peer',
      );
    } catch (e) {
      debugPrint('[bglink] start failed: $e');
    }
  }

  static Future<void> stop() async {
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('[bglink] stop failed: $e');
    }
  }
}
