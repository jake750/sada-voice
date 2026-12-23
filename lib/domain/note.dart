import 'dart:convert';
import 'dart:typed_data';

/// Error codes a note can carry. The note screen explains each one.
abstract final class NoteErrors {
  static const transcribe = 'transcribe';

  /// Transcribing it again didn't work out. It kept the text it had.
  static const redoFailed = 'redo-failed';
  static const audioMissing = 'audio-missing';
  static const noSpeech = 'no-speech';

  /// The app was killed twice while transcribing this note: it needs more
  /// memory than the phone has.
  static const tooLong = 'too-long';

  /// The app was killed twice while the summary model ran: summarise with
  /// the built-in rules instead, without the search model.
  static const modelCrash = 'model-crash';
}

/// Where a note is in the on-device pipeline.
enum NoteStatus {
  recording,
  queued,
  transcribing,
  thinking,
  indexing,
  ready,

  /// Saved, but the speech model is not on the phone yet.
  needsSpeechModel,
  failed;

  bool get isBusy => this == queued || this == transcribing || this == thinking || this == indexing;

  static NoteStatus parse(String s) =>
      NoteStatus.values.firstWhere((e) => e.name == s, orElse: () => NoteStatus.failed);
}

class TranscriptWord {
  const TranscriptWord(this.text, this.startMs, this.endMs);
  final String text;
  final int startMs;
  final int endMs;

  Map<String, Object> toJson() => {'t': text, 's': startMs, 'e': endMs};
  factory TranscriptWord.fromJson(Map<String, dynamic> j) =>
      TranscriptWord(j['t'] as String, (j['s'] as num).toInt(), (j['e'] as num).toInt());
}

class TranscriptSegment {
  const TranscriptSegment({required this.startMs, required this.endMs, required this.text, required this.words});
  final int startMs;
  final int endMs;
  final String text;
  final List<TranscriptWord> words;

  TranscriptSegment copyWith({String? text, List<TranscriptWord>? words}) =>
      TranscriptSegment(startMs: startMs, endMs: endMs, text: text ?? this.text, words: words ?? this.words);

  Map<String, Object> toJson() => {
        's': startMs,
        'e': endMs,
        'text': text,
        'w': words.map((w) => w.toJson()).toList(),
      };

  factory TranscriptSegment.fromJson(Map<String, dynamic> j) => TranscriptSegment(
        startMs: (j['s'] as num).toInt(),
        endMs: (j['e'] as num).toInt(),
        text: j['text'] as String,
        words: (j['w'] as List).map((w) => TranscriptWord.fromJson(w as Map<String, dynamic>)).toList(),
      );
}

class NoteTask {
  const NoteTask({required this.text, this.done = false, this.due});
  final String text;
  final bool done;

  /// Free-text due hint as spoken ("tomorrow", "الخميس"), never invented.
  final String? due;

  NoteTask copyWith({String? text, bool? done}) => NoteTask(text: text ?? this.text, done: done ?? this.done, due: due);

  Map<String, Object?> toJson() => {'text': text, 'done': done, if (due != null) 'due': due};
  factory NoteTask.fromJson(Map<String, dynamic> j) =>
      NoteTask(text: j['text'] as String, done: j['done'] as bool? ?? false, due: j['due'] as String?);
}

class Note {
  const Note({
    required this.id,
    required this.createdAt,
    required this.audioPath,
    this.title = '',
    this.durationMs = 0,
    this.language,
    this.transcript = '',
    this.segments = const [],
    this.summary = '',
    this.tasks = const [],
    this.tags = const [],
    this.status = NoteStatus.queued,
    this.error,
    this.brainEngine,
    this.embedding,
    this.peaks = const [],
    this.updatedAt,
    this.titleByUser = false,
    this.attempts = 0,
  });

  final String id;
  final DateTime createdAt;
  final String audioPath;
  final String title;
  final int durationMs;

  /// Language detected (or pinned) for the transcript: 'ar', 'en', ...
  final String? language;
  final String transcript;
  final List<TranscriptSegment> segments;
  final String summary;
  final List<NoteTask> tasks;
  final List<String> tags;
  final NoteStatus status;
  final String? error;

  /// Which on-device engine wrote the summary: a model id or 'heuristic'.
  final String? brainEngine;
  final Float32List? embedding;

  /// Downsampled loudness (0..1) for the waveform preview on cards.
  final List<double> peaks;
  final DateTime? updatedAt;

  /// The user renamed the note: re-summarising keeps their title.
  final bool titleByUser;

  /// Times the current step was started without finishing. The app being
  /// killed mid-step (out of memory) leaves this up; see recoverInterrupted.
  final int attempts;

  /// The language the note is in says it. Without one, its first letter does:
  /// one Arabic name in an English note used to turn the whole note around.
  bool get isRtl => switch (language) {
        'ar' || 'fa' || 'ur' || 'he' => true,
        null || '' => _startsArabic.hasMatch(transcript.isEmpty ? title : transcript),
        _ => false,
      };
  int get openTasks => tasks.where((t) => !t.done).length;
  Duration get duration => Duration(milliseconds: durationMs);

  static final _startsArabic = RegExp(r'^[^\p{L}]*[؀-ۿ]', unicode: true);

  Note copyWith({
    String? title,
    int? durationMs,
    String? language,
    String? transcript,
    List<TranscriptSegment>? segments,
    String? summary,
    List<NoteTask>? tasks,
    List<String>? tags,
    NoteStatus? status,
    String? error,
    bool clearError = false,
    String? brainEngine,
    Float32List? embedding,
    bool clearEmbedding = false,
    List<double>? peaks,
    bool? titleByUser,
    int? attempts,
  }) =>
      Note(
        id: id,
        createdAt: createdAt,
        audioPath: audioPath,
        title: title ?? this.title,
        durationMs: durationMs ?? this.durationMs,
        language: language ?? this.language,
        transcript: transcript ?? this.transcript,
        segments: segments ?? this.segments,
        summary: summary ?? this.summary,
        tasks: tasks ?? this.tasks,
        tags: tags ?? this.tags,
        status: status ?? this.status,
        error: clearError ? null : (error ?? this.error),
        brainEngine: brainEngine ?? this.brainEngine,
        embedding: clearEmbedding ? null : (embedding ?? this.embedding),
        peaks: peaks ?? this.peaks,
        updatedAt: DateTime.now(),
        titleByUser: titleByUser ?? this.titleByUser,
        attempts: attempts ?? this.attempts,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': (updatedAt ?? createdAt).millisecondsSinceEpoch,
        'audio_path': audioPath,
        'title': title,
        'duration_ms': durationMs,
        'language': language,
        'transcript': transcript,
        'segments_json': jsonEncode(segments.map((s) => s.toJson()).toList()),
        'summary': summary,
        'tasks_json': jsonEncode(tasks.map((t) => t.toJson()).toList()),
        'tags': tags.join('\u001f'),
        'status': status.name,
        'error': error,
        'brain_engine': brainEngine,
        'embedding': embedding?.buffer.asUint8List(embedding!.offsetInBytes, embedding!.lengthInBytes),
        'peaks_json': jsonEncode(peaks.map((p) => double.parse(p.toStringAsFixed(3))).toList()),
        'title_by_user': titleByUser ? 1 : 0,
        'attempts': attempts,
      };

  factory Note.fromRow(Map<String, Object?> r) {
    final emb = r['embedding'] as Uint8List?;
    final tags = (r['tags'] as String?) ?? '';
    return Note(
      id: r['id']! as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
      audioPath: r['audio_path']! as String,
      title: (r['title'] as String?) ?? '',
      durationMs: (r['duration_ms'] as int?) ?? 0,
      language: r['language'] as String?,
      transcript: (r['transcript'] as String?) ?? '',
      segments: _readList(r['segments_json'], (s) => TranscriptSegment.fromJson(s! as Map<String, dynamic>)),
      summary: (r['summary'] as String?) ?? '',
      tasks: _readList(r['tasks_json'], (t) => NoteTask.fromJson(t! as Map<String, dynamic>)),
      tags: tags.isEmpty ? const [] : tags.split('\u001f'),
      status: NoteStatus.parse((r['status'] as String?) ?? 'failed'),
      error: r['error'] as String?,
      brainEngine: r['brain_engine'] as String?,
      embedding: emb == null || emb.isEmpty || emb.length % 4 != 0 ? null : Float32List.view(Uint8List.fromList(emb).buffer),
      peaks: _readList(r['peaks_json'], (e) => (e! as num).toDouble()),
      titleByUser: (r['title_by_user'] as int? ?? 0) == 1,
      attempts: r['attempts'] as int? ?? 0,
    );
  }

  /// A JSON list column. An unreadable one counts as empty: one damaged note
  /// must not stop every other note from being listed.
  static List<T> _readList<T>(Object? json, T Function(Object? item) read) {
    if (json == null || json == '[]') return const [];
    try {
      return [for (final item in jsonDecode(json as String) as List) read(item)];
    } catch (_) {
      return const [];
    }
  }
}
