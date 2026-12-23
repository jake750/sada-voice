import 'dart:async';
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
  try {
    if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  } catch (_) {
    // Never in the way of a recording, which doesn't need it.
  }
}

/// Which job the one foreground service is running for.
enum _ServiceMode { recording, work }

/// Null when no service runs, or when one was left over by an earlier run of
/// the app that Android killed.
_ServiceMode? _mode;

Future<void> _turn = Future<void>.value();

/// Runs the calls that start, stop or swap the service one after the other.
/// They used to overlap: a "stop" that arrived while the service was still
/// starting found nothing to stop, and the notification and its wake lock
/// then stayed for good.
Future<void> _inTurn(Future<void> Function() job) {
  final run = _turn.then((_) => job());
  // A call that never returns must not hold up the ones after it.
  _turn = run.timeout(const Duration(seconds: 8)).then((_) {}, onError: (_) {});
  return run;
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

  /// [channelName] and [channelDescription] are what the phone's own
  /// notification settings show for Sada.
  static void init({required String channelName, required String channelDescription}) {
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'sada_recording',
        channelName: channelName,
        channelDescription: channelDescription,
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

  static Future<void> start({required String title, required String text, required String pauseLabel, required String stopLabel}) =>
      _inTurn(() async {
        if (await FlutterForegroundTask.isRunningService) {
          if (_mode == _ServiceMode.recording) return;
          // The work service has the wrong type for the mic: swap it.
          await FlutterForegroundTask.stopService();
        }
        _mode = _ServiceMode.recording;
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
      });

  /// Only the notification's text: a failure here must not reach the take.
  static Future<void> update({required String title, required String text, required List<NotificationButton> buttons}) async {
    if (_mode != _ServiceMode.recording) return;
    try {
      await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text, notificationButtons: buttons);
    } catch (_) {}
  }

  /// Leaves the work service alone when no recording runs.
  static Future<void> stop() => _inTurn(() async {
        if (_mode != _ServiceMode.recording) return;
        _mode = null;
        await FlutterForegroundTask.stopService();
      });
}

/// The same service while notes are processed or a model downloads, so
/// Android doesn't kill the app halfway when the user switches away (the
/// work would only resume at the next launch). It holds a wake lock too.
abstract final class WorkService {
  static Future<void> set({required bool on, required String title, required String text}) => _inTurn(() async {
        if (_mode == _ServiceMode.recording) return;
        try {
          final running = await FlutterForegroundTask.isRunningService;
          if (!on) {
            // Also one left over by an earlier run: nothing else stops it.
            if (running) await FlutterForegroundTask.stopService();
            _mode = null;
            return;
          }
          if (running && _mode == _ServiceMode.work) {
            await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text);
            return;
          }
          if (running) await FlutterForegroundTask.stopService();
          _mode = _ServiceMode.work;
          await FlutterForegroundTask.startService(
            serviceId: 4712,
            serviceTypes: [ForegroundServiceTypes.dataSync],
            notificationTitle: title,
            notificationText: text,
            callback: startRecordingTaskHandler,
          );
        } catch (_) {
          // Android refuses to start one from the background (for example when
          // Done was tapped in the notification). The work goes on regardless;
          // if Android stops the app, it resumes at the next launch.
          _mode = null;
        }
      });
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
