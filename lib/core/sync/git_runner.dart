import 'dart:async';
import 'dart:convert';
import 'dart:io';

class GitProcessResult {
  const GitProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

abstract interface class GitRunner {
  Future<GitProcessResult> run(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
  });
}

class SystemGitRunner implements GitRunner {
  const SystemGitRunner({this.timeout = const Duration(minutes: 5)});

  final Duration timeout;

  @override
  Future<GitProcessResult> run(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
  }) async {
    final process = await Process.start(
      executable,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: false,
    );
    final out = StringBuffer();
    final err = StringBuffer();
    final outDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(out.write)
        .asFuture<void>();
    final errDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(err.write)
        .asFuture<void>();
    if (stdinText != null) {
      process.stdin.write(stdinText);
    }
    try {
      await process.stdin.close();
    } on IOException {
      // Process may close stdin early.
    }
    final int exitCode;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await outDone.catchError((_) {});
      await errDone.catchError((_) {});
      throw GitTimeoutException(executable, timeout);
    }
    await Future.wait([outDone, errDone]);
    return GitProcessResult(
      exitCode: exitCode,
      stdout: out.toString(),
      stderr: err.toString(),
    );
  }
}

class GitTimeoutException implements Exception {
  const GitTimeoutException(this.executable, this.timeout);
  final String executable;
  final Duration timeout;

  @override
  String toString() =>
      'GitTimeoutException($executable, ${timeout.inSeconds}s)';
}
