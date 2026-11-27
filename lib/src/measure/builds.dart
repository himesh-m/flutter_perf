import 'dart:io';

import 'package:flutter_perf/src/config.dart';
import 'package:flutter_perf/src/measure/shell.dart';

/// Release build sizes: the arm64 APK people download, and the iOS app bundle.
class Builds {
  Builds(this.config, this.shell);

  final PerfConfig config;
  final Shell shell;

  /// KB of the arm64 release APK, built with Dart symbols split out like a real release.
  Future<int?> apkKb() async {
    if (!Directory('${config.root}/android').existsSync()) return null;
    shell.step('building the Android release APK');
    final ProcessResult r = await shell.run('flutter', <String>[
      'build',
      'apk',
      '--release',
      ...config.targetArgs,
      '--target-platform',
      'android-arm64',
      '--split-per-abi',
      '--obfuscate',
      '--split-debug-info=build/flutter_perf/debug-info',
    ], log: 'apk');
    if (r.exitCode != 0) return _failed('APK build', 'apk');
    final Directory out = Directory(
      '${config.root}/build/app/outputs/flutter-apk',
    );
    final List<File> apks = out.existsSync()
        ? out
              .listSync()
              .whereType<File>()
              .where(
                (File f) =>
                    f.path.contains('arm64') && f.path.endsWith('release.apk'),
              )
              .toList()
        : <File>[];
    apks.sort(
      (File a, File b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
    );
    return apks.isEmpty ? null : apks.first.lengthSync() ~/ 1024;
  }

  /// KB of the unsigned release Runner.app (macOS only).
  Future<int?> iosAppKb() async {
    if (!Platform.isMacOS || !Directory('${config.root}/ios').existsSync())
      return null;
    shell.step('building the iOS release app (unsigned)');
    final ProcessResult r = await shell.run('flutter', <String>[
      'build',
      'ios',
      '--release',
      '--no-codesign',
      ...config.targetArgs,
      '--obfuscate',
      '--split-debug-info=build/flutter_perf/debug-info',
    ], log: 'ios');
    if (r.exitCode != 0) return _failed('iOS build', 'ios');
    final Directory out = Directory('${config.root}/build/ios/iphoneos');
    final Directory? app = out.existsSync()
        ? out
              .listSync()
              .whereType<Directory>()
              .where((Directory d) => d.path.endsWith('.app'))
              .firstOrNull
        : null;
    if (app == null) return null;
    return app
            .listSync(recursive: true)
            .whereType<File>()
            .fold<int>(0, (int sum, File f) => sum + f.lengthSync()) ~/
        1024;
  }

  Null _failed(String what, String log) {
    stdout.writeln('flutter_perf: $what failed - see ${shell.logPath(log)}');
    return null;
  }
}
