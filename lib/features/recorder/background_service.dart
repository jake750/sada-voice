import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _askedKey = 'askedNotifications';

/// Asks for the notification permission (Android 13+) once, ever: during
/// onboarding, or before the first recording for people who onboarded
/// before it was asked there. Without it the recording still works; only
/// the pause/done controls in the shade are hidden.
Future<void> askNotificationsOnce(SharedPreferences prefs) async {
  if (!Platform.isAndroid || (prefs.getBool(_askedKey) ?? false)) return;
  await prefs.setBool(_askedKey, true);
  if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
    await FlutterForegroundTask.requestNotificationPermission();
  }
}

/// Android foreground service that keeps the microphone alive while the app
/// is in the background (Android 14+ requires type "microphone").
///
/// The recording itself stays in the main isolate; this handler only relays
/// notification button taps back to it.
abstract final class RecordingService {
  static const pauseId = 'pause';
  static const resumeId = 'resume';
  static const stopId = 'stop';

  static void init() {
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'sada_recording',
        channelName: 'Recording',
        channelDescription: 'Shown while Sada is recording a voice note',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        autoRunOnBoot: false,
      ),
    );
  }

  static Future<void> start({required String title, required String text, required String pauseLabel, required String stopLabel}) async {
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      serviceId: 4711,
      serviceTypes: [ForegroundServiceTypes.microphone],
      notificationTitle: title,
      notificationText: text,
      notificationButtons: [
        NotificationButton(id: pauseId, text: pauseLabel),
        NotificationButton(id: stopId, text: stopLabel),
      ],
      callback: startRecordingTaskHandler,
    );
  }

  static Future<void> update({required String title, required String text, required List<NotificationButton> buttons}) =>
      FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text, notificationButtons: buttons);

  static Future<void> stop() => FlutterForegroundTask.stopService();
}

@pragma('vm:entry-point')
void startRecordingTaskHandler() => FlutterForegroundTask.setTaskHandler(_RelayHandler());

class _RelayHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) => FlutterForegroundTask.sendDataToMain(id);

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}
