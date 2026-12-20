import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/js_engine.dart';

import '../../support/native_test_environment.dart';

const _script = '''class HiddenSource extends ComicSource {
  name = 'Hidden'; key = 'hidden'; version = '1.0.0'; minAppVersion = '1.0.0';
  async init() {}
  comic = {loadInfo: async () => ({title: 'Comic', cover: '', tags: {}}), loadEp: async () => []};
}''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('hidden source', () {
    late Directory root;
    late JsEngine engine;
    late ComicSourceManager manager;

    setUp(() async {
      final native = windowsNativeTestDirectory.absolute.path;
      DynamicLibrary.open('$native/flutter_windows.dll');
      DynamicLibrary.open('$native/flutter_qjs_plugin.dll');
      root = Directory.systemTemp.createTempSync('hidden-source-');
      Directory('${root.path}/comic_source').createSync();
      App.dataPath = root.path;
      App.cachePath = root.path;
      App.version = '9.0.0';
      App.isInitialized = false;
      await appdata.init();
      JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
      engine = JsEngine();
      await engine.init();
      manager = ComicSourceManager();
    });

    tearDown(() async {
      await manager.closeAndWait();
      engine.dispose();
      await appdata.saveData(false);
      await root.delete(recursive: true);
    });

    test('hidden flag persists in source data and filters by key', () async {
      await File('${root.path}/comic_source/hidden.js').writeAsString(_script);
      await manager.init();
      final source = manager.find('hidden')!;
      expect(source.hidden, isFalse);
      expect(ComicSource.isHidden('hidden'), isFalse);

      await source.setHidden(true);

      expect(source.hidden, isTrue);
      expect(ComicSource.isHidden('hidden'), isTrue);
      expect(ComicSource.isHidden('missing'), isFalse);
      expect(ComicSource.isHidden(null), isFalse);
      expect(
        File('${root.path}/comic_source/hidden.data').readAsStringSync(),
        contains('"hidden":true'),
      );

      await source.setHidden(false);

      expect(source.hidden, isFalse);
      expect(ComicSource.isHidden('hidden'), isFalse);
      expect(
        File('${root.path}/comic_source/hidden.data').readAsStringSync(),
        isNot(contains('"hidden"')),
      );
    }, skip: !Platform.isWindows);

    test('hiding a source notifies cached views', () async {
      await File('${root.path}/comic_source/hidden.js').writeAsString(_script);
      await manager.init();
      final source = manager.find('hidden')!;
      var notifications = 0;
      void listener() => notifications++;
      SourceVisibility.instance.addListener(listener);
      addTearDown(() => SourceVisibility.instance.removeListener(listener));

      await source.setHidden(true);
      expect(notifications, 1);

      await source.setHidden(false);
      expect(notifications, 2);
    }, skip: !Platform.isWindows);
  });
}
