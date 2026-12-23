import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/app.dart';
import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/layout.dart';
import '../../l10n/gen/app_localizations.dart';
import '../export/export.dart';
import '../models/model_catalog.dart';
import '../models/models_screen.dart';
import '../pipeline/pipeline.dart';

final _storageProvider = FutureProvider.autoDispose<(int, int)>((ref) async {
  ref.watch(notesProvider);
  ref.watch(modelManagerProvider.select((m) => m.values.where((s) => s.installed).length));
  final dir = ref.read(appDirProvider);
  Future<int> size(String sub) async {
    final d = Directory(p.join(dir.path, sub));
    if (!await d.exists()) return 0;
    var n = 0;
    await for (final f in d.list(recursive: true)) {
      if (f is File) n += await f.length();
    }
    return n;
  }

  return (await size('audio'), await size('models'));
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final pal = context.palette;
    final s = ref.watch(settingsProvider);
    final c = ref.read(settingsProvider.notifier);
    final storage = ref.watch(_storageProvider).value;
    // As text: a new set is never equal to the last one, so the whole screen
    // was built again on every tick of a download.
    final installed = ref
        .watch(modelManagerProvider.select((m) => [for (final e in m.entries) if (e.value.installed) e.key].join(',')))
        .split(',')
        .toSet();
    // What is really used, which can be another model than the one picked.
    final brainInUse = modelInUse(ModelKind.brain, s.brainModelId, installed.contains);
    final searchReady = modelsOf(ModelKind.search).any((m) => installed.contains(m.id));

    return Scaffold(
      appBar: AppBar(title: Text(l.settingsTitle)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(sideMargin(context), 0, sideMargin(context), Space.xxxl),
        children: [
          _Section(l.appearance),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.page),
            child: _ThemePicker(value: s.themeMode),
          ),
          const SizedBox(height: Space.lg),
          _ChoiceTile<String?>(
            title: l.appLanguage,
            value: s.localeCode,
            options: {null: l.languageSystem, 'en': 'English', 'ar': 'العربية'},
            onChanged: c.setLocale,
          ),
          _Section(l.kindSpeech),
          _ChoiceTile<String>(
            title: l.speechLanguage,
            subtitle: l.speechLanguageHelp,
            value: s.speechLanguage,
            options: {'auto': l.speechAuto, 'ar': l.speechArabic, 'en': l.speechEnglish},
            onChanged: (v) => c.setSpeechLanguage(v ?? 'auto'),
          ),
          _ChoiceTile<String>(
            title: l.kindBrain,
            subtitle: s.brainModelId != 'off' && brainInUse == null ? l.brainNotDownloaded : null,
            value: brainInUse ?? s.brainModelId,
            options: {
              'off': l.brainOff,
              for (final m in modelsOf(ModelKind.brain))
                if (installed.contains(m.id) || (m.id == s.brainModelId && brainInUse == null)) m.id: m.name,
            },
            onChanged: (v) => c.setBrainModel(v ?? 'off'),
          ),
          SwitchListTile(
            value: s.smartSearch,
            onChanged: c.setSmartSearch,
            title: Text(l.smartSearch),
            // On from the start, and nothing said that it did nothing yet.
            subtitle: Text(s.smartSearch && !searchReady ? '${l.smartSearchHelp}\n${l.searchNotDownloaded}' : l.smartSearchHelp),
            contentPadding: const EdgeInsets.symmetric(horizontal: Space.page),
          ),
          ListTile(
            title: Text(l.modelsTitle),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
          ),
          _Section(l.privacyTitle),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.page),
            child: Container(
              padding: const EdgeInsets.all(Space.lg),
              decoration: BoxDecoration(color: pal.surface, borderRadius: BorderRadius.circular(Radii.card), border: Border.all(color: pal.hairline)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 20, color: pal.textPrimary),
                  const SizedBox(width: Space.md),
                  Expanded(child: Text(l.privacyBody, style: context.text.bodyMedium)),
                ],
              ),
            ),
          ),
          _Section(l.storage),
          ListTile(
            title: Text(storage == null ? '…' : l.storageUsed(formatBytes(storage.$1), formatBytes(storage.$2))),
          ),
          ListTile(
            title: Text(l.deleteAll, style: TextStyle(color: pal.danger)),
            leading: Icon(Icons.delete_outline_rounded, color: pal.danger),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(l.deleteAllTitle),
                  content: Text(l.deleteAllBody),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: TextButton.styleFrom(foregroundColor: pal.danger),
                      child: Text(l.delete),
                    ),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
              ref.read(pipelineProvider.notifier).cancelAll();
              try {
                await ref.read(repositoryProvider).deleteAll();
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.allDeleted)));
              } on FileSystemException {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.deleteFailed)));
              }
              await NoteExport.clearSharedAudio();
            },
          ),
          _Section(l.about),
          // Both names in English; in Arabic they are the same word.
          ListTile(title: Text(l.appName == 'صدى' ? l.appName : '${l.appName} · صدى'), subtitle: Text(l.version('1.1.0'))),
          ListTile(
            title: Text(MaterialLocalizations.of(context).viewLicensesButtonLabel),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showLicensePage(context: context, applicationName: l.appName),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.page, Space.xxl, Space.page, Space.sm),
        child: Semantics(header: true, child: Text(text, style: context.text.labelMedium)),
      );
}

class _ChoiceTile<T> extends StatelessWidget {
  const _ChoiceTile({required this.title, required this.value, required this.options, required this.onChanged, this.subtitle});
  final String title;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    return ListTile(
      title: Text(title),
      subtitle: Text(subtitle == null ? (options[value] ?? '') : '${options[value] ?? ''}\n$subtitle'),
      isThreeLine: subtitle != null,
      trailing: const Icon(Icons.unfold_more_rounded),
      onTap: () async {
        final picked = await showModalBottomSheet<(T,)>(
          context: context,
          isScrollControlled: true,
          builder: (ctx) => SafeArea(
            // Scrolls when a large text size makes the choices taller than
            // the phone.
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.sm),
                  child: Text(title, style: ctx.text.titleMedium),
                ),
                for (final e in options.entries)
                  ListTile(
                    title: Text(e.value),
                    selected: e.key == value,
                    selectedColor: pal.textPrimary,
                    trailing: e.key == value ? Icon(Icons.check_rounded, color: pal.accentInk) : null,
                    onTap: () => Navigator.pop(ctx, (e.key,)),
                  ),
                const SizedBox(height: Space.sm),
              ],
            ),
          ),
        );
        if (picked != null) onChanged(picked.$1);
      },
    );
  }
}

/// Three-way theme picker; switching plays the circular reveal from the tap.
class _ThemePicker extends StatelessWidget {
  const _ThemePicker({required this.value});
  final ThemeMode value;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pal = context.palette;
    final items = [
      (ThemeMode.system, l.themeSystem, Icons.brightness_auto_rounded),
      (ThemeMode.light, l.themeLight, Icons.light_mode_rounded),
      (ThemeMode.dark, l.themeDark, Icons.dark_mode_rounded),
    ];
    return Row(
      children: [
        for (final it in items)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.xs),
              child: Builder(
                builder: (ctx) => MergeSemantics(
                  child: Semantics(
                    button: true,
                    selected: it.$1 == value,
                    child: GestureDetector(
                      onTapUp: (d) {
                        if (it.$1 != value) ThemeReveal.switchTo(ctx, it.$1, origin: d.globalPosition);
                      },
                      child: AnimatedContainer(
                        duration: Motion.of(context, Motion.calmDuration),
                        // 76 at the normal text size; grows with it.
                        height: 58 + MediaQuery.textScalerOf(context).scale(13) * 1.4,
                        decoration: BoxDecoration(
                          color: pal.surface,
                          borderRadius: BorderRadius.circular(Radii.card - 4),
                          border: Border.all(color: it.$1 == value ? pal.textPrimary : pal.hairline, width: it.$1 == value ? 1.5 : 1),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AnimatedRotation(
                              turns: it.$1 == value ? 0 : -.12,
                              duration: Motion.of(context, Motion.bounceDuration),
                              curve: Motion.bounce,
                              child: Icon(it.$3, color: it.$1 == value ? pal.textPrimary : pal.textMuted),
                            ),
                            const SizedBox(height: Space.xs + 2),
                            Text(it.$2, style: context.text.labelMedium?.copyWith(color: it.$1 == value ? pal.textPrimary : pal.textSecondary)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
