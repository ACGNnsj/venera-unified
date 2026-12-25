import 'dart:convert';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_qjs/flutter_qjs.dart' show JSInvokable;
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/js_engine.dart';

import 'parser.dart';
import 'source.dart';
import 'source_data_storage.dart';
import 'source_repositories.dart';
import 'source_configuration.dart';
import 'source_mutation_failure.dart';
import 'source_script_checkpoint.dart';

mixin ComicSourceManagerMutations on ChangeNotifier {
  @protected
  List<ComicSource> get mutationSources;
  @protected
  SourceDataStorage get dataStorage;
  @protected
  Future<T> mutate<T>(
    Future<T> Function() action, {
    bool acceptedInitialization = false,
  });
  @protected
  Future<void> initializeSource(
    ComicSource source, {
    bool settleOnFailure = false,
  });
  @protected
  void retireSourceDataWrites(ComicSource source);
  @protected
  Future<void> attempt(
    List<SourceMutationError> failures,
    String stage,
    FutureOr<void> Function() action,
  );
  @protected
  Never throwRecovery(
    List<SourceMutationError> failures, {
    String? recoveryPath,
  });
  ComicSource? find(String key);
  List<ComicSource> all();
  void updateAvailableUpdates(Map<String, String> updates);
  void notifyStateChange();
  void clearSourceUpdate(String key);

  Future<void> reloadForDebug() => mutate(() async {
    final errors = <String>[];
    for (final source in all().where((source) => source.filePath.isNotEmpty)) {
      try {
        await _replaceScript(
          source,
          await File(source.filePath).readAsString(),
          validate: () {},
        );
      } catch (error) {
        errors.add('${source.name}: $error');
      }
    }
    notifyListeners();
    if (errors.isNotEmpty) throw ComicSourceParseException(errors.join('\n'));
  });

  Future<void> _finishMutation(
    ComicSource source,
    ComicSourceParser parser, {
    required String dataPath,
    ComicSource? previous,
    List<SourceMutationError> failures = const [],
    SourceScriptCheckpoint? checkpoint,
  }) async {
    final errors = List<SourceMutationError>.of(failures);
    var committed = checkpoint == null;
    if (checkpoint != null) {
      await attempt(errors, 'persist source commit decision', () {
        checkpoint.transaction.commit();
        committed = true;
      });
      if (!committed) {
        await attempt(errors, 'freeze unresolved source writes', () {
          source.freezeDataWrites();
        });
      }
    }
    await attempt(errors, 'commit source runtime', parser.commit);
    if (previous != null) {
      await attempt(
        errors,
        'retire previous source writes',
        () => retireSourceDataWrites(previous),
      );
      await attempt(
        errors,
        'release previous source callbacks',
        previous.disposeRuntimeCallbacks,
      );
      await attempt(
        errors,
        'clear source update',
        () => clearSourceUpdate(source.key),
      );
    }
    await attempt(
      errors,
      'publish committed source data',
      source.publishDataWrites,
    );
    await attempt(errors, 'publish source registry', notifyListeners);
    if (checkpoint != null && committed && errors.isEmpty) {
      await attempt(
        errors,
        'clean committed script backup',
        () => finishSourceStorageRecovery(dataPath, checkpoint.discard),
      );
    }
    if (checkpoint != null) {
      await attempt(errors, 'release source transaction', checkpoint.close);
    }
    if (errors.isNotEmpty) {
      throw SourceMutationFailure(
        state: SourceMutationState.applied,
        failures: errors,
        recoveryPath: checkpoint?.directory.path,
      );
    }
  }

  Future<List<SourceMutationError>> _commitSourceData(
    ComicSource source,
    SourceScriptCheckpoint checkpoint,
  ) async {
    try {
      await source.commitDataWrites(
        publish: false,
        beforeWrite: checkpoint.transaction.recordData,
      );
      return [];
    } on SourceMutationFailure catch (error, stack) {
      if (error.state != SourceMutationState.applied) rethrow;
      // Keep the data staging path as well as each nested file/cleanup failure.
      return [(stage: 'commit source data', error: error, stack: stack)];
    }
  }

  Future<void> _decideSourceRollback(
    SourceScriptCheckpoint? checkpoint,
    ComicSource? unresolved,
    List<SourceMutationError> failures,
  ) async {
    if (checkpoint == null) return;
    try {
      checkpoint.transaction.decideRollback();
    } catch (error, stack) {
      failures.add((
        stage: 'persist source rollback decision',
        error: error,
        stack: stack,
      ));
      if (unresolved != null) {
        await attempt(failures, 'freeze unresolved source writes', () {
          unresolved.freezeDataWrites();
        });
      }
      await attempt(
        failures,
        'release unresolved transaction',
        checkpoint.close,
      );
      throwRecovery(failures, recoveryPath: checkpoint.directory.path);
    }
  }

  Future<ComicSource> installScript({
    required String js,
    required String fileName,
    required SourceOrigin origin,
    String? expectedKey,
    required void Function() beforeInstall,
  }) => mutate(() async {
    beforeInstall();
    final path = App.dataPath;
    ComicSource? source;
    SourceConfigurationChange? configuration;
    SourceScriptCheckpoint? checkpoint;
    final parser = ComicSourceParser(dataStorage: dataStorage);
    List<SourceMutationError> committedErrors;
    try {
      fileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9_.()-]'), '_');
      source = await parser.createAndParse(
        js,
        fileName,
        expectedKey: expectedKey,
        retainRollback: true,
        createFile: (file) async {
          checkpoint = await SourceScriptCheckpoint.prepare(
            dataPath: path,
            target: file,
            before: null,
            after: utf8.encode(js),
          );
          await checkpoint!.writeExpected();
        },
      );
      mutationSources.add(source);
      source.bindDataOwner();
      source.stageDataWrites();
      checkpoint!.transaction.bindKey(source.key);
      configuration = SourceConfigurationChange.register(
        source,
        origin: origin,
        dataPath: path,
      );
      await initializeSource(source, settleOnFailure: true);
      await configuration.apply(transaction: checkpoint!.transaction);
      await checkpoint!.verifyExpected();
      committedErrors = await _commitSourceData(source, checkpoint!);
    } catch (error, stack) {
      final failures = <SourceMutationError>[
        (stage: 'install source', error: error, stack: stack),
      ];
      await _decideSourceRollback(checkpoint, source, failures);
      await attempt(failures, 'restore source runtime', parser.rollback);
      if (source != null) {
        final failed = source;
        mutationSources.remove(failed);
        await attempt(
          failures,
          'close failed source writes',
          failed.closeDataWrites,
        );
      }
      if (checkpoint != null) {
        await attempt(failures, 'remove failed script', checkpoint!.restore);
      }
      if (configuration != null) {
        await attempt(
          failures,
          'restore source configuration',
          configuration.rollback,
        );
      }
      await attempt(failures, 'publish restored registry', notifyListeners);
      if (failures.length == 1 && checkpoint != null) {
        await attempt(
          failures,
          'clean failed installation backup',
          () => finishSourceStorageRecovery(path, checkpoint!.discard),
        );
      }
      if (checkpoint != null) {
        await attempt(
          failures,
          'release failed transaction',
          checkpoint!.close,
        );
      }
      throwRecovery(failures, recoveryPath: checkpoint?.directory.path);
    }
    await _finishMutation(
      source,
      parser,
      dataPath: path,
      failures: committedErrors,
      checkpoint: checkpoint,
    );
    return source;
  });

  /// Returns this mutation's exact replacement, even if another accepted
  /// operation changes the registry before the caller resumes.
  Future<ComicSource> replaceScript(
    ComicSource source,
    String js, {
    required void Function() validate,
    SourceOrigin? origin,
  }) => mutate(
    () => _replaceScript(source, js, validate: validate, origin: origin),
  );

  Future<ComicSource> _replaceScript(
    ComicSource source,
    String js, {
    required void Function() validate,
    SourceOrigin? origin,
  }) async {
    validate();
    final index = mutationSources.indexWhere((item) => item.key == source.key);
    if (index < 0 || !identical(mutationSources[index], source)) {
      throw ComicSourceParseException('The source is no longer installed.');
    }
    final path = App.dataPath;
    final parser = ComicSourceParser(dataStorage: dataStorage);
    final originalScript = await File(source.filePath).readAsBytes();
    SourceScriptCheckpoint? checkpoint;
    SourceConfigurationChange? configuration;
    ComicSource? replacement;
    SourceDataWriteFreeze? freeze;
    List<SourceMutationError> committedErrors;
    try {
      freeze = source.freezeDataWrites(captureData: true);
      await freeze.waitForWrites();
      replacement = await parser.parse(
        js,
        source.filePath,
        expectedKey: source.key,
        replacing: true,
        retainRollback: true,
      );
      replacement.stageDataWrites(initialData: freeze.data);
      mutationSources[index] = replacement;
      replacement.bindDataOwner();
      // Preserve the frozen memory snapshot even when init never calls saveData.
      await replacement.saveData();
      configuration = SourceConfigurationChange.register(
        replacement,
        origin: origin,
        dataPath: path,
      );
      await initializeSource(replacement, settleOnFailure: true);
      if (App.dataPath != path) {
        throw StateError(
          'Source replacement belongs to a different data directory',
        );
      }
      checkpoint = await SourceScriptCheckpoint.prepare(
        dataPath: path,
        target: File(source.filePath),
        before: originalScript,
        after: utf8.encode(js),
      );
      checkpoint.transaction.bindKey(source.key);
      await checkpoint.verifyOriginal();
      await checkpoint.writeExpected();
      await configuration.apply(transaction: checkpoint.transaction);
      await checkpoint.verifyExpected();
      committedErrors = await _commitSourceData(replacement, checkpoint);
    } catch (error, stack) {
      final failures = <SourceMutationError>[
        (stage: 'replace source', error: error, stack: stack),
      ];
      await _decideSourceRollback(checkpoint, replacement, failures);
      mutationSources[index] = source;
      await attempt(failures, 'restore source runtime', parser.rollback);
      if (replacement != null) {
        await attempt(
          failures,
          'close failed source writes',
          replacement.closeDataWrites,
        );
      }
      if (checkpoint != null) {
        await attempt(failures, 'restore source script', checkpoint.restore);
      }
      if (configuration != null) {
        await attempt(
          failures,
          'restore source configuration',
          configuration.rollback,
        );
      }
      if (freeze != null) {
        await attempt(failures, 'resume original source writes', freeze.resume);
      }
      await attempt(failures, 'publish restored registry', notifyListeners);
      if (failures.length == 1 && checkpoint != null) {
        await attempt(
          failures,
          'clean restored script backup',
          () => finishSourceStorageRecovery(path, checkpoint!.discard),
        );
      }
      if (checkpoint != null) {
        await attempt(failures, 'release failed transaction', checkpoint.close);
      }
      throwRecovery(failures, recoveryPath: checkpoint?.directory.path);
    }
    await _finishMutation(
      replacement,
      parser,
      dataPath: path,
      previous: source,
      failures: committedErrors,
      checkpoint: checkpoint,
    );
    return replacement;
  }

  Future<void> uninstallScript(
    ComicSource source, {
    void Function()? validate,
  }) => mutate(() async {
    validate?.call();
    final index = mutationSources.indexOf(source);
    if (index < 0 || !identical(find(source.key), source)) {
      throw ComicSourceParseException('The source is no longer installed.');
    }
    final path = App.dataPath;
    final file = File(source.filePath);
    final script = await file.exists() ? await file.readAsBytes() : null;
    final configuration = SourceConfigurationChange.remove(
      source.key,
      remainingSources: () =>
          mutationSources.where((item) => !identical(item, source)),
      dataPath: path,
    );
    SourceScriptCheckpoint? checkpoint;
    JSInvokable? restoreRuntime;
    SourceDataWriteFreeze? freeze;
    try {
      freeze = source.freezeDataWrites();
      await freeze.waitForWrites();
      restoreRuntime =
          JsEngine().runCode('''(() => {
        const previous = ComicSource.sources[${jsonEncode(source.key)}];
        return () => {
          if (ComicSource.sources[${jsonEncode(source.key)}] !== previous) {
            ComicSource.sources[${jsonEncode(source.key)}] = previous;
          }
        };
      })()''')
              as JSInvokable;
      checkpoint = await SourceScriptCheckpoint.prepare(
        dataPath: path,
        target: file,
        before: script,
        after: null,
      );
      checkpoint.transaction.bindKey(source.key);
      await configuration.apply(transaction: checkpoint.transaction);
      await checkpoint.verifyOriginal();
      await checkpoint.writeExpected();
      final removed = JsEngine().runCode(
        'delete ComicSource.sources[${jsonEncode(source.key)}];',
      );
      if (removed != true) throw StateError('Source runtime refused removal');
      mutationSources.remove(source);
    } catch (error, stack) {
      final failures = <SourceMutationError>[
        (stage: 'uninstall source', error: error, stack: stack),
      ];
      await _decideSourceRollback(checkpoint, null, failures);
      if (restoreRuntime != null) {
        await attempt(failures, 'restore uninstalled runtime', () {
          restoreRuntime!.invoke([]);
        });
        await attempt(
          failures,
          'release uninstalled runtime backup',
          restoreRuntime.free,
        );
      }
      if (checkpoint != null) {
        await attempt(
          failures,
          'restore uninstalled script',
          checkpoint.restore,
        );
      }
      await attempt(
        failures,
        'restore source configuration',
        configuration.rollback,
      );
      if (freeze != null) {
        await attempt(
          failures,
          'resume uninstalled source writes',
          freeze.resume,
        );
      }
      await attempt(failures, 'publish restored registry', notifyListeners);
      if (failures.length == 1 && checkpoint != null) {
        await attempt(
          failures,
          'clean restored script backup',
          () => finishSourceStorageRecovery(path, checkpoint!.discard),
        );
      }
      if (checkpoint != null) {
        await attempt(failures, 'release failed transaction', checkpoint.close);
      }
      throwRecovery(failures, recoveryPath: checkpoint?.directory.path);
    }
    final failures = <SourceMutationError>[];
    var committed = false;
    await attempt(failures, 'persist source removal decision', () {
      checkpoint!.transaction.commit();
      committed = true;
    });
    await attempt(
      failures,
      'release uninstalled runtime backup',
      restoreRuntime.free,
    );
    await attempt(
      failures,
      'retire uninstalled source writes',
      () => retireSourceDataWrites(source),
    );
    await attempt(
      failures,
      'release uninstalled source callbacks',
      source.disposeRuntimeCallbacks,
    );
    await attempt(failures, 'publish source removal', notifyListeners);
    if (committed && failures.isEmpty) {
      await attempt(
        failures,
        'clean uninstalled script backup',
        () => finishSourceStorageRecovery(path, checkpoint!.discard),
      );
    }
    await attempt(failures, 'release source transaction', checkpoint.close);
    if (failures.isNotEmpty) {
      throw SourceMutationFailure(
        state: SourceMutationState.applied,
        failures: failures,
        recoveryPath: checkpoint.directory.path,
      );
    }
  });
}
