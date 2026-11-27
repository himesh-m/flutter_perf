import 'dart:convert';
import 'dart:io';

import 'package:flutter_perf/src/measure/shell.dart';

/// A phone plugged in for profile-mode timings.
class Device {
  const Device(this.id, this.name, this.ios, {this.wireless = false});

  final String id;
  final String name;
  final bool ios;

  /// Connected over Wi-Fi rather than a cable.
  final bool wireless;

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
      if (wanted) {
        return Device(
          '${d['id']}',
          '${d['name']}',
          platform == 'ios',
          wireless: await _wireless(shell, '${d['id']}'),
        );
      }
    }
    if (id != null)
      stderr.writeln('flutter_perf: no device $id - see flutter devices');
    return null;
  }
}

/// `flutter devices --machine` doesn't say how a device is connected; the plain list does.
Future<bool> _wireless(Shell shell, String id) async {
  final String? list = await shell.output('flutter', <String>['devices']);
  return (list ?? '')
      .split('\n')
      .any((String l) => l.contains(id) && l.contains('(wireless)'));
}
