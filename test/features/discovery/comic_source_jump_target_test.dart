import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/comic_source_summary.dart';

void main() {
  group('comic source jump target', () {
    test('opens the explore home when the source has explore pages', () {
      expect(
        resolveComicSourceJumpTarget(const ['Home']),
        ComicSourceJumpTarget.explore,
      );
    });

    test('falls back to the source page without explore pages', () {
      expect(
        resolveComicSourceJumpTarget(const <String>[]),
        ComicSourceJumpTarget.source,
      );
    });
  });
}
