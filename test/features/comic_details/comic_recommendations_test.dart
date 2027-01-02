import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_details/comic_recommendations.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/res.dart';

Comic _comic(String id) => Comic(
  'Comic $id',
  '',
  id,
  null,
  const [],
  '',
  'test_source',
  null,
  null,
);

ComicSource _sourceWithLoader(LoadRecommendationsFunc? loader) => ComicSource(
  'Test Source',
  'test_source',
  null,
  null,
  null,
  null,
  const [],
  null,
  const {},
  null,
  null,
  null,
  null,
  null,
  '',
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
  loadRecommendations: loader,
);

Widget _host(Widget sliver) => MaterialApp(
  home: Scaffold(body: CustomScrollView(slivers: [sliver])),
);

void main() {
  setUp(() {
    appdata.settings['blockedWords'] = <String>[];
  });

  testWidgets('lazily loads recommendations when initialComics is null', (
    tester,
  ) async {
    final requested = <String>[];
    final source = _sourceWithLoader((id) async {
      requested.add(id);
      return Res([_comic('r1'), _comic('r2')]);
    });

    await tester.pumpWidget(
      _host(
        ComicRecommendations(
          source: source,
          comicId: 'c1',
          initialComics: null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(requested, ['c1']);
    expect(find.text('Comic r1'), findsOneWidget);
    expect(find.text('Comic r2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows retry button on error and recovers when tapped', (
    tester,
  ) async {
    var attempts = 0;
    final source = _sourceWithLoader((id) async {
      attempts++;
      if (attempts == 1) return const Res.error('network failed');
      return Res([_comic('recovered')]);
    });

    await tester.pumpWidget(
      _host(
        ComicRecommendations(
          source: source,
          comicId: 'c2',
          initialComics: null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(attempts, 1);
    expect(find.byType(OutlinedButton), findsOneWidget);

    await tester.tap(find.byType(OutlinedButton));
    await tester.pump();
    await tester.pump();

    expect(attempts, 2);
    expect(find.text('Comic recovered'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ignores stale recommendation response after comicId changes', (
    tester,
  ) async {
    final first = Completer<Res<List<Comic>>>();
    final second = Completer<Res<List<Comic>>>();
    final source = _sourceWithLoader(
      (id) => id == 'c1' ? first.future : second.future,
    );

    await tester.pumpWidget(
      _host(
        ComicRecommendations(
          source: source,
          comicId: 'c1',
          initialComics: null,
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(
      _host(
        ComicRecommendations(
          source: source,
          comicId: 'c2',
          initialComics: null,
        ),
      ),
    );
    await tester.pump();

    first.complete(Res([_comic('stale')]));
    await tester.pump();
    expect(find.text('Comic stale'), findsNothing);

    second.complete(Res([_comic('fresh')]));
    await tester.pump();
    expect(find.text('Comic fresh'), findsOneWidget);
    expect(find.text('Comic stale'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
