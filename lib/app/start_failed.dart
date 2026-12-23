import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../core/widgets/layout.dart';
import '../l10n/gen/app_localizations.dart';
import 'app.dart';

/// Shown when the notes can't be opened (a full phone, for example), with a
/// way to try again. The app used to stay on a blank screen.
class StartFailedApp extends StatelessWidget {
  const StartFailedApp({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: sadaLocalizations,
        home: _StartFailed(onRetry: onRetry),
      );
}

class _StartFailed extends StatelessWidget {
  const _StartFailed({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: CenterOrScroll(
          padding: const EdgeInsets.all(Space.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.inventory_2_outlined, size: 40, color: context.palette.textMuted),
              const SizedBox(height: Space.lg),
              Text(l.startFailedTitle, textAlign: TextAlign.center, style: context.text.titleLarge),
              const SizedBox(height: Space.sm),
              Text(l.startFailedBody, textAlign: TextAlign.center, style: context.text.bodyMedium),
              const SizedBox(height: Space.xxl),
              FilledButton(onPressed: onRetry, child: Text(l.retry)),
            ],
          ),
        ),
      ),
    );
  }
}
