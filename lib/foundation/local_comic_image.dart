import 'dart:typed_data';

import 'comic_type.dart';

/// Reads the stored cover of a downloaded comic for a history record.
///
/// Returns null when no local comic matches [id] and [type]. The composition
/// root supplies the implementation because the history feature must not reach
/// the local library feature directly.
typedef LocalHistoryCoverReader =
    Future<Uint8List?> Function(
      String id,
      ComicType type,
      void Function() checkStop,
    );

/// Reads one downloaded page for an image favorite.
///
/// Resolves the chapter by [eid], falling back to the one-based [ep] ordinal
/// only for imported records without a known chapter ID. Returns null when the
/// local copy is absent or incomplete so the caller can fall back to its cache
/// and the online source. [checkStop] observes cancellation.
typedef LocalFavoriteImageReader =
    Future<Uint8List?> Function({
      required String sourceKey,
      required String cid,
      required String eid,
      required int ep,
      required int page,
      void Function()? checkStop,
    });

/// Local-library lookups used by history image providers.
typedef LocalImageReader = ({
  LocalHistoryCoverReader readHistoryCover,
  LocalFavoriteImageReader readFavoriteImage,
});
