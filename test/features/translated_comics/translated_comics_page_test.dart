import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/translated_comics/translated_comics.dart';

void main() {
  testWidgets(
    'TranslatedComicsSummary renders header and opens TranslatedComicsPage',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HistoryScope(
            manager: HistoryManager(),
            child: FavoritesScope(
              manager: LocalFavoritesManager(),
              child: const Scaffold(
                body: CustomScrollView(
                  slivers: [TranslatedComicsSummary(showThumbnails: false)],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Translation Library'), findsOneWidget);
      await tester.tap(find.textContaining('Translation Library'));
      await tester.pumpAndSettle();

      expect(find.byType(TranslatedComicsPage), findsOneWidget);
      expect(find.text('Translated'), findsOneWidget);
      expect(find.text('Not translated'), findsOneWidget);
    },
  );
}
