import 'package:venera_unified/foundation/comic_type.dart';

import 'source.dart';

void configureComicTypeSourceKeyResolver() {
  ComicType.configureSourceKeyResolver(
    (value) => ComicSource.fromIntKey(value)?.key,
  );
  ComicType.configureNameResolver(
    (value) => ComicSource.fromIntKey(value)?.name,
  );
}

extension ComicTypeComicSource on ComicType {
  ComicSource? get comicSource {
    if (this == ComicType.local) {
      return null;
    }
    return ComicSource.fromIntKey(value);
  }
}
