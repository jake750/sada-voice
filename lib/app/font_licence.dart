import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Shows the licence of the fonts next to the packages' own. The Open Font
/// License asks for its text to come with the fonts, and only the repository
/// had a copy.
void registerFontLicence() => LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(
        const ['IBM Plex Sans Arabic', 'IBM Plex Mono'],
        await rootBundle.loadString('assets/fonts/OFL.txt'),
      );
    });
