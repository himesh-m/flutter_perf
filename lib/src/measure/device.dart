import 'dart:convert';
import 'dart:io';

import 'package:flutter_perf/src/measure/shell.dart';

/// A phone plugged in for profile-mode timings.
class Device {
  const Device(this.id, this.name, this.ios);

  final String id;
  final String name;
  final bool ios;

  /// The device with [id], or else the first plugged-in phone. Simulators and emulators are
  /// skipped unless asked for by id: their timings mean nothing in profile mode.
  static Future<Device?> find(Shell shell, {String? id}) async {
    final String? raw = await shell.output('flutter', <String>[
      'devices',
      '--machine',
    ]);
    if (raw == null) return null;
    final int start = raw.indexOf('[');
    if (start < 0) return null;
    final Object? list;
    try {
      list = jsonDecode(raw.substring(start));
    } on FormatException {
      return null;
    }
    if (list is! List<Object?>) return null;
    for (final Object? d in list) {
      if (d is! Map<String, Object?>) continue;
      final String platform = '${d['targetPlatform']}';
      final bool phone = platform == 'ios' || platform.startsWith('android');
      final bool wanted = id == null
          ? phone && d['emulator'] == false && d['isSupported'] != false
          : d['id'] == id;
      if (wanted)
        return Device('${d['id']}', '${d['name']}', platform == 'ios');
    }
    if (id != null)
      stderr.writeln('flutter_perf: no device $id - see flutter devices');
    return null;
  }
}
