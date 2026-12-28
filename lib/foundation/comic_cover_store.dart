import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/file_type.dart';
import 'package:venera_unified/foundation/image_provider/android_avif.dart';

/// Persisted custom cover choices for individual comics.
///
/// Cover files live under `<App.dataPath>/collection_covers/` and are stored in
/// `appdata.settings['customComicCovers']` as `collection://<uuid>.<ext>`
/// references so WebDAV backup and restore carry them across devices.
abstract final class ComicCoverStore {
  static const settingsKey = 'customComicCovers';
  static const coverDirName = 'collection_covers';
  static const localCoverScheme = 'collection://';
  static const _collectionsSettingsKey = 'comicCollections';

  static const imageExtensions = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'];

  static final _fileName = RegExp(
    r'^[A-Za-z0-9_-]+\.(?:jpe?g|png|webp|gif|avif)$',
    caseSensitive: false,
  );

  static final changes = ValueNotifier<int>(0);
  static final _fileCache = <String, File?>{};
  static String? _cachedDataPath;

  static String localCoverRef(String fileName) => '$localCoverScheme$fileName';

  static void notifyChanged() {
    _fileCache.clear();
    changes.value++;
  }

  /// Extracts a validated cover file name from a stored `collection://` ref.
  static String? nameOf(Object? ref) {
    if (ref is! String || !ref.startsWith(localCoverScheme)) {
      return null;
    }
    final name = ref.substring(localCoverScheme.length);
    return name.length <= 200 && _fileName.hasMatch(name) ? name : null;
  }

  /// Resolves a stored `collection://` reference to its file on disk.
  static File? fileFor(Object? ref) {
    final name = nameOf(ref);
    if (name == null) return null;
    return File(FilePath.join(App.dataPath, coverDirName, name));
  }

  /// Returns the stored cover reference for `(sourceKey, comicId)`, if any.
  static String? reference(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return null;
    final sources = appdata.settings[settingsKey];
    if (sources is! Map) return null;
    final comics = sources[_storedSource(sources, sourceKey, comicId)];
    final value = comics is Map ? comics[comicId] : null;
    return nameOf(value) != null ? value as String : null;
  }

  /// Returns the existing custom cover file for `(sourceKey, comicId)`, or null
  /// when no custom cover is set or the file is absent on disk.
  static File? fileForComic(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return null;
    final ref = reference(sourceKey, comicId);
    if (ref == null) return null;
    final dataPath = App.dataPath;
    if (_cachedDataPath != dataPath) {
      _fileCache.clear();
      _cachedDataPath = dataPath;
    }
    return _fileCache.putIfAbsent(ref, () {
      final file = fileFor(ref);
      return file != null && file.existsSync() ? file : null;
    });
  }

  /// All valid custom cover file names referenced in [settings].
  static Set<String> referencedFileNames(Map<String, dynamic>? settings) {
    final names = <String>{};
    final raw = settings?[settingsKey];
    if (raw is! Map) return names;
    for (final comics in raw.values) {
      if (comics is! Map) continue;
      for (final value in comics.values) {
        final name = nameOf(value);
        if (name != null) names.add(name);
      }
    }
    return names;
  }

  static ComicType sourceType(String key) {
    final value = key.startsWith('Unknown:')
        ? int.tryParse(key.substring(8))
        : null;
    return value == null ? ComicType.fromKey(key) : ComicType(value);
  }

  static String _storedSource(Map sources, String key, String id) {
    bool hasBook(String source) =>
        sources[source] is Map && (sources[source] as Map).containsKey(id);
    if (sources.isEmpty || hasBook(key)) return key;
    final type = sourceType(key);
    if (key.startsWith('Unknown:')) {
      for (final stored in sources.keys.whereType<String>()) {
        if (hasBook(stored) && sourceType(stored) == type) return stored;
      }
    } else {
      final unknown = 'Unknown:${type.value}';
      if (hasBook(unknown)) return unknown;
    }
    return key;
  }

  /// Validates, decodes, and installs [bytes] as the custom cover for
  /// `(sourceKey, comicId)`.
  ///
  /// Non-standard formats (such as BMP) are converted to PNG. Corrupt or
  /// unreadable payloads throw without replacing an existing cover.
  static Future<void> setBytes(
    String sourceKey,
    String comicId,
    Uint8List bytes,
  ) async {
    if (bytes.isEmpty) {
      throw const FormatException('Empty cover image');
    }
    var ext = isAvifImage(bytes) ? '.avif' : detectFileType(bytes).ext;
    final extName = ext.startsWith('.') ? ext.substring(1).toLowerCase() : '';
    final keepOriginal = imageExtensions.contains(extName);
    // Validate the first frame before replacing an existing cover, converting
    // page-only formats such as BMP to PNG.
    final codec = await _decodeImage(
      bytes,
      getTargetSize: keepOriginal
          ? (_, _) => ui.TargetImageSize(width: 1, height: 1)
          : null,
      maxDimension: keepOriginal ? 1 : null,
    );
    ui.Image? image;
    try {
      image = (await codec.getNextFrame()).image;
      if (!keepOriginal) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) {
          throw const FormatException('PNG encoding failed');
        }
        bytes = Uint8List.sublistView(png);
        ext = '.png';
      }
    } finally {
      image?.dispose();
      codec.dispose();
    }
    final ref = await _storeImage(
      'page$ext',
      (path) => File(path).writeAsBytes(bytes),
    );
    try {
      await setReference(sourceKey, comicId, ref);
    } catch (_) {
      await fileFor(ref)?.deleteIgnoreError();
      rethrow;
    }
  }

  /// Removes the custom cover for `(sourceKey, comicId)` and restores default.
  static Future<void> reset(String sourceKey, String comicId) =>
      setReference(sourceKey, comicId, '');

  /// Persists [ref] (or clears when empty) for `(sourceKey, comicId)`.
  static Future<void> setReference(
    String sourceKey,
    String comicId,
    String ref,
  ) async {
    if (ref.isNotEmpty && nameOf(ref) == null) {
      throw const FormatException('Invalid custom cover reference');
    }
    final previousRef = reference(sourceKey, comicId);
    final raw = appdata.settings[settingsKey];
    final sources = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final resolvedSource = _storedSource(sources, sourceKey, comicId);
    final rawComics = sources[resolvedSource];
    final comics = rawComics is Map
        ? Map<String, dynamic>.from(rawComics)
        : <String, dynamic>{};
    if (ref.isEmpty) {
      comics.remove(comicId);
    } else {
      comics[comicId] = ref;
    }
    if (comics.isEmpty) {
      sources.remove(resolvedSource);
    } else {
      sources[resolvedSource] = comics;
    }
    final previousSettings = appdata.settings[settingsKey];
    appdata.settings[settingsKey] = sources;
    try {
      await appdata.saveData();
    } catch (_) {
      appdata.settings[settingsKey] = previousSettings;
      rethrow;
    }
    notifyChanged();
    if (previousRef != null && previousRef != ref) {
      await _deleteIfUnreferenced(previousRef);
    }
  }

  static Future<String> _storeImage(
    String name,
    Future<void> Function(String path) write,
  ) async {
    final ext = name.split('.').last.toLowerCase();
    if (!imageExtensions.contains(ext)) {
      throw const FormatException('Invalid cover image extension');
    }
    final ref = localCoverRef('${const Uuid().v4()}.$ext');
    final target = fileFor(ref)!;
    await installFile(target, write);
    return ref;
  }

  /// Writes via a temp file and renames atomically into [target].
  static Future<void> installFile(
    File target,
    Future<void> Function(String path) write,
  ) async {
    await target.parent.create(recursive: true);
    final temp = File('${target.path}.${const Uuid().v4()}.tmp');
    try {
      await write(temp.path);
      if (await temp.length() == 0) {
        throw const FormatException('Empty cover image');
      }
      await temp.rename(target.path);
    } finally {
      await temp.deleteIgnoreError();
    }
  }

  static Future<ui.Codec> _decodeImage(
    Uint8List bytes, {
    ui.TargetImageSizeCallback? getTargetSize,
    int? maxDimension,
  }) async {
    final avifCodec = await decodeAndroidAvifOffUiThread(
      bytes,
      getTargetSize: getTargetSize ?? (_, _) => ui.TargetImageSize(),
      isCancelled: () => false,
      maxWidth: maxDimension,
      maxHeight: maxDimension,
    );
    if (avifCodec != null) return avifCodec;
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final target = getTargetSize?.call(descriptor.width, descriptor.height);
      return await descriptor.instantiateCodec(
        targetWidth: target?.width,
        targetHeight: target?.height,
      );
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static Future<void> _deleteIfUnreferenced(String ref) async {
    final name = nameOf(ref);
    if (name == null) return;
    if (referencedFileNames({
      settingsKey: appdata.settings[settingsKey],
    }).contains(name)) {
      return;
    }
    final collections = appdata.settings[_collectionsSettingsKey];
    if (collections is List) {
      for (final item in collections) {
        if (item is Map && nameOf(item['customCover']) == name) {
          return;
        }
      }
    }
    await fileFor(ref)?.deleteIgnoreError();
  }
}
