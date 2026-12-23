import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/providers.dart';
import '../models/model_catalog.dart';

@immutable
class Settings {
  const Settings({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.speechLanguage = 'auto',
    this.speechModelId = 'whisper-base',
    this.brainModelId = 'qwen3.5-0.8b',
    this.smartSearch = true,
    this.onboarded = false,
  });

  final ThemeMode themeMode;

  /// null follows the phone.
  final String? localeCode;

  /// 'auto', 'ar' or 'en'. Pinning Arabic helps with Maghrebi dialects.
  final String speechLanguage;
  final String speechModelId;

  /// 'off' keeps the on-device heuristic only.
  final String brainModelId;
  final bool smartSearch;
  final bool onboarded;

  Settings copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    bool clearLocale = false,
    String? speechLanguage,
    String? speechModelId,
    String? brainModelId,
    bool? smartSearch,
    bool? onboarded,
  }) =>
      Settings(
        themeMode: themeMode ?? this.themeMode,
        localeCode: clearLocale ? null : (localeCode ?? this.localeCode),
        speechLanguage: speechLanguage ?? this.speechLanguage,
        speechModelId: speechModelId ?? this.speechModelId,
        brainModelId: brainModelId ?? this.brainModelId,
        smartSearch: smartSearch ?? this.smartSearch,
        onboarded: onboarded ?? this.onboarded,
      );
}

class SettingsController extends Notifier<Settings> {
  SharedPreferences get _prefs => ref.read(prefsProvider);

  @override
  Settings build() {
    final p = _prefs;
    // A value this version doesn't know (written by a newer one, or a model
    // that left the catalog) falls back instead of stopping the app at start.
    String known(String key, Iterable<String> values, String fallback) {
      final v = p.getString(key);
      return values.contains(v) ? v! : fallback;
    }

    final locale = p.getString('locale');
    return Settings(
      themeMode: ThemeMode.values.byName(known('theme', ThemeMode.values.map((m) => m.name), 'system')),
      localeCode: locale == 'ar' || locale == 'en' ? locale : null,
      speechLanguage: known('speechLanguage', const ['auto', 'ar', 'en'], 'auto'),
      speechModelId: known('speechModel', modelsOf(ModelKind.speech).map((m) => m.id), 'whisper-base'),
      brainModelId: known('brainModel', ['off', ...modelsOf(ModelKind.brain).map((m) => m.id)], 'qwen3.5-0.8b'),
      smartSearch: p.getBool('smartSearch') ?? true,
      onboarded: p.getBool('onboarded') ?? false,
    );
  }

  void setTheme(ThemeMode m) {
    state = state.copyWith(themeMode: m);
    _prefs.setString('theme', m.name);
  }

  void setLocale(String? code) {
    state = code == null ? state.copyWith(clearLocale: true) : state.copyWith(localeCode: code);
    code == null ? _prefs.remove('locale') : _prefs.setString('locale', code);
  }

  void setSpeechLanguage(String v) {
    state = state.copyWith(speechLanguage: v);
    _prefs.setString('speechLanguage', v);
  }

  void setSpeechModel(String id) {
    state = state.copyWith(speechModelId: id);
    _prefs.setString('speechModel', id);
  }

  void setBrainModel(String id) {
    state = state.copyWith(brainModelId: id);
    _prefs.setString('brainModel', id);
  }

  void setSmartSearch(bool v) {
    state = state.copyWith(smartSearch: v);
    _prefs.setBool('smartSearch', v);
  }

  void markOnboarded() {
    state = state.copyWith(onboarded: true);
    _prefs.setBool('onboarded', true);
  }
}
