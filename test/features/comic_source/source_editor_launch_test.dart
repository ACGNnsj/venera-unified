import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/source_script_files.dart';

void main() {
  test('macOS prefers Launch Services and falls back to code CLI', () async {
    final calls = <({String exe, List<String> args, bool shell})>[];
    final opened = await launchSourceEditor(
      '/tmp/demo.js',
      platform: TargetPlatform.macOS,
      run: (exe, args, {required bool runInShell}) async {
        calls.add((exe: exe, args: args, shell: runInShell));
        return ProcessResult(1, 0, '', '');
      },
    );
    expect(opened, isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.exe, '/usr/bin/open');
    expect(calls.single.args, ['-b', 'com.microsoft.VSCode', '/tmp/demo.js']);
    expect(calls.single.shell, isFalse);

    calls.clear();
    final fallback = await launchSourceEditor(
      '/tmp/demo.js',
      platform: TargetPlatform.macOS,
      run: (exe, args, {required bool runInShell}) async {
        calls.add((exe: exe, args: args, shell: runInShell));
        return ProcessResult(1, exe == '/usr/bin/open' ? 1 : 0, '', '');
      },
    );
    expect(fallback, isTrue);
    expect(calls.map((c) => c.exe), ['/usr/bin/open', 'code']);
    expect(calls.every((c) => !c.shell), isTrue);
  });

  test('Linux launches code directly without a shell', () async {
    final calls = <({String exe, List<String> args, bool shell})>[];
    final opened = await launchSourceEditor(
      '/tmp/demo & test.js',
      platform: TargetPlatform.linux,
      run: (exe, args, {required bool runInShell}) async {
        calls.add((exe: exe, args: args, shell: runInShell));
        return ProcessResult(1, 0, '', '');
      },
    );
    expect(opened, isTrue);
    expect(calls.single.exe, 'code');
    expect(calls.single.args, ['/tmp/demo & test.js']);
    expect(calls.single.shell, isFalse);
  });

  test(
    'Windows accepts safe absolute paths and rejects unsafe paths',
    () async {
      final calls = <({String exe, List<String> args, bool shell})>[];
      Future<ProcessResult> runner(
        String exe,
        List<String> args, {
        required bool runInShell,
      }) async {
        calls.add((exe: exe, args: args, shell: runInShell));
        return ProcessResult(1, 0, '', '');
      }

      expect(
        await launchSourceEditor(
          r'C:\Users\demo\source.js',
          platform: TargetPlatform.windows,
          run: runner,
        ),
        isTrue,
      );
      expect(calls, hasLength(1));
      expect(calls.single.exe, 'code');
      expect(calls.single.shell, isTrue);

      calls.clear();
      for (final unsafe in [
        r'relative\source.js',
        r'\root-relative\source.js',
        r'C:\Users\demo&calc.js',
        r'C:\Users\demo|calc.js',
        r'C:\Users\demo%TEMP%.js',
        'C:\\Users\\demo\ncalc.js',
      ]) {
        expect(
          await launchSourceEditor(
            unsafe,
            platform: TargetPlatform.windows,
            run: runner,
          ),
          isFalse,
          reason: 'expected unsafe path to be rejected: $unsafe',
        );
      }
      expect(calls, isEmpty);
    },
  );

  test(
    'SourceScriptFiles.openEditor throws ProcessException on failure',
    () async {
      final files = SourceScriptFiles(
        platform: TargetPlatform.linux,
        runEditor: (_, _, {required bool runInShell}) async =>
            ProcessResult(1, 127, '', 'not found'),
      );
      await expectLater(
        files.openEditor('/tmp/demo.js'),
        throwsA(isA<ProcessException>()),
      );
    },
  );
}
