import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/source_configuration.dart';

void main() {
  test('pruneRemovedEntries removes only removed source entries and preserves unavailable or shared entries', () {
    final result = SourceConfigurationChange.pruneRemovedEntries(
      ['removed-only', 'shared', 'unavailable-source', 'kept', 'kept'],
      removed: ['removed-only', 'shared'],
      remaining: ['shared', 'kept'],
    );
    expect(result, ['shared', 'unavailable-source', 'kept']);
  });
}
