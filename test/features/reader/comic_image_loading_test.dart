import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

import 'package:venera_unified/features/reader/comic_image.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/features/reader/display_image_provider.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/foundation/image_work.dart';

/// A provider whose load never returns, so the header probe is the only
/// thing that can size the placeholder (a truncated body would instead
/// fail decode and land on the hardcoded-300 error branch).
class _HangingProvider extends CachedImageProvider {
  _HangingProvider(super.url);

  @override
  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  ) => Completer<Uint8List>().future;
}

/// Reader-side hanging provider: load never returns, so only the
/// header probe (via imageKey) can size the placeholder.
class _HangingReaderProvider extends ReaderImageProvider {
  _HangingReaderProvider(String imageKey)
    : super(imageKey, null, 'cid', 'eid', 0);

  @override
  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  ) => Completer<Uint8List>().future;
}

class _ProgressStream extends ImageStreamCompleter {
  void progress(int bytes) => reportImageChunkEvent(
    ImageChunkEvent(cumulativeBytesLoaded: bytes, expectedTotalBytes: 1000),
  );

  void complete() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.grey, ui.BlendMode.src);
    final picture = recorder.endRecording();
    setImage(ImageInfo(image: picture.toImageSync(20, 20)));
    picture.dispose();
  }

  void fail() => reportError(exception: StateError('controlled failure'));
}

class _Provider extends ImageProvider<_Provider> {
  final stream = _ProgressStream();

  @override
  Future<_Provider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _Provider key,
    ImageErrorListener handleError,
  ) {
    stream.setCompleter(this.stream);
  }
}

Widget _host(_Provider image) => MaterialApp(home: ComicImage(image: image));

void main() {
  testWidgets(
    'bursty progress presents the latest value and cannot overwrite completion',
    (tester) async {
      final image = _Provider();
      await tester.pumpWidget(_host(image));
      for (var value = 10; value <= 800; value += 10) {
        image.stream.progress(value);
      }
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0,
      );
      await tester.pump();
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.8,
      );
      image.stream.progress(900);
      image.stream.complete();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failure, replacement and disposal retire queued progress', (
    tester,
  ) async {
    final first = _Provider();
    final second = _Provider();
    await tester.pumpWidget(_host(first));
    first.stream.progress(800);
    first.stream.fail();
    await tester.pump();
    expect(find.textContaining('controlled failure'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    await tester.pumpWidget(_host(second));
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      0,
    );
    second.stream.progress(200);
    await tester.pump();
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      0.2,
    );
    second.stream.progress(400);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('header probe sizes the placeholder before decode', (
    tester,
  ) async {
    ComicImage.clear();
    addTearDown(ComicImage.clear);
    // A PNG whose header says 800x1200. The provider's load never returns
    // (see _HangingProvider), so any non-300 layout must come from the
    // header probe.
    late Directory dir;
    late File file;
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('probe-test-');
      file = File('${dir.path}${Platform.pathSeparator}page.png');
      await file.writeAsBytes(
        Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
          0,
          0,
          0,
          13,
          0x49,
          0x48,
          0x44,
          0x52,
          0,
          0,
          0x03,
          0x20,
          0,
          0,
          0x04,
          0xB0,
        ]),
      );
    });
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    App.dataPath = dir.path;
    App.cachePath = dir.path;
    final provider = _HangingProvider('file://${file.path}');
    // Real file IO (probe + decode attempt) only completes under runAsync;
    // outside it the fake-async zone never advances. Poll the layout until
    // the probed height lands, then assert.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: ComicImage(image: provider, width: double.infinity),
          ),
        ),
      );
      for (var i = 0; i < 60; i++) {
        final s = tester.getSize(find.byType(ComicImage));
        if (s.height == s.width * 1.5) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    // height/width = 1200/800 once the header probe lands (placeholder
    // alone would stay at a 300px height regardless of width). The
    // load never returns, so the probed aspect can only come from the
    // probe.
    // The probe future may land after the runAsync window closes; give
    // real IO a few more chances, pumping between each.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      if (tester.getSize(find.byType(ComicImage)).height != 300) break;
    }
    final size = tester.getSize(find.byType(ComicImage));
    expect(size.height, size.width * 1.5);
    expect(size.height, isNot(300));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('header probe sees through ReaderDisplayImageProvider', (
    tester,
  ) async {
    ComicImage.clear();
    addTearDown(ComicImage.clear);
    late Directory dir;
    late File file;
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('probe-display-test-');
      file = File('${dir.path}${Platform.pathSeparator}page.png');
      await file.writeAsBytes(
        Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
          0,
          0,
          0,
          13,
          0x49,
          0x48,
          0x44,
          0x52,
          0,
          0,
          0x03,
          0x20,
          0,
          0,
          0x04,
          0xB0,
        ]),
      );
    });
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    App.dataPath = dir.path;
    App.cachePath = dir.path;
    final work = ImageWork();
    final inner = _HangingReaderProvider('file://${file.path}');
    final provider = ReaderDisplayImageProvider(inner, work);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: ComicImage(image: provider, width: double.infinity),
          ),
        ),
      );
      for (var i = 0; i < 60; i++) {
        final s = tester.getSize(find.byType(ComicImage));
        if (s.height == s.width * 1.5) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      if (tester.getSize(find.byType(ComicImage)).height != 300) break;
    }
    final size = tester.getSize(find.byType(ComicImage));
    expect(size.height, size.width * 1.5);
    expect(size.height, isNot(300));
    // Skip the unmount pump: the hanging display attempt never completes,
    // so disposing it would wait on a stream that can never release.
    expect(tester.takeException(), isNull);
  });
}
