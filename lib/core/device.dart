import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Threads for the models: up to four, leaving two cores for the app, so a
/// phone with four cores doesn't stutter while it transcribes.
int modelThreads([int? cores]) => math.max(2, math.min(4, (cores ?? Platform.numberOfProcessors) - 2));

/// Phone facts from the Android side (see MainActivity). Null when unknown,
/// so callers fall back to letting the user try.
abstract final class DeviceInfo {
  static const _channel = MethodChannel('sada/device');

  static int? _ram;

  /// Total RAM in bytes.
  static Future<int?> totalRam() async {
    if (_ram != null || !Platform.isAndroid) return _ram;
    try {
      return _ram = await _channel.invokeMethod<int>('totalRam');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Free bytes on the volume that holds [path].
  static Future<int?> freeBytes(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<int>('freeBytes', {'path': path});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// True when a model that wants [ramGb] would likely be killed for memory on
/// a phone with [totalRamBytes]. Phones report a little under their label
/// (a "6 GB" phone shows about 5.6), so allow 10 %.
bool tooBigForPhone(int ramGb, int? totalRamBytes) {
  if (totalRamBytes == null) return false;
  return totalRamBytes < ramGb * 1024 * 1024 * 1024 * .9;
}
