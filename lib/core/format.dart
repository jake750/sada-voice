import 'package:intl/intl.dart';

String formatClock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

String formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatEta(Duration d) {
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Section header for a day: "Today", "Yesterday", weekday this week, else a date.
String dayLabel(DateTime d, {required String locale, required String today, required String yesterday, DateTime? now}) {
  final n = dayOf(now ?? DateTime.now());
  final day = dayOf(d);
  final diff = n.difference(day).inDays;
  if (diff == 0) return today;
  if (diff == 1) return yesterday;
  if (diff < 7) return DateFormat.EEEE(locale).format(d);
  if (day.year == n.year) return DateFormat.MMMMd(locale).format(d);
  return DateFormat.yMMMMd(locale).format(d);
}

String timeOfDay(DateTime d, String locale) => DateFormat.jm(locale).format(d);
