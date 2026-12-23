// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appName => 'صدى';

  @override
  String get privateBadge => 'على هذا الهاتف فقط';

  @override
  String get homeTitle => 'الملاحظات';

  @override
  String get searchHint => 'ابحث في الملاحظات';

  @override
  String get filterAll => 'الكل';

  @override
  String get filterOpenTasks => 'مهام مفتوحة';

  @override
  String get emptyTitle => 'صوتك يبقى قريبًا منك';

  @override
  String get emptyBody =>
      'اضغط زر التسجيل وتكلّم. يكتب صدى كلامك ويلخّصه ويستخرج المهام، ولا يخرج شيء من هاتفك.';

  @override
  String emptySearchTitle(String query) {
    return 'لا شيء يطابق «$query»';
  }

  @override
  String get emptySearchBody =>
      'جرّب كلمات أخرى. عند تفعيل نموذج البحث يطابق صدى معنى الملاحظة أيضًا.';

  @override
  String get record => 'تسجيل';

  @override
  String get statusRecording => 'جارٍ التسجيل';

  @override
  String get statusQueued => 'في الانتظار';

  @override
  String statusTranscribing(int percent) {
    return 'جارٍ التفريغ · $percent٪';
  }

  @override
  String get statusThinking => 'جارٍ كتابة الملخّص';

  @override
  String get statusIndexing => 'جارٍ الفهرسة للبحث';

  @override
  String get statusNeedsModel => 'يحتاج إلى نموذج الكلام';

  @override
  String get statusFailed => 'تعذّرت معالجة هذه الملاحظة';

  @override
  String get micFailed => 'تعذّر تشغيل الميكروفون. حاول مرة أخرى.';

  @override
  String get recSaving => 'جارٍ الحفظ';

  @override
  String get recNoSpace =>
      'لا توجد مساحة كافية للتسجيل. وفّر بعض المساحة ثم حاول مجددًا.';

  @override
  String get recCutShort => 'توقّف التسجيل من تلقاء نفسه، وحُفظ ما سُجّل.';

  @override
  String get recNotSaved =>
      'تعذّر حفظ الملاحظة. وفّر بعض المساحة، ثم أغلق صدى وافتحه من جديد لاستعادتها.';

  @override
  String get startFailedTitle => 'تعذّر فتح ملاحظاتك';

  @override
  String get startFailedBody =>
      'تسجيلاتك ما زالت على هذا الهاتف. وفّر بعض المساحة ثم حاول مجددًا.';

  @override
  String get notifChannel => 'التسجيل والمعالجة';

  @override
  String get notifChannelBody => 'يظهر عندما يسجّل صدى أو يعمل على ملاحظاتك';

  @override
  String get workNotes => 'جارٍ العمل على ملاحظاتك';

  @override
  String get workDownload => 'جارٍ تنزيل نموذج';

  @override
  String get retranscribeAr => 'أعد التفريغ بالعربية';

  @override
  String get retranscribeEn => 'أعد التفريغ بالإنجليزية';

  @override
  String get redoTitle => 'إعادة تفريغ هذه الملاحظة؟';

  @override
  String get redoBody =>
      'يحلّ النص الجديد محلّ هذا النص، مع ما صحّحته فيه، عندما يجهز. يبقى الصوت كما هو.';

  @override
  String get redoAction => 'أعد التفريغ';

  @override
  String get redoFailed => 'تعذّرت إعادة تفريغ هذه الملاحظة، فبقي نصها السابق.';

  @override
  String get lineChanged => 'تغيّر هذا السطر أثناء تعديلك، فلم يُحفظ التعديل.';

  @override
  String get deleteFailed => 'تعذّر حذف الصوت. حاول مرة أخرى.';

  @override
  String get shareFailed => 'تعذّرت مشاركة هذه الملاحظة.';

  @override
  String get audioFailed => 'تعذّر فتح صوت هذه الملاحظة.';

  @override
  String get noOpenTasks => 'لا توجد مهام مفتوحة';

  @override
  String get clearSearch => 'مسح البحث';

  @override
  String get seekAudio => 'الموضع في التسجيل';

  @override
  String removeModelTitle(String name) {
    return 'إزالة $name؟';
  }

  @override
  String removeModelBody(String size) {
    return 'يوفّر ذلك $size. لاستخدام النموذج من جديد، عليك تنزيله مرة أخرى.';
  }

  @override
  String get wifiHint => 'التنزيل كبير، والأفضل أن يكون عبر Wi-Fi.';

  @override
  String etaHours(int h, int m) {
    return '$h س $m د';
  }

  @override
  String etaMinutes(int m) {
    String _temp0 = intl.Intl.pluralLogic(
      m,
      locale: localeName,
      other: '$m دقيقة',
      many: '$m دقيقة',
      few: '$m دقائق',
      two: 'دقيقتان',
      one: 'دقيقة واحدة',
    );
    return '$_temp0';
  }

  @override
  String get etaSoon => 'أقل من دقيقة';

  @override
  String get errSpace => 'لا توجد مساحة تخزين كافية لهذا النموذج';

  @override
  String tooBigForPhone(String gb) {
    return 'ذاكرة هذا الهاتف $gb غيغابايت: قد يُغلق هذا النموذج التطبيق أثناء عمله';
  }

  @override
  String get pausedInterrupted => 'توقّف بسبب مكالمة أو تغيّر الميكروفون';

  @override
  String get micStarting => 'تجهيز الميكروفون';

  @override
  String get failedTooLong =>
      'تحتاج هذه الملاحظة إلى ذاكرة أكبر من المتاح في هذا الهاتف. أغلق التطبيقات الأخرى وحاول مجددًا.';

  @override
  String get failedAudioMissing =>
      'ملف التسجيل مفقود، لذا لا يمكن تفريغ هذه الملاحظة.';

  @override
  String get modelCrashHint =>
      'لُخّصت بالقواعد المدمجة: احتاج نموذج التلخيص إلى ذاكرة أكبر من المتاح في هذا الهاتف.';

  @override
  String get untitled => 'ملاحظة بلا عنوان';

  @override
  String openTasks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count مهمة مفتوحة',
      many: '$count مهمة مفتوحة',
      few: '$count مهام مفتوحة',
      two: 'مهمتان مفتوحتان',
      one: 'مهمة مفتوحة واحدة',
    );
    return '$_temp0';
  }

  @override
  String get today => 'اليوم';

  @override
  String get yesterday => 'أمس';

  @override
  String get recording => 'جارٍ التسجيل';

  @override
  String get paused => 'متوقف مؤقتًا';

  @override
  String get pause => 'إيقاف مؤقت';

  @override
  String get resume => 'استئناف';

  @override
  String get done => 'تم';

  @override
  String get discard => 'حذف';

  @override
  String get discardTitle => 'حذف هذا التسجيل؟';

  @override
  String get discardBody => 'سيُحذف الصوت من هذا الهاتف.';

  @override
  String get keepRecording => 'متابعة التسجيل';

  @override
  String get micDeniedTitle => 'الميكروفون مغلق لصدى';

  @override
  String get micDeniedBody =>
      'اسمح بالوصول إلى الميكروفون من إعدادات النظام لتسجيل الملاحظات.';

  @override
  String get openSettings => 'فتح الإعدادات';

  @override
  String get listeningLocal => 'الاستماع على هذا الهاتف';

  @override
  String get tabSummary => 'الملخّص';

  @override
  String get tabTranscript => 'النص';

  @override
  String get tasks => 'المهام';

  @override
  String get noTasks => 'لا مهام في هذه الملاحظة';

  @override
  String summaryBy(String engine) {
    return 'كُتب على هذا الهاتف بواسطة $engine';
  }

  @override
  String get summaryHeuristic =>
      'ملخّص سريع على هذا الهاتف. أضف نموذجًا لغويًا لملخّصات أفضل.';

  @override
  String get summaryQuick => 'ملخّص سريع كُتب على هذا الهاتف.';

  @override
  String get addModel => 'إضافة نموذج';

  @override
  String get rethink => 'لخّص من جديد';

  @override
  String get editLine => 'تعديل السطر';

  @override
  String get editHint =>
      'اضغط على كلمة للانتقال إليها. اضغط مطوّلًا على سطر لتصحيحه.';

  @override
  String get save => 'حفظ';

  @override
  String get cancel => 'إلغاء';

  @override
  String get share => 'مشاركة';

  @override
  String get shareText => 'نص عادي';

  @override
  String get shareMarkdown => 'ماركداون';

  @override
  String get shareAudio => 'ملف صوتي';

  @override
  String get copy => 'نسخ النص';

  @override
  String get copied => 'تم النسخ';

  @override
  String get rename => 'إعادة التسمية';

  @override
  String get titleHint => 'العنوان';

  @override
  String get deleteNote => 'حذف الملاحظة';

  @override
  String get deleteTitle => 'حذف هذه الملاحظة؟';

  @override
  String get deleteBody => 'سيُحذف الصوت والنص والملخّص من هذا الهاتف.';

  @override
  String get delete => 'حذف';

  @override
  String get noSpeech => 'لم يُعثر على كلام في هذا التسجيل';

  @override
  String get retry => 'حاول مجددًا';

  @override
  String get transcribeNow => 'تنزيل نموذج الكلام';

  @override
  String get waitingTranscript => 'يظهر النص هنا بعد أن يستمع صدى للتسجيل';

  @override
  String get modelsTitle => 'النماذج على الهاتف';

  @override
  String get modelsIntro =>
      'تعمل النماذج على هذا الهاتف. نزّلها مرة واحدة، ثم يعمل صدى دون إنترنت، حتى في وضع الطيران.';

  @override
  String get kindSpeech => 'تحويل الكلام إلى نص';

  @override
  String get kindBrain => 'الملخّصات والمهام';

  @override
  String get kindSearch => 'البحث بالمعنى';

  @override
  String get download => 'تنزيل';

  @override
  String get resumeDownload => 'استئناف';

  @override
  String get remove => 'إزالة';

  @override
  String get ready => 'جاهز';

  @override
  String get verifying => 'جارٍ التحقق من الملف';

  @override
  String get recommended => 'موصى به';

  @override
  String get inUse => 'قيد الاستخدام';

  @override
  String get use => 'استخدام';

  @override
  String ramNeeded(int gb) {
    return 'يحتاج إلى نحو $gb غيغابايت من الذاكرة';
  }

  @override
  String timeLeft(String time) {
    return 'المتبقي: $time';
  }

  @override
  String get errNetwork => 'توقف التنزيل. تحقّق من الاتصال ثم استأنف.';

  @override
  String get errChecksum => 'لم يطابق الملف بصمته، فحُذف. حاول مجددًا.';

  @override
  String get errStorage => 'تعذّر حفظ الملف على هذا الهاتف. حاول مجددًا.';

  @override
  String get descWhisperBase => 'سريع. جيد للكلام الواضح بالعربية والإنجليزية.';

  @override
  String get descWhisperSmall =>
      'أبطأ، وأفضل بوضوح مع اللهجات والأماكن الصاخبة.';

  @override
  String get descQwenSmall => 'نموذج خفيف يناسب أغلب الهواتف.';

  @override
  String get descQwenLarge => 'ملخّصات عربية أفضل. يحتاج إلى هاتف أحدث.';

  @override
  String get descEmbedding =>
      'يجد الملاحظات بحسب موضوعها، بالعربية والإنجليزية.';

  @override
  String get setupTitle => 'جهّز التفريغ';

  @override
  String setupBody(String size) {
    return 'نزّل Whisper ‏($size) مرة واحدة. بعدها يتحوّل الكلام إلى نص هنا، دون إنترنت.';
  }

  @override
  String get settingsTitle => 'الإعدادات';

  @override
  String get appearance => 'المظهر';

  @override
  String get themeSystem => 'النظام';

  @override
  String get themeLight => 'فاتح';

  @override
  String get themeDark => 'داكن';

  @override
  String get appLanguage => 'لغة التطبيق';

  @override
  String get languageSystem => 'لغة الهاتف';

  @override
  String get speechLanguage => 'لغة الكلام';

  @override
  String get speechAuto => 'اكتشاف تلقائي';

  @override
  String get speechArabic => 'العربية';

  @override
  String get speechEnglish => 'الإنجليزية';

  @override
  String get speechLanguageHelp =>
      'ثبّت العربية إن خلط صدى بين الدارجة ولغة أخرى.';

  @override
  String get smartSearch => 'البحث بالمعنى';

  @override
  String get smartSearchHelp =>
      'يجد الملاحظات بحسب موضوعها، لا بالكلمات المطابقة فقط.';

  @override
  String get brainOff => 'ملخّصات سريعة فقط';

  @override
  String get brainNotDownloaded =>
      'لم يُنزَّل بعد: ملخّصات سريعة إلى أن يُنزَّل.';

  @override
  String get privacyTitle => 'الخصوصية';

  @override
  String get privacyBody =>
      'لا يُرفع الصوت ولا النص ولا الملخّص إلى أي مكان. لا حساب ولا خادم ولا تتبّع. الاستخدام الوحيد للشبكة هو تنزيل النماذج التي تختارها. وإذا جهّزت هاتفًا جديدًا من هذا الهاتف مباشرةً، فقد ينقل أندرويد ملاحظاتك إليه.';

  @override
  String get storage => 'التخزين';

  @override
  String storageUsed(String notes, String models) {
    return 'الملاحظات $notes · النماذج $models';
  }

  @override
  String get deleteAll => 'حذف كل الملاحظات';

  @override
  String get deleteAllTitle => 'حذف كل الملاحظات؟';

  @override
  String get deleteAllBody =>
      'ستُحذف كل التسجيلات والنصوص والملخّصات. تبقى النماذج.';

  @override
  String get about => 'حول التطبيق';

  @override
  String version(String v) {
    return 'الإصدار $v';
  }

  @override
  String get onbTitle => 'تكلّم، ويكتب صدى.';

  @override
  String get onbPoint1 => 'يفرّغ العربية والإنجليزية على هاتفك';

  @override
  String get onbPoint2 => 'ملخّصات ومهام بلا سحابة';

  @override
  String get onbPoint3 => 'اعثر على أي ملاحظة بحسب موضوعها';

  @override
  String get onbCta => 'ابدأ';

  @override
  String get models => 'النماذج';

  @override
  String notesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ملاحظة',
      many: '$count ملاحظة',
      few: '$count ملاحظات',
      two: 'ملاحظتان',
      one: 'ملاحظة واحدة',
      zero: 'لا ملاحظات',
    );
    return '$_temp0';
  }

  @override
  String get findInTranscript => 'ابحث في النص';

  @override
  String matchesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نتيجة',
      many: '$count نتيجة',
      few: '$count نتائج',
      two: 'نتيجتان',
      one: 'نتيجة واحدة',
      zero: 'لا نتائج',
    );
    return '$_temp0';
  }

  @override
  String get playbackSpeed => 'سرعة التشغيل';

  @override
  String get back10 => 'رجوع 10 ثوانٍ';

  @override
  String get fwd10 => 'تقديم 10 ثوانٍ';

  @override
  String get play => 'تشغيل';

  @override
  String get noteDeleted => 'حُذفت الملاحظة';

  @override
  String get allDeleted => 'حُذفت كل الملاحظات';

  @override
  String get searchNotDownloaded => 'يحتاج إلى نموذج البحث، ولم يُنزَّل بعد.';

  @override
  String get nextMatch => 'النتيجة التالية';

  @override
  String get previousMatch => 'النتيجة السابقة';
}
