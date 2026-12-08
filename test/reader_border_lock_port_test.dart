import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/menu_lock_geometry.dart';
import 'package:venera_unified/foundation/reader_border_crop.dart';
import 'package:venera_unified/foundation/reader_menu_lock.dart';

void main() {
  test('manual border crop alternates by page and survives storage', () {
    final crop = ReaderBorderCrop.manual(
      0.1,
      0.2,
      swapSidesOn: ReaderBorderCropAlternation.even,
    );
    expect(crop.insetsForPage(1).left, 0.1);
    expect(crop.insetsForPage(2).left, 0.2);
    expect(ReaderBorderCrop.fromStorage(crop.toStorage()), crop);
    expect(ReaderBorderCrop.fromStorage({'mode': 'bogus'}), isNull);
  });

  test('menu lock geometry snaps and preferences persist', () {
    final geometry = ReaderMenuLockGeometry.resolve(
      size: const Size(1000, 800),
    );
    const position = ReaderMenuLockPosition(
      ReaderMenuLockEdge.right,
      fraction: 0.25,
    );
    final snapped = geometry.snap(
      geometry.offset(position),
      preferredEdge: ReaderMenuLockEdge.left,
    );
    expect(snapped.edge, ReaderMenuLockEdge.right);
    expect(snapped.normalizedFraction, closeTo(0.25, 1e-9));

    final draft = <String, dynamic>{};
    ReaderMenuLockPreferences.writePosition(
      draft,
      isLandscape: true,
      position: snapped,
    );
    ReaderMenuLockPreferences.markHintShown(draft);
    final restored = ReaderMenuLockPreferences.fromStorage(draft);
    expect(restored.landscape, snapped);
    expect(restored.hintShown, isTrue);
    expect(restored.portrait, ReaderMenuLockPosition.defaultPosition);
  });
}
