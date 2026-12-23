import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

YamlMap workflow(String name) =>
    loadYaml(File('.github/workflows/$name.yml').readAsStringSync()) as YamlMap;

List<YamlMap> steps(YamlMap job) => (job['steps'] as YamlList).cast<YamlMap>();

List<String> runs(YamlMap job) => steps(job)
    .where((step) => step.containsKey('run'))
    .map((step) => step['run'] as String)
    .toList();

int commandIndex(YamlMap job, String command) {
  final matches = steps(job).indexed
      .where(
        (entry) =>
            entry.$2['run'] is String &&
            (entry.$2['run'] as String).contains(command),
      )
      .toList();
  expect(matches, hasLength(1), reason: 'Expected one step for $command');
  return matches.single.$1;
}

YamlMap commandStep(YamlMap job, String command) =>
    steps(job)[commandIndex(job, command)];

Set<String> needs(YamlMap job) => switch (job['needs']) {
  String value => {value},
  YamlList values => values.cast<String>().toSet(),
  _ => <String>{},
};

void main() {
  final main = workflow('main');
  final mainJobs = main['jobs'] as YamlMap;
  final release = mainJobs['Release'] as YamlMap;
  final harmony = workflow('harmonyos-release');
  final harmonyJobs = (harmony['jobs'] as YamlMap).values
      .cast<YamlMap>()
      .toList();

  test('release waits for every gate under its committed distribution', () {
    expect(needs(release), {
      'Release_Metadata',
      'Quality',
      'Build',
      'HarmonyOS',
    });
    final metadata = mainJobs['Release_Metadata'] as YamlMap;
    expect(
      metadata['outputs']['bundled_harmonyos'],
      contains('steps.harmonyos_policy.outputs.bundled_release'),
    );
    final hap = mainJobs['HarmonyOS'] as YamlMap;
    expect(needs(hap), {'Release_Metadata', 'Quality'});
    expect(hap['uses'], './.github/workflows/harmonyos-release.yml');
    expect(
      hap['if'],
      "needs.Release_Metadata.outputs.bundled_harmonyos == 'true'",
    );
    expect(hap.containsKey('continue-on-error'), isFalse);
    final condition = (release['if'] as String).replaceAll(RegExp(r'\s+'), ' ');
    expect(condition, contains("always() && github.event_name == 'push'"));
    expect(condition, contains("startsWith(github.ref, 'refs/tags/v')"));
    for (final job in ['Release_Metadata', 'Quality', 'Build']) {
      expect(condition, contains("needs.$job.result == 'success'"));
    }
    expect(
      condition,
      contains(
        "(needs.Release_Metadata.outputs.bundled_harmonyos == 'true' && needs.HarmonyOS.result == 'success') || (needs.Release_Metadata.outputs.bundled_harmonyos == 'false' && needs.HarmonyOS.result == 'skipped')",
      ),
    );
    expect((mainJobs['Build'] as YamlMap)['with']['quality_checked'], isTrue);
    expect(
      (main['on'] as YamlMap).keys,
      containsAll(['push', 'workflow_dispatch']),
    );
  });

  test(
    'release source, HAP source, notes and collected assets remain bound',
    () {
      expect(release['defaults']['run']['working-directory'], 'release-source');
      final checkouts = steps(release)
          .where(
            (step) =>
                step['uses'] is String &&
                (step['uses'] as String).startsWith('actions/checkout@'),
          )
          .toList();
      expect(checkouts.map((step) => step['with']['path']), [
        'release-source',
        'harmonyos-source',
      ]);
      expect(
        commandStep(release, '--write-notes')['run'],
        contains('--write-notes ../release_notes.md'),
      );
      final draft = commandStep(release, 'prepare-draft')['run'] as String;
      expect(
        draft,
        contains(
          '--source-root ../harmonyos-source --artifacts ../outputs/harmonyos',
        ),
      );
      expect(draft, contains('--notes-file ../release_notes.md'));
      expect(draft, contains(r'--release-files "${files[@]}"'));
      expect(draft, contains('../outputs/harmonyos/*'));
      final hapDownload = steps(
        release,
      ).singleWhere((step) => step['with']?['name'] == 'harmonyos-release');
      expect(
        hapDownload['if'],
        "needs.Release_Metadata.outputs.bundled_harmonyos == 'true'",
      );
      expect(
        commandStep(release, 'harmonyos_release.py verify \\')['if'],
        "needs.Release_Metadata.outputs.bundled_harmonyos == 'true'",
      );
      expect(
        commandStep(release, 'android_tv_build.py verify-release')['run'],
        contains('--directory ../outputs'),
      );
      expect(
        commandIndex(release, 'android_tv_build.py verify-release'),
        lessThan(commandIndex(release, 'prepare-draft')),
      );
    },
  );

  test(
    'draft and runtime verification precede publication and postchecks follow',
    () {
      final publication = commandIndex(release, '--draft=false');
      expect(commandIndex(release, 'verify-draft'), lessThan(publication));
      expect(commandIndex(release, 'verify-runtime'), lessThan(publication));
      expect(
        commandIndex(release, 'verify-published'),
        greaterThan(publication),
      );
      final runtime = commandStep(release, 'verify-runtime');
      expect(runtime['id'], 'harmonyos_runtime');
      expect(
        runtime['run'],
        contains(r'--allow-pending --github-output "$GITHUB_OUTPUT"'),
      );
      final gated = steps(release)
          .where(
            (step) =>
                step['if'] is String &&
                (step['if'] as String).contains(
                  "steps.harmonyos_runtime.outputs.ready == 'true'",
                ),
          )
          .toList();
      expect(gated, hasLength(3));
      expect(
        commandStep(release, '--draft=false')['if'],
        contains("steps.harmonyos_runtime.outputs.ready == 'true'"),
      );
      expect(
        commandStep(release, 'verify-published')['if'],
        contains("steps.harmonyos_runtime.outputs.ready == 'true'"),
      );
    },
  );

  test(
    'HAP uses pinned source, complete history and read-only mandatory uploads',
    () {
      expect(harmony['permissions']['contents'], 'read');
      expect((harmony['on'] as YamlMap).containsKey('workflow_call'), isTrue);
      final checkouts = harmonyJobs
          .expand(steps)
          .where(
            (step) =>
                step['uses'] is String &&
                (step['uses'] as String).startsWith('actions/checkout@'),
          )
          .toList();
      expect(
        checkouts.every((step) => step['with']['fetch-depth'] == 0),
        isTrue,
      );
      expect(
        checkouts.any(
          (step) =>
              step['with']['ref'] == r'${{ steps.pin.outputs.source_commit }}',
        ),
        isTrue,
      );
      for (final job in harmonyJobs) {
        expect(job.containsKey('continue-on-error'), isFalse);
        expect(job['secrets'], isNot('inherit'));
        expect(job['permissions']?['contents'], isNot('write'));
        for (final step in steps(job)) {
          expect(step.containsKey('continue-on-error'), isFalse);
        }
      }
      final upload = harmonyJobs
          .expand(steps)
          .firstWhere((step) => step['with']?['name'] == 'harmonyos-release');
      expect(upload['with']['if-no-files-found'], 'error');
    },
  );

  test(
    'device acceptance stays a separate exact-HAP template and no issue messages are sent',
    () {
      final template = harmonyJobs
          .expand(steps)
          .firstWhere(
            (step) =>
                step['with']?['name'] ==
                'harmonyos-runtime-acceptance-template',
          );
      expect(
        template['with']['path'],
        contains('ci/runtime-acceptance/harmonyos-runtime-acceptance.json'),
      );
      expect(template['with']['if-no-files-found'], 'error');
      final commands = [
        ...mainJobs.values
            .cast<YamlMap>()
            .where((job) => job.containsKey('steps'))
            .expand(runs),
        ...harmonyJobs.expand(runs),
      ];
      expect(commands.every((run) => !run.contains('gh issue')), isTrue);
    },
  );

  test(
    'mobile and TV builds use real flavors, quality and separate asset manifests',
    () {
      final build = workflow('build');
      final android = (build['jobs'] as YamlMap)['Build_Android'] as YamlMap;
      expect((android['strategy']['matrix']['flavor'] as YamlList).toSet(), {
        'mobile',
        'tv',
      });
      expect(
        runs(android).join('\n'),
        contains('flutter build apk --release --flavor mobile'),
      );
      expect(
        runs(android).join('\n'),
        contains('flutter build apk --release --flavor tv'),
      );
      expect(runs(android).join('\n'), isNot(contains('--build-number')));
      expect(build.toString(), isNot(contains('inputs.android_flavor')));
      expect(
        steps(android).any(
          (step) =>
              step['with']?['name'] == r'android-${{ matrix.flavor }}-manifest',
        ),
        isTrue,
      );
      final quality = (build['jobs'] as YamlMap)['Manual_Quality'] as YamlMap;
      expect(
        quality['if'],
        contains('inputs.build_android && !inputs.quality_checked'),
      );
      expect(quality['uses'], './.github/workflows/analyze.yml');
      expect(needs(android), {'Manual_Quality'});
      expect(
        android['if'],
        contains("needs.Manual_Quality.result == 'success'"),
      );
      final patterns = steps(
        release,
      ).map((step) => step['with']?['pattern']).whereType<String>().toSet();
      expect(
        patterns,
        containsAll(['apk-*', 'tv-apk-*', 'android-*-manifest']),
      );
      expect(
        File('pubspec.yaml').readAsStringSync(),
        isNot(contains('default-flavor:')),
      );
    },
  );

  test(
    'platform gate depends on every build and executes the checked state contract',
    () {
      final smoke = workflow('pr_build');
      final jobs = smoke['jobs'] as YamlMap;
      expect(
        (jobs['android']['strategy']['matrix']['flavor'] as YamlList).toSet(),
        {'mobile', 'tv'},
      );
      final gate = jobs['platform_gate'] as YamlMap;
      expect(
        needs(gate),
        containsAll(['changes', 'android', 'windows', 'desktop']),
      );
      expect(gate['if'], contains('always()'));
      expect(runs(gate), contains('bash .github/scripts/pr_platform_gate.sh'));
      expect(File('.github/scripts/pr_platform_gate.sh').existsSync(), isTrue);
      final gateStep = commandStep(
        gate,
        'bash .github/scripts/pr_platform_gate.sh',
      );
      expect(jobs['changes']['outputs'], {
        'android': r'${{ steps.changed.outputs.android }}',
        'windows': r'${{ steps.changed.outputs.windows }}',
        'desktop': r'${{ steps.changed.outputs.desktop }}',
      });
      expect(jobs['android']['if'], contains("outputs.android == 'true'"));
      expect(jobs['windows']['if'], contains("outputs.windows == 'true'"));
      expect(jobs['desktop']['if'], contains("outputs.desktop == 'true'"));
      expect(gateStep['env'], {
        'CHANGES_RESULT': r'${{ needs.changes.result }}',
        'ANDROID_REQUIRED': r'${{ needs.changes.outputs.android }}',
        'WINDOWS_REQUIRED': r'${{ needs.changes.outputs.windows }}',
        'DESKTOP_REQUIRED': r'${{ needs.changes.outputs.desktop }}',
        'ANDROID_RESULT': r'${{ needs.android.result }}',
        'WINDOWS_RESULT': r'${{ needs.windows.result }}',
        'DESKTOP_RESULT': r'${{ needs.desktop.result }}',
      });
      expect(
        steps(gate)
            .take(
              commandIndex(gate, 'bash .github/scripts/pr_platform_gate.sh'),
            )
            .any(
              (step) =>
                  step['uses'] is String &&
                  (step['uses'] as String).startsWith('actions/checkout@'),
            ),
        isTrue,
      );
      final windows = jobs['windows'] as YamlMap;
      final unzip = steps(windows).singleWhere(
        (step) =>
            step['run'] is String &&
            (step['run'] as String).contains(r'$gitUnzip'),
      );
      final unzipScript = unzip['run'] as String;
      expect(unzipScript, contains(r'''('@"{0}" %*' -f $gitUnzip)'''));
      expect(unzipScript, isNot(contains(r'\"')));
      final ownership = commandStep(
        windows,
        'cmake -S packages/share_plus/windows/tests',
      );
      expect(ownership['shell'], 'pwsh');
      expect(
        ownership['run'],
        contains(r'$PSNativeCommandUseErrorActionPreference = $true'),
      );
      expect(
        ownership['run'],
        contains(
          'ctest --test-dir build/share-plus-tests -C Debug --output-on-failure',
        ),
      );
      expect(
        commandIndex(windows, 'flutter build windows --debug'),
        lessThan(
          commandIndex(windows, 'cmake -S packages/share_plus/windows/tests'),
        ),
      );
    },
  );
  test('default coverage keeps every group behind a stable always gate', () {
    final jobs = workflow('analyze')['jobs'] as YamlMap;
    final gate = jobs['flutter-tests'] as YamlMap;
    expect(gate['name'], 'Flutter 测试与覆盖率');
    expect(gate['if'], contains('always()'));
    expect(needs(gate), {
      'flutter-fast',
      'flutter-native',
      'native-sanitizers',
      'flutter-full',
      'flutter-tv',
    });
    expect(gate.containsKey('continue-on-error'), isFalse);
    final analyze = jobs['analyze'] as YamlMap;
    expect(
      runs(analyze),
      contains('python3 .github/scripts/check_file_size_ratchet.py'),
    );
    expect(
      commandIndex(analyze, 'check_architecture_dependencies.py'),
      lessThan(commandIndex(analyze, 'check_file_size_ratchet.py')),
    );
    final ratchet = commandStep(analyze, 'check_file_size_ratchet.py');
    expect(ratchet.containsKey('continue-on-error'), isFalse);
    expect(ratchet.containsKey('if'), isFalse);
    final aggregation = commandStep(gate, 'aggregate_flutter_tests.py');
    expect(aggregation['if'], contains('always()'));
    expect(aggregation['env']['REQUIRED_RESULTS'], r'${{ toJSON(needs) }}');
    expect(aggregation.containsKey('continue-on-error'), isFalse);
    final download = steps(
      gate,
    ).firstWhere((step) => step['with']?['pattern'] == 'flutter-default-*');
    expect(download['with']['merge-multiple'], isFalse);
    expect(download['with']['path'], 'build/test-audit/collected');
    final tvDownload = steps(
      gate,
    ).singleWhere((step) => step['with']?['name'] == 'flutter-tv-test-runs');
    expect(
      tvDownload['with']['path'],
      'build/test-audit/collected/flutter-tv-test-runs',
    );
    expect(
      steps(gate).indexOf(tvDownload),
      lessThan(commandIndex(gate, 'aggregate_flutter_tests.py')),
    );
    final full = jobs['flutter-full'] as YamlMap;
    expect(full['strategy']['fail-fast'], isFalse);
    final config =
        jsonDecode(File('test/suites.json').readAsStringSync())
            as Map<String, dynamic>;
    final count = config['default_execution']['shards'] as int;
    expect((full['strategy']['matrix']['partition'] as YamlList).toSet(), {
      for (var index = 1; index <= count; index++) 'shard-$index',
    });
    for (final name in ['flutter-fast', 'flutter-full']) {
      final run =
          commandStep(jobs[name] as YamlMap, 'run_flutter_tests.py')['run']
              as String;
      expect(run, contains('--partition'));
      expect(run, contains('--coverage'));
      expect(run, contains('--coverage-path'));
    }
  });

  test(
    'native ABI, memory safety and real TV retain verified libraries and the pinned SDK',
    () {
      final jobs = workflow('analyze')['jobs'] as YamlMap;
      expect(needs(jobs['flutter-fast'] as YamlMap), isEmpty);
      final native = jobs['flutter-native'] as YamlMap;
      expect(needs(native), {'rhttp-native'});
      final sanitizers = jobs['native-sanitizers'] as YamlMap;
      expect(needs(sanitizers), isEmpty);
      expect(
        steps(sanitizers).any(
          (step) =>
              step['uses'] is String &&
              (step['uses'] as String).startsWith('subosito/flutter-action@'),
        ),
        isFalse,
      );
      expect(
        runs(native).join('\n'),
        isNot(contains('-fsanitize=address,undefined')),
      );
      for (final name in [
        'flutter-fast',
        'flutter-native',
        'flutter-full',
        'flutter-tv',
      ]) {
        final job = jobs[name] as YamlMap;
        expect(job['env']['VENERA_REQUIRE_NATIVE_TEST_LIBRARIES'], '1');
        expect(job.containsKey('continue-on-error'), isFalse);
        final sdk = steps(job).singleWhere(
          (step) =>
              step['uses'] is String &&
              (step['uses'] as String).startsWith('subosito/flutter-action@'),
        );
        expect(sdk['with']['channel'], 'stable');
        expect(sdk['with']['flutter-version-file'], 'pubspec.yaml');
        expect(sdk['with']['architecture'], 'x64');
        for (final step in steps(job)) {
          expect(step.containsKey('continue-on-error'), isFalse);
        }
      }
      for (final flag in [
        '-DVENERA_NATIVE_BUILD_TESTS=ON',
        '-DVENERA_SAF_BUILD_TESTS=ON',
      ]) {
        final step = commandStep(sanitizers, flag);
        expect(step['run'], contains('-fsanitize=address,undefined'));
        expect(step['run'], contains('ctest'));
        expect(step['env']['ASAN_OPTIONS'], contains('halt_on_error=1'));
        expect(step['env']['UBSAN_OPTIONS'], contains('halt_on_error=1'));
        expect(step.containsKey('if'), isFalse);
      }
      for (final name in ['flutter-full', 'flutter-tv']) {
        final job = jobs[name] as YamlMap;
        expect(needs(job), {'flutter-native'});
        expect(
          steps(job).any(
            (step) => step['with']?['name'] == 'linux-flutter-test-libraries',
          ),
          isTrue,
        );
        expect(
          commandStep(job, 'prepare_linux_test_libraries.py')['run'],
          contains('--verify-only'),
        );
      }
      expect(
        commandStep(
          jobs['flutter-tv'] as YamlMap,
          'run_flutter_tests.py',
        )['run'],
        contains('--suite tv'),
      );
    },
  );

  test(
    'Apple and iOS Rhttp checks are path routed and share a pinned cache',
    () {
      final apple = workflow('apple');
      final triggers = apple['on'] as YamlMap;
      for (final event in ['pull_request', 'push']) {
        final paths = ((triggers[event] as YamlMap)['paths'] as YamlList)
            .cast<String>();
        expect(
          paths,
          containsAll([
            'apple/**',
            'packages/rhttp/rust/**',
            'rust-toolchain.toml',
            '.github/scripts/prepare_rust_toolchain.py',
            '.github/workflows/apple.yml',
          ]),
        );
        expect(paths, isNot(contains('docs/**')));
      }
      final jobs = apple['jobs'] as YamlMap;
      final changes = jobs['changes'] as YamlMap;
      expect(changes['outputs'], {
        'apple': r'${{ steps.filter.outputs.apple }}',
        'rhttp': r'${{ steps.filter.outputs.rhttp }}',
      });
      final filter = steps(
        changes,
      ).singleWhere((step) => step['id'] == 'filter');
      expect(filter['run'], contains('git cat-file -e'));
      expect(filter['run'], contains('::warning::'));
      expect(filter['run'], contains('--no-renames'));
      expect(filter['run'], contains('core.quotePath=false'));
      expect(filter['run'], contains('packages/rhttp/rust/'));
      expect(filter['run'], contains(r'\.github/workflows/apple\.yml$'));
      final swift = jobs['apple-directory-access'] as YamlMap;
      expect(needs(swift), {'changes'});
      expect(swift['if'], contains("needs.changes.outputs.apple == 'true'"));
      final rhttp = jobs['rhttp-ios'] as YamlMap;
      expect(needs(rhttp), {'changes'});
      expect(rhttp['if'], contains("needs.changes.outputs.rhttp == 'true'"));
      final cache = steps(rhttp).singleWhere(
        (step) =>
            step['uses'] is String &&
            (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
      );
      expect(
        (cache['uses'] as String).split('@').last,
        matches(RegExp(r'^[0-9a-f]{40}$')),
      );
      expect(cache['with']['workspaces'], 'packages/rhttp/rust');
      expect(
        cache['with']['save-if'],
        contains("github.ref == 'refs/heads/main'"),
      );
    },
  );

  test('Android Rhttp cross builds are gated by relevant paths and cached', () {
    final analyze = workflow('analyze');
    final jobs = analyze['jobs'] as YamlMap;
    final call = (analyze['on'] as YamlMap)['workflow_call'] as YamlMap;
    final full = (call['inputs'] as YamlMap)['force_full'] as YamlMap;
    expect(full['type'], 'boolean');
    expect(full['default'], isTrue);
    final push = (analyze['on'] as YamlMap)['push'] as YamlMap;
    final pathsIgnore = push['paths-ignore'] as YamlList;
    expect(pathsIgnore, isNot(contains('docs/**')));
    expect(pathsIgnore, isNot(contains('doc/**')));
    expect(pathsIgnore, contains('**/*.md'));
    expect(pathsIgnore, contains('.scratch/**'));
    final changes = jobs['changes'] as YamlMap;
    expect(changes['outputs'], {
      'rhttp_android': r'${{ steps.filter.outputs.rhttp_android }}',
    });
    final filter = steps(changes).singleWhere((step) => step['id'] == 'filter');
    final script = filter['run'] as String;
    expect(filter['env']['FORCE_FULL'], r'${{ inputs.force_full }}');
    expect(script, contains('refs/heads/main'));
    expect(script, contains('git cat-file -e'));
    expect(script, contains('::warning::'));
    expect(script, contains('--no-renames'));
    expect(script, contains('core.quotePath=false'));
    expect(script, contains('packages/rhttp/rust/'));
    expect(script, contains('rust-toolchain\\.toml'));
    expect(script, contains('prepare_rust_toolchain\\.py'));
    final rhttp = jobs['rhttp-android'] as YamlMap;
    expect(needs(rhttp), {'changes'});
    expect(
      rhttp['if'],
      contains("needs.changes.outputs.rhttp_android == 'true'"),
    );
    final cache = steps(rhttp).singleWhere(
      (step) =>
          step['uses'] is String &&
          (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
    );
    expect(
      (cache['uses'] as String).split('@').last,
      matches(RegExp(r'^[0-9a-f]{40}$')),
    );
    expect(cache['with']['workspaces'], 'packages/rhttp/rust');
    expect(cache['with']['key'], contains('matrix.target'));
    expect(
      cache['with']['save-if'],
      contains("github.ref == 'refs/heads/main'"),
    );
  });

  test('Rust audit uses a prebuilt pinned tool and follows every lockfile', () {
    final dependency = workflow('dependency_review');
    final jobs = dependency['jobs'] as YamlMap;
    expect(
      (dependency['concurrency'] as YamlMap)['group'],
      contains('github.event_name'),
    );
    final changes = jobs['changes'] as YamlMap;
    expect(changes['outputs'], {'rust': r'${{ steps.filter.outputs.rust }}'});
    final filter = steps(changes).singleWhere((step) => step['id'] == 'filter');
    final script = filter['run'] as String;
    expect(script, contains('git cat-file -e'));
    expect(script, contains('::warning::'));
    expect(script, contains('--no-renames'));
    expect(script, contains('core.quotePath=false'));
    expect(script, contains('Cargo\\.toml|Cargo\\.lock'));
    expect(script, contains('rust-toolchain\\.toml'));
    final audit = jobs['rust_audit'] as YamlMap;
    expect(needs(audit), {'changes'});
    expect(audit['if'], contains("needs.changes.outputs.rust == 'true'"));
    final install = steps(audit).singleWhere(
      (step) =>
          step['uses'] is String &&
          (step['uses'] as String).startsWith('taiki-e/install-action@'),
    );
    expect(
      (install['uses'] as String).split('@').last,
      matches(RegExp(r'^[0-9a-f]{40}$')),
    );
    expect(install['with']['tool'], 'cargo-audit@0.22.2');
    final commands = runs(audit).join('\n');
    expect(commands, isNot(contains('cargo install')));
    expect(commands, contains('packages/rhttp/rust/Cargo.lock'));
    expect(commands, contains('native/Cargo.lock'));
    expect(commands, isNot(contains('native/*/Cargo.lock')));
    expect(commands, contains('--deny unsound'));
    expect(
      steps(audit).any(
        (step) =>
            step['with']?['name'] == 'rust-dependency-audit' &&
            step['with']?['path'] == 'build/security/rust-audit.log',
      ),
      isTrue,
    );
  });

  test('PR platform builds cache Cargokit target dirs and pin every action', () {
    final jobs = workflow('pr_build')['jobs'] as YamlMap;
    final classifier = steps(
      jobs['changes'] as YamlMap,
    ).singleWhere((step) => step['id'] == 'changed');
    expect(classifier['run'], contains('--no-renames'));
    expect(classifier['run'], contains('core.quotePath=false'));
    expect(classifier['run'], contains('git cat-file -e'));
    expect(classifier['run'], contains('::warning::'));
    expect(classifier['run'], contains('echo "android=true"'));
    expect(classifier['run'], contains('echo "android=false"'));
    expect(classifier['run'], contains('echo "windows=true"'));
    expect(classifier['run'], contains('echo "windows=false"'));
    expect(classifier['run'], contains('echo "desktop=true"'));
    expect(classifier['run'], contains('echo "desktop=false"'));

    final expectedTargets = {
      'android': (
        key: r'android-${{ matrix.flavor }}',
        workspace: 'packages/rhttp/rust -> ../../../build/rhttp/build',
      ),
      'windows': (
        key: 'windows-pr',
        workspace:
            'packages/rhttp/rust -> ../../../build/windows/x64/plugins/rhttp/cargokit_build',
      ),
    };
    for (final entry in expectedTargets.entries) {
      final job = jobs[entry.key] as YamlMap;
      final cache = steps(job).singleWhere(
        (step) =>
            step['uses'] is String &&
            (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
      );
      expect(
        (cache['uses'] as String).split('@').last,
        matches(RegExp(r'^[0-9a-f]{40}$')),
      );
      expect(cache['with']['workspaces'], entry.value.workspace);
      expect(cache['with']['key'], entry.value.key);
      expect(
        steps(job).indexOf(cache),
        lessThan(commandIndex(job, 'flutter build')),
      );
    }

    final desktop = jobs['desktop'] as YamlMap;
    final caches = steps(desktop)
        .where(
          (step) =>
              step['uses'] is String &&
              (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
        )
        .toList();
    expect(caches, hasLength(2));
    for (final cache in caches) {
      expect(
        (cache['uses'] as String).split('@').last,
        matches(RegExp(r'^[0-9a-f]{40}$')),
      );
      expect(
        steps(desktop).indexOf(cache),
        lessThan(commandIndex(desktop, 'flutter build')),
      );
    }
    final linux = caches.singleWhere(
      (step) => step['with']['key'] == 'linux-desktop-pr',
    );
    expect(linux['if'], contains("matrix.target == 'linux'"));
    expect(
      linux['with']['workspaces'],
      'packages/rhttp/rust -> ../../../build/linux/x64/debug/plugins/rhttp/cargokit_build',
    );
    final registryOnly = caches.singleWhere(
      (step) => step['with']['key'] == r'${{ matrix.target }}-registry-pr',
    );
    expect(registryOnly['if'], contains("matrix.target != 'linux'"));
    expect(registryOnly['with']['workspaces'], 'packages/rhttp/rust');
    expect(registryOnly['with']['cache-targets'], 'false');
  });

  test('Flatpak vendor handles workspace and legacy tag layouts', () {
    final vendor = workflow('flatpak-vendor');
    final vendorJob = (vendor['jobs'] as YamlMap)['vendor'] as YamlMap;
    final commands = runs(vendorJob).join('\n');
    final branch = RegExp(
      r'^if \[ -f "\$APP_DIR/native/Cargo\.toml" \]; then$'
      r'(.*?)'
      r'^else$'
      r'(.*?)'
      r'^fi$',
      multiLine: true,
      dotAll: true,
    ).firstMatch(commands);
    expect(branch, isNotNull, reason: 'vendor must branch on the tag layout');
    expect(
      branch!.group(1),
      contains(
        r'( cd "$APP_DIR/native" && cargo vendor --no-delete --versioned-dirs "$VENDOR_DIR" )',
      ),
    );
    expect(
      branch.group(1),
      contains(r'>> "$RUNNER_TEMP/plugin-vendor-config.txt"'),
    );
    final legacy = branch.group(2)!;
    expect(legacy, contains(r'for manifest in "$APP_DIR"/native/*/Cargo.toml'));
    expect(
      legacy,
      contains(
        r'( cd "$crate_dir" && cargo vendor --no-delete --versioned-dirs "$VENDOR_DIR" )',
      ),
    );
    expect(legacy, contains(r'>> "$RUNNER_TEMP/plugin-vendor-config.txt"'));
  });

  test('release builds cache Rust workspaces after the pinned toolchain', () {
    final jobs = workflow('build')['jobs'] as YamlMap;
    const expected = <String, (String, Set<String>)>{
      'Build_Android': (
        r'release-android-${{ matrix.flavor }}',
        {'native', 'packages/rhttp/rust -> ../../../build/rhttp/build'},
      ),
      'Build_Windows': (r'release-windows-native', {'native'}),
      'Build_MacOS': (r'release-macos-native', {'native'}),
      'Build_IOS': (r'release-ios-native', {'native'}),
      'Build_Linux_x64': (
        r'release-linux-x64',
        {
          'native',
          'packages/rhttp/rust -> ../../../build/linux/x64/release/plugins/rhttp/cargokit_build',
        },
      ),
      'Build_Linux_ARM64': (
        r'release-linux-arm64',
        {
          'native',
          'packages/rhttp/rust -> ../../../build/linux/arm64/release/plugins/rhttp/cargokit_build',
        },
      ),
    };
    for (final MapEntry(key: jobName, value: (key, workspaces))
        in expected.entries) {
      final job = jobs[jobName] as YamlMap;
      final jobSteps = steps(job);
      final caches = jobSteps
          .where(
            (step) =>
                step['uses'] is String &&
                (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
          )
          .toList();
      expect(caches, hasLength(1), reason: '$jobName must cache Rust once');
      final cache = caches.single;
      expect(
        (cache['uses'] as String).split('@').last,
        matches(RegExp(r'^[0-9a-f]{40}$')),
      );
      final withMap = cache['with'] as YamlMap;
      final actualWorkspaces = (withMap['workspaces'] as String)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toSet();
      expect(actualWorkspaces, workspaces, reason: '$jobName workspaces');
      expect(withMap['key'], key);
      expect(withMap['save-if'], contains("github.ref == 'refs/heads/main'"));
      expect(withMap['save-if'], isNot(contains('refs/tags')));
      final cacheIndex = jobSteps.indexOf(cache);
      expect(
        cacheIndex,
        greaterThan(commandIndex(job, 'prepare_rust_toolchain.py')),
      );
      for (final consumer in [
        'build_venera_native.py',
        'windows/build.py',
        'debian/build.py',
        'flutter build',
      ]) {
        final consumerIndex = jobSteps.indexWhere(
          (step) =>
              step['run'] is String &&
              (step['run'] as String).contains(consumer),
        );
        if (consumerIndex >= 0) {
          expect(
            cacheIndex,
            lessThan(consumerIndex),
            reason: '$jobName cache must precede $consumer',
          );
        }
      }
      if (jobName == 'Build_MacOS' || jobName == 'Build_IOS') {
        expect(withMap['cache-bin'], 'false');
      }
    }
    for (final jobName in jobs.keys) {
      if (expected.containsKey(jobName)) continue;
      final other = jobs[jobName] as YamlMap;
      if (!other.containsKey('steps')) continue;
      expect(
        steps(other).where(
          (step) =>
              step['uses'] is String &&
              (step['uses'] as String).startsWith('Swatinem/rust-cache@'),
        ),
        isEmpty,
        reason: '$jobName does not build Rust and must not cache it',
      );
    }
  });
}
