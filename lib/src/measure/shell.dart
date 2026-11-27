import 'dart:convert';
import 'dart:io';

/// Runs flutter, dart, git and the like in a project, logging each command's output.
class Shell {
  Shell(this.root, this.logDir);

  final String root;
  final String logDir;
  final Stopwatch _clock = Stopwatch()..start();

  /// Prints a progress line with the time since the run started.
  void step(String message) =>
      stdout.writeln('flutter_perf: $message (${_clock.elapsed.inSeconds}s)');

  /// Runs [exe] with [args] in the project, writing its output to `<logDir>/<log>.log` when [log] is set.
  Future<ProcessResult> run(
    String exe,
    List<String> args, {
    String? log,
    Map<String, String>? env,
  }) async {
    final ProcessResult r = await Process.run(
      exe,
      args,
      workingDirectory: root,
      environment: env,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: Platform.isWindows,
    );
    if (log != null) {
      Directory(logDir).createSync(recursive: true);
      File('$logDir/$log.log').writeAsStringSync(
        '\$ $exe ${args.join(' ')}\n${r.stdout}\n${r.stderr}',
      );
    }
    return r;
  }

  /// [run], returning trimmed stdout, or null when it fails.
  Future<String?> output(String exe, List<String> args) async {
    final ProcessResult r = await run(exe, args);
    return r.exitCode == 0 ? '${r.stdout}'.trim() : null;
  }

  String logPath(String log) => '$logDir/$log.log';
}
