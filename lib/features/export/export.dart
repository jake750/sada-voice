import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../domain/note.dart';

/// Pure formatters (unit tested) + share helpers.
abstract final class NoteExport {
  static String plainText(Note n, {required String untitled, required String tasksLabel}) {
    final b = StringBuffer()..writeln(n.title.isEmpty ? untitled : n.title);
    if (n.summary.isNotEmpty) {
      b
        ..writeln()
        ..writeln(n.summary);
    }
    if (n.tasks.isNotEmpty) {
      b
        ..writeln()
        ..writeln('$tasksLabel:');
      for (final t in n.tasks) {
        b.writeln('${t.done ? '✓' : '•'} ${t.text}${t.due != null ? ' (${t.due})' : ''}');
      }
    }
    if (n.transcript.isNotEmpty) {
      b
        ..writeln()
        ..writeln(n.transcript);
    }
    return b.toString().trimRight();
  }

  static String markdown(Note n, {required String untitled, required String tasksLabel, required String transcriptLabel, required String summaryLabel}) {
    final b = StringBuffer()
      ..writeln('# ${n.title.isEmpty ? untitled : n.title}')
      ..writeln()
      ..writeln('*${n.createdAt.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} · ${formatClock(n.duration)}*');
    // Notes apps end a tag at the first space.
    if (n.tags.isNotEmpty) b.writeln('\n${n.tags.map((t) => '#${t.trim().replaceAll(RegExp(r'\s+'), '-')}').join(' ')}');
    if (n.summary.isNotEmpty) {
      b
        ..writeln('\n## $summaryLabel\n')
        ..writeln(n.summary);
    }
    if (n.tasks.isNotEmpty) {
      b.writeln('\n## $tasksLabel\n');
      for (final t in n.tasks) {
        b.writeln('- [${t.done ? 'x' : ' '}] ${t.text}${t.due != null ? ' _(${t.due})_' : ''}');
      }
    }
    if (n.segments.isNotEmpty) {
      b.writeln('\n## $transcriptLabel\n');
      for (final s in n.segments) {
        b.writeln('**[${formatClock(Duration(milliseconds: s.startMs))}]** ${s.text}\n');
      }
    }
    return b.toString().trimRight();
  }

  static Future<void> shareText(String text, {String? subject}) =>
      SharePlus.instance.share(ShareParams(text: text, subject: subject));

  /// share_plus ignores fileNameOverrides on Android and iOS when the file has
  /// a path, so the receiving app saw the note's id. Share a copy named after
  /// the title instead.
  static Future<void> shareAudio(Note n, {String? title}) async {
    final copy = await namedCopy(File(n.audioPath), await _sharedAudio(), '${safeFileName(title ?? '')}.wav');
    await SharePlus.instance.share(ShareParams(files: [XFile(copy.path, mimeType: 'audio/wav')], subject: title));
  }

  static Future<Directory> _sharedAudio() async => Directory(p.join((await getTemporaryDirectory()).path, 'shared_audio'));

  /// Removes the copy made for the last share. It stayed on the phone after
  /// its note was deleted, while the app said the audio was gone.
  static Future<void> clearSharedAudio() async {
    try {
      final dir = await _sharedAudio();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // Only a leftover: tried again at the next start or delete.
    }
  }

  /// Copies [src] into an emptied [dir] as [name]; earlier shares are removed.
  static Future<File> namedCopy(File src, Directory dir, String name) async {
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    return src.copy(p.join(dir.path, name));
  }

  static String safeFileName(String s) {
    final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\n]'), ' ').trim();
    // By whole characters: a long title cut through an emoji made a name that
    // can't be written, and sharing the audio failed.
    return t.isEmpty ? 'sada-note' : String.fromCharCodes(t.runes.take(60)).trim();
  }
}
