import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ar'),
  ];

  /// No description provided for @appName.
  ///
  /// In en, this message translates to:
  /// **'Sada'**
  String get appName;

  /// No description provided for @privateBadge.
  ///
  /// In en, this message translates to:
  /// **'On this phone only'**
  String get privateBadge;

  /// No description provided for @homeTitle.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get homeTitle;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search notes'**
  String get searchHint;

  /// No description provided for @filterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get filterAll;

  /// No description provided for @filterOpenTasks.
  ///
  /// In en, this message translates to:
  /// **'Open tasks'**
  String get filterOpenTasks;

  /// No description provided for @emptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Your voice, kept close'**
  String get emptyTitle;

  /// No description provided for @emptyBody.
  ///
  /// In en, this message translates to:
  /// **'Tap record and talk. Sada writes it down, sums it up and pulls out the to-dos, and nothing leaves your phone.'**
  String get emptyBody;

  /// No description provided for @emptySearchTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing matches “{query}”'**
  String emptySearchTitle(String query);

  /// No description provided for @emptySearchBody.
  ///
  /// In en, this message translates to:
  /// **'Try other words. With the search model on, Sada also matches what a note is about.'**
  String get emptySearchBody;

  /// No description provided for @record.
  ///
  /// In en, this message translates to:
  /// **'Record'**
  String get record;

  /// No description provided for @statusRecording.
  ///
  /// In en, this message translates to:
  /// **'Recording'**
  String get statusRecording;

  /// No description provided for @statusQueued.
  ///
  /// In en, this message translates to:
  /// **'Waiting its turn'**
  String get statusQueued;

  /// No description provided for @statusTranscribing.
  ///
  /// In en, this message translates to:
  /// **'Transcribing · {percent}%'**
  String statusTranscribing(int percent);

  /// No description provided for @statusThinking.
  ///
  /// In en, this message translates to:
  /// **'Writing the summary'**
  String get statusThinking;

  /// No description provided for @statusIndexing.
  ///
  /// In en, this message translates to:
  /// **'Indexing for search'**
  String get statusIndexing;

  /// No description provided for @statusNeedsModel.
  ///
  /// In en, this message translates to:
  /// **'Needs the speech model'**
  String get statusNeedsModel;

  /// No description provided for @statusFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t process this note'**
  String get statusFailed;

  /// No description provided for @micFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t start the microphone. Try again.'**
  String get micFailed;

  /// No description provided for @recSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving'**
  String get recSaving;

  /// No description provided for @recNoSpace.
  ///
  /// In en, this message translates to:
  /// **'Not enough free storage to record. Free some space, then try again.'**
  String get recNoSpace;

  /// No description provided for @recCutShort.
  ///
  /// In en, this message translates to:
  /// **'Recording stopped by itself. What was recorded is saved.'**
  String get recCutShort;

  /// No description provided for @recNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the note. Free some space, then close Sada and open it again to get the note back.'**
  String get recNotSaved;

  /// No description provided for @startFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t open your notes'**
  String get startFailedTitle;

  /// No description provided for @startFailedBody.
  ///
  /// In en, this message translates to:
  /// **'Your recordings are still on this phone. Free some space, then try again.'**
  String get startFailedBody;

  /// No description provided for @notifChannel.
  ///
  /// In en, this message translates to:
  /// **'Recording and processing'**
  String get notifChannel;

  /// No description provided for @notifChannelBody.
  ///
  /// In en, this message translates to:
  /// **'Shown while Sada records or works on your notes'**
  String get notifChannelBody;

  /// No description provided for @workNotes.
  ///
  /// In en, this message translates to:
  /// **'Working on your notes'**
  String get workNotes;

  /// No description provided for @workDownload.
  ///
  /// In en, this message translates to:
  /// **'Downloading a model'**
  String get workDownload;

  /// No description provided for @retranscribeAr.
  ///
  /// In en, this message translates to:
  /// **'Transcribe again in Arabic'**
  String get retranscribeAr;

  /// No description provided for @retranscribeEn.
  ///
  /// In en, this message translates to:
  /// **'Transcribe again in English'**
  String get retranscribeEn;

  /// No description provided for @redoTitle.
  ///
  /// In en, this message translates to:
  /// **'Transcribe this note again?'**
  String get redoTitle;

  /// No description provided for @redoBody.
  ///
  /// In en, this message translates to:
  /// **'The new text replaces this one, with any corrections you made, once it is ready. The audio stays.'**
  String get redoBody;

  /// No description provided for @redoAction.
  ///
  /// In en, this message translates to:
  /// **'Transcribe'**
  String get redoAction;

  /// No description provided for @redoFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t transcribe this note again, so its earlier text is kept.'**
  String get redoFailed;

  /// No description provided for @lineChanged.
  ///
  /// In en, this message translates to:
  /// **'This line changed while you were editing it, so your edit wasn’t saved.'**
  String get lineChanged;

  /// No description provided for @deleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t delete the audio. Try again.'**
  String get deleteFailed;

  /// No description provided for @shareFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t share this note.'**
  String get shareFailed;

  /// No description provided for @audioFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t open the audio of this note.'**
  String get audioFailed;

  /// No description provided for @noOpenTasks.
  ///
  /// In en, this message translates to:
  /// **'No open tasks'**
  String get noOpenTasks;

  /// No description provided for @clearSearch.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get clearSearch;

  /// No description provided for @seekAudio.
  ///
  /// In en, this message translates to:
  /// **'Position in the recording'**
  String get seekAudio;

  /// No description provided for @removeModelTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String removeModelTitle(String name);

  /// No description provided for @removeModelBody.
  ///
  /// In en, this message translates to:
  /// **'This frees {size}. To use the model again, you download it again.'**
  String removeModelBody(String size);

  /// No description provided for @wifiHint.
  ///
  /// In en, this message translates to:
  /// **'This is a large download, so Wi-Fi is best.'**
  String get wifiHint;

  /// No description provided for @etaHours.
  ///
  /// In en, this message translates to:
  /// **'{h} h {m} min'**
  String etaHours(int h, int m);

  /// No description provided for @etaMinutes.
  ///
  /// In en, this message translates to:
  /// **'{m} min'**
  String etaMinutes(int m);

  /// No description provided for @etaSoon.
  ///
  /// In en, this message translates to:
  /// **'less than a minute'**
  String get etaSoon;

  /// No description provided for @errSpace.
  ///
  /// In en, this message translates to:
  /// **'Not enough free storage for this model'**
  String get errSpace;

  /// No description provided for @tooBigForPhone.
  ///
  /// In en, this message translates to:
  /// **'This phone has {gb} GB of memory: this model may close the app while it works'**
  String tooBigForPhone(String gb);

  /// No description provided for @pausedInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Paused by a call or a mic change'**
  String get pausedInterrupted;

  /// No description provided for @micStarting.
  ///
  /// In en, this message translates to:
  /// **'Starting the mic'**
  String get micStarting;

  /// No description provided for @failedTooLong.
  ///
  /// In en, this message translates to:
  /// **'This note needs more memory than this phone has free. Close other apps and try again.'**
  String get failedTooLong;

  /// No description provided for @failedAudioMissing.
  ///
  /// In en, this message translates to:
  /// **'The recording file is missing, so this note can’t be transcribed.'**
  String get failedAudioMissing;

  /// No description provided for @modelCrashHint.
  ///
  /// In en, this message translates to:
  /// **'Summarised with the built-in rules: the summary model needed more memory than this phone has free.'**
  String get modelCrashHint;

  /// No description provided for @untitled.
  ///
  /// In en, this message translates to:
  /// **'Untitled note'**
  String get untitled;

  /// No description provided for @openTasks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 open task} other{{count} open tasks}}'**
  String openTasks(int count);

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @recording.
  ///
  /// In en, this message translates to:
  /// **'Recording'**
  String get recording;

  /// No description provided for @paused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get paused;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @discard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get discard;

  /// No description provided for @discardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard this recording?'**
  String get discardTitle;

  /// No description provided for @discardBody.
  ///
  /// In en, this message translates to:
  /// **'The audio will be deleted from this phone.'**
  String get discardBody;

  /// No description provided for @keepRecording.
  ///
  /// In en, this message translates to:
  /// **'Keep recording'**
  String get keepRecording;

  /// No description provided for @micDeniedTitle.
  ///
  /// In en, this message translates to:
  /// **'Microphone is off for Sada'**
  String get micDeniedTitle;

  /// No description provided for @micDeniedBody.
  ///
  /// In en, this message translates to:
  /// **'Allow microphone access in system settings to record notes.'**
  String get micDeniedBody;

  /// No description provided for @openSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get openSettings;

  /// No description provided for @listeningLocal.
  ///
  /// In en, this message translates to:
  /// **'Listening on this phone'**
  String get listeningLocal;

  /// No description provided for @tabSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get tabSummary;

  /// No description provided for @tabTranscript.
  ///
  /// In en, this message translates to:
  /// **'Transcript'**
  String get tabTranscript;

  /// No description provided for @tasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get tasks;

  /// No description provided for @noTasks.
  ///
  /// In en, this message translates to:
  /// **'No tasks in this note'**
  String get noTasks;

  /// No description provided for @summaryBy.
  ///
  /// In en, this message translates to:
  /// **'Written on this phone by {engine}'**
  String summaryBy(String engine);

  /// No description provided for @summaryHeuristic.
  ///
  /// In en, this message translates to:
  /// **'Quick summary made on this phone. Add a language model for better summaries.'**
  String get summaryHeuristic;

  /// No description provided for @summaryQuick.
  ///
  /// In en, this message translates to:
  /// **'Quick summary made on this phone.'**
  String get summaryQuick;

  /// No description provided for @addModel.
  ///
  /// In en, this message translates to:
  /// **'Add model'**
  String get addModel;

  /// No description provided for @rethink.
  ///
  /// In en, this message translates to:
  /// **'Summarise again'**
  String get rethink;

  /// No description provided for @editLine.
  ///
  /// In en, this message translates to:
  /// **'Edit line'**
  String get editLine;

  /// No description provided for @editHint.
  ///
  /// In en, this message translates to:
  /// **'Tap a word to jump there. Long-press a line to fix it.'**
  String get editHint;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @shareText.
  ///
  /// In en, this message translates to:
  /// **'Plain text'**
  String get shareText;

  /// No description provided for @shareMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Markdown'**
  String get shareMarkdown;

  /// No description provided for @shareAudio.
  ///
  /// In en, this message translates to:
  /// **'Audio file'**
  String get shareAudio;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy text'**
  String get copy;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @titleHint.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get titleHint;

  /// No description provided for @deleteNote.
  ///
  /// In en, this message translates to:
  /// **'Delete note'**
  String get deleteNote;

  /// No description provided for @deleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this note?'**
  String get deleteTitle;

  /// No description provided for @deleteBody.
  ///
  /// In en, this message translates to:
  /// **'The audio, transcript and summary will be removed from this phone.'**
  String get deleteBody;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @noSpeech.
  ///
  /// In en, this message translates to:
  /// **'No speech found in this recording'**
  String get noSpeech;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retry;

  /// No description provided for @transcribeNow.
  ///
  /// In en, this message translates to:
  /// **'Get the speech model'**
  String get transcribeNow;

  /// No description provided for @waitingTranscript.
  ///
  /// In en, this message translates to:
  /// **'The transcript shows up here when Sada has listened back'**
  String get waitingTranscript;

  /// No description provided for @modelsTitle.
  ///
  /// In en, this message translates to:
  /// **'On-device models'**
  String get modelsTitle;

  /// No description provided for @modelsIntro.
  ///
  /// In en, this message translates to:
  /// **'Models run on this phone. Download once, then Sada works offline, even in airplane mode.'**
  String get modelsIntro;

  /// No description provided for @kindSpeech.
  ///
  /// In en, this message translates to:
  /// **'Speech to text'**
  String get kindSpeech;

  /// No description provided for @kindBrain.
  ///
  /// In en, this message translates to:
  /// **'Summaries and tasks'**
  String get kindBrain;

  /// No description provided for @kindSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by meaning'**
  String get kindSearch;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @resumeDownload.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resumeDownload;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @ready.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get ready;

  /// No description provided for @verifying.
  ///
  /// In en, this message translates to:
  /// **'Checking the file'**
  String get verifying;

  /// No description provided for @recommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get recommended;

  /// No description provided for @inUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get inUse;

  /// No description provided for @use.
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get use;

  /// No description provided for @ramNeeded.
  ///
  /// In en, this message translates to:
  /// **'Needs about {gb} GB RAM'**
  String ramNeeded(int gb);

  /// No description provided for @timeLeft.
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String timeLeft(String time);

  /// No description provided for @errNetwork.
  ///
  /// In en, this message translates to:
  /// **'Download stopped. Check the connection, then resume.'**
  String get errNetwork;

  /// No description provided for @errChecksum.
  ///
  /// In en, this message translates to:
  /// **'The file didn’t match its checksum, so it was removed. Try again.'**
  String get errChecksum;

  /// No description provided for @errStorage.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the file on this phone. Try again.'**
  String get errStorage;

  /// No description provided for @descWhisperBase.
  ///
  /// In en, this message translates to:
  /// **'Fast. Good for clear speech in Arabic and English.'**
  String get descWhisperBase;

  /// No description provided for @descWhisperSmall.
  ///
  /// In en, this message translates to:
  /// **'Slower, noticeably better with dialects and noisy rooms.'**
  String get descWhisperSmall;

  /// No description provided for @descQwenSmall.
  ///
  /// In en, this message translates to:
  /// **'Light model that fits most phones.'**
  String get descQwenSmall;

  /// No description provided for @descQwenLarge.
  ///
  /// In en, this message translates to:
  /// **'Better summaries in Arabic. Needs a newer phone.'**
  String get descQwenLarge;

  /// No description provided for @descEmbedding.
  ///
  /// In en, this message translates to:
  /// **'Finds notes by what they are about, in Arabic and English.'**
  String get descEmbedding;

  /// No description provided for @setupTitle.
  ///
  /// In en, this message translates to:
  /// **'Set up transcription'**
  String get setupTitle;

  /// No description provided for @setupBody.
  ///
  /// In en, this message translates to:
  /// **'Download Whisper ({size}) once. After that, speech turns into text right here, offline.'**
  String setupBody(String size);

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @appLanguage.
  ///
  /// In en, this message translates to:
  /// **'App language'**
  String get appLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'Phone language'**
  String get languageSystem;

  /// No description provided for @speechLanguage.
  ///
  /// In en, this message translates to:
  /// **'Spoken language'**
  String get speechLanguage;

  /// No description provided for @speechAuto.
  ///
  /// In en, this message translates to:
  /// **'Detect automatically'**
  String get speechAuto;

  /// No description provided for @speechArabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic'**
  String get speechArabic;

  /// No description provided for @speechEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get speechEnglish;

  /// No description provided for @speechLanguageHelp.
  ///
  /// In en, this message translates to:
  /// **'Pin Arabic if Sada mixes up Darija with another language.'**
  String get speechLanguageHelp;

  /// No description provided for @smartSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by meaning'**
  String get smartSearch;

  /// No description provided for @smartSearchHelp.
  ///
  /// In en, this message translates to:
  /// **'Finds notes by what they’re about, not only exact words.'**
  String get smartSearchHelp;

  /// No description provided for @brainOff.
  ///
  /// In en, this message translates to:
  /// **'Quick summaries only'**
  String get brainOff;

  /// No description provided for @brainNotDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Not downloaded yet: quick summaries until it is.'**
  String get brainNotDownloaded;

  /// No description provided for @privacyTitle.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacyTitle;

  /// No description provided for @privacyBody.
  ///
  /// In en, this message translates to:
  /// **'Audio, transcripts and summaries are never uploaded. No account, no server, no analytics. The only network use is downloading the models you pick. If you set up a new phone directly from this one, Android can move your notes to it.'**
  String get privacyBody;

  /// No description provided for @storage.
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get storage;

  /// No description provided for @storageUsed.
  ///
  /// In en, this message translates to:
  /// **'Notes {notes} · Models {models}'**
  String storageUsed(String notes, String models);

  /// No description provided for @deleteAll.
  ///
  /// In en, this message translates to:
  /// **'Delete all notes'**
  String get deleteAll;

  /// No description provided for @deleteAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete every note?'**
  String get deleteAllTitle;

  /// No description provided for @deleteAllBody.
  ///
  /// In en, this message translates to:
  /// **'All recordings, transcripts and summaries will be removed. Models stay.'**
  String get deleteAllBody;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version {v}'**
  String version(String v);

  /// No description provided for @onbTitle.
  ///
  /// In en, this message translates to:
  /// **'Talk. Sada writes it down.'**
  String get onbTitle;

  /// No description provided for @onbPoint1.
  ///
  /// In en, this message translates to:
  /// **'Transcribes Arabic and English on your phone'**
  String get onbPoint1;

  /// No description provided for @onbPoint2.
  ///
  /// In en, this message translates to:
  /// **'Summaries and to-dos without the cloud'**
  String get onbPoint2;

  /// No description provided for @onbPoint3.
  ///
  /// In en, this message translates to:
  /// **'Find any note by what it’s about'**
  String get onbPoint3;

  /// No description provided for @onbCta.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get onbCta;

  /// No description provided for @models.
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get models;

  /// No description provided for @notesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No notes} =1{1 note} other{{count} notes}}'**
  String notesCount(int count);

  /// No description provided for @findInTranscript.
  ///
  /// In en, this message translates to:
  /// **'Find in transcript'**
  String get findInTranscript;

  /// No description provided for @matchesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No matches} =1{1 match} other{{count} matches}}'**
  String matchesCount(int count);

  /// No description provided for @playbackSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get playbackSpeed;

  /// No description provided for @back10.
  ///
  /// In en, this message translates to:
  /// **'Back 10 seconds'**
  String get back10;

  /// No description provided for @fwd10.
  ///
  /// In en, this message translates to:
  /// **'Forward 10 seconds'**
  String get fwd10;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @noteDeleted.
  ///
  /// In en, this message translates to:
  /// **'Note deleted'**
  String get noteDeleted;

  /// No description provided for @allDeleted.
  ///
  /// In en, this message translates to:
  /// **'All notes deleted'**
  String get allDeleted;

  /// No description provided for @searchNotDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Needs the search model, which isn’t downloaded yet.'**
  String get searchNotDownloaded;

  /// No description provided for @nextMatch.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get nextMatch;

  /// No description provided for @previousMatch.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get previousMatch;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['ar', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
