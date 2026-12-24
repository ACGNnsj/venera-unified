import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'support/reader_integration_fixture.dart';

void main() {
  testWidgets('pumpReaderUntil waits past the old 100-pump budget', (
    tester,
  ) async {
    var ready = false;
    Timer(const Duration(milliseconds: 2400), () => ready = true);

    await pumpReaderUntil(tester, () => ready);

    expect(ready, isTrue);
  });
}
