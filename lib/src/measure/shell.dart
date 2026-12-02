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
    Duration? timeout,
    Pattern? stopOn,
  }) async {
    final Process p = await Process.start(
      exe,
      args,
      workingDirectory: root,
      environment: env,
      runInShell: Platform.isWindows,
    );
    // Written as it arrives, so a long or stuck run can be followed (tail -f).
    IOSink? sink;
    if (log != null) {
      Directory(logDir).createSync(recursive: true);
      sink = File('$logDir/$log.log').openWrite()
        ..writeln('\$ $exe ${args.join(' ')}');
    }
    final StringBuffer out = StringBuffer();
    final StringBuffer err = StringBuffer();
    Future<void> pipe(
      Stream<List<int>> s,
      StringBuffer into,
    ) => s.transform(utf8.decoder).listen((String chunk) {
      into.write(chunk);
      sink?.write(chunk);
      // A line that means the rest would only wait (a failed build) ends the run now.
      if (stopOn != null && chunk.contains(stopOn)) {
        sink?.writeln('\nflutter_perf: stopped - this run cannot go on');
        p.kill();
      }
    }).asFuture<void>();
    final List<Object?> done = await Future.wait(<Future<Object?>>[
      if (timeout == null)
        p.exitCode
      else
        p.exitCode.timeout(
          timeout,
          onTimeout: () {
            sink?.writeln(
              '\nflutter_perf: stopped after ${timeout.inMinutes} min',
            );
            p.kill();
            return 124;
          },
        ),
      pipe(p.stdout, out),
      pipe(p.stderr, err),
    ]);
    await sink?.flush();
    await sink?.close();
    return ProcessResult(p.pid, done.first as int? ?? 1, '$out', '$err');
  }

  /// [run], returning trimmed stdout, or null when it fails.
  Future<String?> output(String exe, List<String> args) async {
    final ProcessResult r = await run(exe, args);
    return r.exitCode == 0 ? '${r.stdout}'.trim() : null;
  }

  String logPath(String log) => '$logDir/$log.log';
}
