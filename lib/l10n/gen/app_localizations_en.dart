// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Sada';

  @override
  String get privateBadge => 'On this phone only';

  @override
  String get homeTitle => 'Notes';

  @override
  String get searchHint => 'Search notes';

  @override
  String get filterAll => 'All';

  @override
  String get filterOpenTasks => 'Open tasks';

  @override
  String get emptyTitle => 'Your voice, kept close';

  @override
  String get emptyBody =>
      'Tap record and talk. Sada writes it down, sums it up and pulls out the to-dos, and nothing leaves your phone.';

  @override
  String emptySearchTitle(String query) {
    return 'Nothing matches “$query”';
  }

  @override
  String get emptySearchBody =>
      'Try other words. With the search model on, Sada also matches what a note is about.';

  @override
  String get record => 'Record';

  @override
  String get statusRecording => 'Recording';

  @override
  String get statusQueued => 'Waiting its turn';

  @override
  String statusTranscribing(int percent) {
    return 'Transcribing · $percent%';
  }

  @override
  String get statusThinking => 'Writing the summary';

  @override
  String get statusIndexing => 'Indexing for search';

  @override
  String get statusNeedsModel => 'Needs the speech model';

  @override
  String get statusFailed => 'Couldn’t process this note';

  @override
  String get micFailed => 'Couldn’t start the microphone. Try again.';

  @override
  String get recSaving => 'Saving';

  @override
  String get recNoSpace =>
      'Not enough free storage to record. Free some space, then try again.';

  @override
  String get recCutShort =>
      'Recording stopped by itself. What was recorded is saved.';

  @override
  String get recNotSaved =>
      'Couldn’t save the note. Free some space, then close Sada and open it again to get the note back.';

  @override
  String get startFailedTitle => 'Couldn’t open your notes';

  @override
  String get startFailedBody =>
      'Your recordings are still on this phone. Free some space, then try again.';

  @override
  String get notifChannel => 'Recording and processing';

  @override
  String get notifChannelBody =>
      'Shown while Sada records or works on your notes';

  @override
  String get workNotes => 'Working on your notes';

  @override
  String get workDownload => 'Downloading a model';

  @override
  String get retranscribeAr => 'Transcribe again in Arabic';

  @override
  String get retranscribeEn => 'Transcribe again in English';

  @override
  String get redoTitle => 'Transcribe this note again?';

  @override
  String get redoBody =>
      'The new text replaces this one, with any corrections you made, once it is ready. The audio stays.';

  @override
  String get redoAction => 'Transcribe';

  @override
  String get redoFailed =>
      'Couldn’t transcribe this note again, so its earlier text is kept.';

  @override
  String get lineChanged =>
      'This line changed while you were editing it, so your edit wasn’t saved.';

  @override
  String get deleteFailed => 'Couldn’t delete the audio. Try again.';

  @override
  String get shareFailed => 'Couldn’t share this note.';

  @override
  String get audioFailed => 'Couldn’t open the audio of this note.';

  @override
  String get noOpenTasks => 'No open tasks';

  @override
  String get clearSearch => 'Clear search';

  @override
  String get seekAudio => 'Position in the recording';

  @override
  String removeModelTitle(String name) {
    return 'Remove $name?';
  }

  @override
  String removeModelBody(String size) {
    return 'This frees $size. To use the model again, you download it again.';
  }

  @override
  String get wifiHint => 'This is a large download, so Wi-Fi is best.';

  @override
  String etaHours(int h, int m) {
    return '$h h $m min';
  }

  @override
  String etaMinutes(int m) {
    return '$m min';
  }

  @override
  String get etaSoon => 'less than a minute';

  @override
  String get errSpace => 'Not enough free storage for this model';

  @override
  String tooBigForPhone(String gb) {
    return 'This phone has $gb GB of memory: this model may close the app while it works';
  }

  @override
  String get pausedInterrupted => 'Paused by a call or a mic change';

  @override
  String get micStarting => 'Starting the mic';

  @override
  String get failedTooLong =>
      'This note needs more memory than this phone has free. Close other apps and try again.';

  @override
  String get failedAudioMissing =>
      'The recording file is missing, so this note can’t be transcribed.';

  @override
  String get modelCrashHint =>
      'Summarised with the built-in rules: the summary model needed more memory than this phone has free.';

  @override
  String get untitled => 'Untitled note';

  @override
  String openTasks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open tasks',
      one: '1 open task',
    );
    return '$_temp0';
  }

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get recording => 'Recording';

  @override
  String get paused => 'Paused';

  @override
  String get pause => 'Pause';

  @override
  String get resume => 'Resume';

  @override
  String get done => 'Done';

  @override
  String get discard => 'Discard';

  @override
  String get discardTitle => 'Discard this recording?';

  @override
  String get discardBody => 'The audio will be deleted from this phone.';

  @override
  String get keepRecording => 'Keep recording';

  @override
  String get micDeniedTitle => 'Microphone is off for Sada';

  @override
  String get micDeniedBody =>
      'Allow microphone access in system settings to record notes.';

  @override
  String get openSettings => 'Open settings';

  @override
  String get listeningLocal => 'Listening on this phone';

  @override
  String get tabSummary => 'Summary';

  @override
  String get tabTranscript => 'Transcript';

  @override
  String get tasks => 'Tasks';

  @override
  String get noTasks => 'No tasks in this note';

  @override
  String summaryBy(String engine) {
    return 'Written on this phone by $engine';
  }

  @override
  String get summaryHeuristic =>
      'Quick summary made on this phone. Add a language model for better summaries.';

  @override
  String get summaryQuick => 'Quick summary made on this phone.';

  @override
  String get addModel => 'Add model';

  @override
  String get rethink => 'Summarise again';

  @override
  String get editLine => 'Edit line';

  @override
  String get editHint =>
      'Tap a word to jump there. Long-press a line to fix it.';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get share => 'Share';

  @override
  String get shareText => 'Plain text';

  @override
  String get shareMarkdown => 'Markdown';

  @override
  String get shareAudio => 'Audio file';

  @override
  String get copy => 'Copy text';

  @override
  String get copied => 'Copied';

  @override
  String get rename => 'Rename';

  @override
  String get titleHint => 'Title';

  @override
  String get deleteNote => 'Delete note';

  @override
  String get deleteTitle => 'Delete this note?';

  @override
  String get deleteBody =>
      'The audio, transcript and summary will be removed from this phone.';

  @override
  String get delete => 'Delete';

  @override
  String get noSpeech => 'No speech found in this recording';

  @override
  String get retry => 'Try again';

  @override
  String get transcribeNow => 'Get the speech model';

  @override
  String get waitingTranscript =>
      'The transcript shows up here when Sada has listened back';

  @override
  String get modelsTitle => 'On-device models';

  @override
  String get modelsIntro =>
      'Models run on this phone. Download once, then Sada works offline, even in airplane mode.';

  @override
  String get kindSpeech => 'Speech to text';

  @override
  String get kindBrain => 'Summaries and tasks';

  @override
  String get kindSearch => 'Search by meaning';

  @override
  String get download => 'Download';

  @override
  String get resumeDownload => 'Resume';

  @override
  String get remove => 'Remove';

  @override
  String get ready => 'Ready';

  @override
  String get verifying => 'Checking the file';

  @override
  String get recommended => 'Recommended';

  @override
  String get inUse => 'In use';

  @override
  String get use => 'Use';

  @override
  String ramNeeded(int gb) {
    return 'Needs about $gb GB RAM';
  }

  @override
  String timeLeft(String time) {
    return '$time left';
  }

  @override
  String get errNetwork =>
      'Download stopped. Check the connection, then resume.';

  @override
  String get errChecksum =>
      'The file didn’t match its checksum, so it was removed. Try again.';

  @override
  String get errStorage => 'Couldn’t save the file on this phone. Try again.';

  @override
  String get descWhisperBase =>
      'Fast. Good for clear speech in Arabic and English.';

  @override
  String get descWhisperSmall =>
      'Slower, noticeably better with dialects and noisy rooms.';

  @override
  String get descQwenSmall => 'Light model that fits most phones.';

  @override
  String get descQwenLarge =>
      'Better summaries in Arabic. Needs a newer phone.';

  @override
  String get descEmbedding =>
      'Finds notes by what they are about, in Arabic and English.';

  @override
  String get setupTitle => 'Set up transcription';

  @override
  String setupBody(String size) {
    return 'Download Whisper ($size) once. After that, speech turns into text right here, offline.';
  }

  @override
  String get settingsTitle => 'Settings';

  @override
  String get appearance => 'Appearance';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get appLanguage => 'App language';

  @override
  String get languageSystem => 'Phone language';

  @override
  String get speechLanguage => 'Spoken language';

  @override
  String get speechAuto => 'Detect automatically';

  @override
  String get speechArabic => 'Arabic';

  @override
  String get speechEnglish => 'English';

  @override
  String get speechLanguageHelp =>
      'Pin Arabic if Sada mixes up Darija with another language.';

  @override
  String get smartSearch => 'Search by meaning';

  @override
  String get smartSearchHelp =>
      'Finds notes by what they’re about, not only exact words.';

  @override
  String get brainOff => 'Quick summaries only';

  @override
  String get brainNotDownloaded =>
      'Not downloaded yet: quick summaries until it is.';

  @override
  String get privacyTitle => 'Privacy';

  @override
  String get privacyBody =>
      'Audio, transcripts and summaries are never uploaded. No account, no server, no analytics. The only network use is downloading the models you pick. If you set up a new phone directly from this one, Android can move your notes to it.';

  @override
  String get storage => 'Storage';

  @override
  String storageUsed(String notes, String models) {
    return 'Notes $notes · Models $models';
  }

  @override
  String get deleteAll => 'Delete all notes';

  @override
  String get deleteAllTitle => 'Delete every note?';

  @override
  String get deleteAllBody =>
      'All recordings, transcripts and summaries will be removed. Models stay.';

  @override
  String get about => 'About';

  @override
  String version(String v) {
    return 'Version $v';
  }

  @override
  String get onbTitle => 'Talk. Sada writes it down.';

  @override
  String get onbPoint1 => 'Transcribes Arabic and English on your phone';

  @override
  String get onbPoint2 => 'Summaries and to-dos without the cloud';

  @override
  String get onbPoint3 => 'Find any note by what it’s about';

  @override
  String get onbCta => 'Start';

  @override
  String get models => 'Models';

  @override
  String notesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count notes',
      one: '1 note',
      zero: 'No notes',
    );
    return '$_temp0';
  }

  @override
  String get findInTranscript => 'Find in transcript';

  @override
  String matchesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count matches',
      one: '1 match',
      zero: 'No matches',
    );
    return '$_temp0';
  }

  @override
  String get playbackSpeed => 'Playback speed';

  @override
  String get back10 => 'Back 10 seconds';

  @override
  String get fwd10 => 'Forward 10 seconds';

  @override
  String get play => 'Play';

  @override
  String get noteDeleted => 'Note deleted';

  @override
  String get allDeleted => 'All notes deleted';

  @override
  String get searchNotDownloaded =>
      'Needs the search model, which isn’t downloaded yet.';

  @override
  String get nextMatch => 'Next match';

  @override
  String get previousMatch => 'Previous match';
}
