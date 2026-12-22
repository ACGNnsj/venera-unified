typedef ComicTypeSourceKeyResolver = String? Function(int value);

typedef ComicTypeNameResolver = String? Function(int value);

class ComicType {
  final int value;

  const ComicType(this.value);

  static ComicTypeSourceKeyResolver? _sourceKeyResolver;

  static void configureSourceKeyResolver(ComicTypeSourceKeyResolver? resolver) {
    _sourceKeyResolver = resolver;
  }

  static ComicTypeNameResolver? _nameResolver;

  static void configureNameResolver(ComicTypeNameResolver? resolver) {
    _nameResolver = resolver;
  }

  /// Display name of the source identified by this type, or null when the
  /// type is local or no source resolves it. Unlike [sourceKey], this never
  /// throws: display code falls back to a placeholder name instead.
  String? get sourceName => this == local ? null : _nameResolver?.call(value);

  @override
  bool operator ==(Object other) => other is ComicType && other.value == value;

  @override
  int get hashCode => value.hashCode;

  String get sourceKey {
    if (this == local) {
      return "local";
    }
    final sourceKey = _sourceKeyResolver?.call(value);
    if (sourceKey == null) {
      throw StateError("Comic source key not found for $value.");
    }
    return sourceKey;
  }

  static const local = ComicType(0);

  factory ComicType.fromKey(String key) {
    if (key == "local") {
      return local;
    } else {
      return ComicType(key.hashCode);
    }
  }
}

/// Prefix of every collection's synthetic source key. Collections are
/// exposed to the rest of the app as a built-in source with this prefix, so
/// the check lives here where any layer may use it without depending on the
/// comic_collection feature.
const comicCollectionSourceKeyPrefix = 'comic_collection_';

/// Whether [key] identifies a comic collection rather than a real source.
bool isComicCollectionSourceKey(String? key) =>
    key != null && key.startsWith(comicCollectionSourceKeyPrefix);
