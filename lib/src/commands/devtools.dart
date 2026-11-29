import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/device.dart';
import 'package:flutter_perf/src/measure/shell.dart';
import 'package:flutter_perf/src/measure/timings.dart';

/// Runs the app in profile mode on the phone, with the same flavor and entry as a report, so
/// DevTools shows the numbers the scorecard measured. Returns flutter run's exit code.
Future<int> runDevtools(PerfConfig config, {String? deviceId}) async {
  final Shell shell = Shell(
    config.root,
    '${config.root}/build/flutter_perf-devtools',
  );
  final Device? device = await Device.find(shell, id: deviceId);
  if (device == null) {
    stderr.writeln(
      'flutter_perf: no phone plugged in - plug one in by USB (DevTools needs profile mode on a real device)',
    );
    return 1;
  }
  if (device.ios && device.wireless && deviceId == null) {
    stderr.writeln(
      'flutter_perf: ${device.name.trim()} is on Wi-Fi - plug it in by USB, or pass --device ${device.id} to try anyway',
    );
    return 1;
  }
  final List<String> args = <String>[
    'run',
    '--profile',
    '-d',
    device.id,
    ...Timings(config, shell, device, out: '').appArgs,
  ];
  stdout.writeln('flutter_perf: flutter ${args.join(' ')}');
  stdout.writeln(
    'flutter_perf: once it starts, press v to open DevTools. Performance: turn on "Track widget builds" '
    'to see which widgets cost the most; Memory: watch the heap while you scroll; q quits.',
  );
  final Process p = await Process.start(
    'flutter',
    args,
    workingDirectory: config.root,
    mode: ProcessStartMode.inheritStdio,
  );
  return p.exitCode;
}
