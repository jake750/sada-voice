import 'package:intl/intl.dart';

String formatClock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// Sizes read left to right even inside Arabic text ("154 MB", not "MB 154").
String formatBytes(int bytes) => ltr(_bytes(bytes));

String _bytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// A left-to-right isolate: numbers with units or slashes keep their order in RTL.
String ltr(String s) => '\u2066$s\u2069';

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Section header for a day: "Today", "Yesterday", weekday this week, else a date.
String dayLabel(DateTime d, {required String locale, required String today, required String yesterday, DateTime? now}) {
  final n = now ?? DateTime.now();
  // Counted in UTC, where every day has 24 hours: on the 23-hour day when
  // clocks go forward, yesterday came out as "Today".
  final diff = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  if (diff == 0) return today;
  if (diff == 1) return yesterday;
  // A phone whose clock was set back has notes from the future: a weekday
  // alone would read as last week.
  if (diff > 0 && diff < 7) return DateFormat.EEEE(locale).format(d);
  if (d.year == n.year) return westernDigits(DateFormat.MMMMd(locale).format(d));
  return westernDigits(DateFormat.yMMMMd(locale).format(d));
}

/// [use24h] follows the phone's clock setting.
String timeOfDay(DateTime d, String locale, {bool use24h = false}) =>
    westernDigits((use24h ? DateFormat.Hm(locale) : DateFormat.jm(locale)).format(d));

final _arabicDigits = RegExp('[\u0660-\u0669]');

/// One digit system everywhere: durations and figures use 0-9, and so does
/// the Maghreb, so Arabic dates follow (intl would give ٠-٩).
String westernDigits(String s) => s.replaceAllMapped(_arabicDigits, (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');

/// `#tag` kept in one piece inside right-to-left text: without the isolate
/// a Latin tag shows as `tag#` in Arabic.
String hashTag(String tag) => '\u2068#$tag\u2069';
