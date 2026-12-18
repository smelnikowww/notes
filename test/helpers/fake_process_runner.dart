import 'dart:async';

import 'package:notes/core/archive/process_runner.dart';

class ProcessCall {
  ProcessCall({
    required this.executable,
    required this.args,
    required this.workingDirectory,
    required this.stdinText,
  });

  final String executable;
  final List<String> args;
  final String? workingDirectory;
  final String? stdinText;
}

typedef ProcessHandler = FutureOr<ProcessOutput> Function(ProcessCall call);

class FakeProcessRunner implements ProcessRunner {
  FakeProcessRunner(this.handler);

  final ProcessHandler handler;
  final List<ProcessCall> calls = [];

  @override
  Future<ProcessOutput> run(
    String executable,
    List<String> args, {
    String? workingDirectory,
    String? stdinText,
  }) async {
    final call = ProcessCall(
      executable: executable,
      args: List.unmodifiable(args),
      workingDirectory: workingDirectory,
      stdinText: stdinText,
    );
    calls.add(call);
    return handler(call);
  }
}

ProcessOutput okOutput([String stdout = '', String stderr = '']) {
  return ProcessOutput(exitCode: 0, stdout: stdout, stderr: stderr);
}

ProcessOutput failOutput({int exitCode = 2, String stderr = 'failed'}) {
  return ProcessOutput(exitCode: exitCode, stdout: '', stderr: stderr);
}
