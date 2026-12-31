import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:path/path.dart' as p;

final _cmdMetacharacters = RegExp(r'[&|<>^%!"()\r\n]');

typedef SourceEditorProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  required bool runInShell,
});

/// Opens [path] in VS Code reliably across desktop platforms, returning whether
/// the launch was accepted.
Future<bool> launchSourceEditor(
  String path, {
  TargetPlatform? platform,
  SourceEditorProcessRunner run = Process.run,
}) async {
  Future<bool> attempt(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    try {
      final result = await run(executable, arguments, runInShell: runInShell);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  switch (platform ?? defaultTargetPlatform) {
    case TargetPlatform.macOS:
      // Launch Services does not require the Terminal's PATH.
      if (await attempt('/usr/bin/open', [
        '-b',
        'com.microsoft.VSCode',
        path,
      ])) {
        return true;
      }
      return attempt('code', [path]);
    case TargetPlatform.windows:
      // Windows VS Code installs a code.cmd launcher; batch files interpret
      // shell metacharacters even without runInShell.
      if (!p.windows.isAbsolute(path) ||
          p.windows.isRootRelative(path) ||
          _cmdMetacharacters.hasMatch(path)) {
        return false;
      }
      return attempt('code', [path], runInShell: true);
    case TargetPlatform.linux:
      return attempt('code', [path]);
    default:
      return false;
  }
}

/// File/process boundary for editing. All paths belong to the caller's
/// captured session; no late operation resolves the application's paths again.
class SourceScriptFiles {
  const SourceScriptFiles({this.platform, this.runEditor = Process.run});

  final TargetPlatform? platform;
  final SourceEditorProcessRunner runEditor;

  Future<String> read(String path) => File(path).readAsString();

  Future<String> createDraft({
    required String sourcePath,
    required String cachePath,
  }) async {
    final root = Directory(p.join(cachePath, 'source_edit'));
    await root.create(recursive: true);
    final directory = await root.createTemp('session-');
    final draft = await File(sourcePath)
        .copy(p.join(directory.path, p.basename(sourcePath)));
    // An external editor can keep this file open after its reload dialog
    // closes, or even after launch reports failure. Leave it in the cache.
    return draft.path;
  }

  Future<void> openEditor(String path) async {
    final opened = await launchSourceEditor(
      path,
      platform: platform,
      run: runEditor,
    );
    if (!opened) {
      throw ProcessException('code', [path], 'Could not launch VS Code', 1);
    }
  }
}
