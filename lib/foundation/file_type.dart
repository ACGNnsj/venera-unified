import 'dart:convert';

import 'package:mime/mime.dart';

class FileType {
  final String ext;
  final String mime;

  const FileType(this.ext, this.mime);

  static FileType fromExtension(String ext) {
    if (ext.startsWith('.')) {
      ext = ext.substring(1);
    }
    var mime = lookupMimeType('no-file.$ext') ?? 'application/octet-stream';
    // Android doesn't support some mime types
    mime = switch (mime) {
      'text/javascript' => 'application/octet-stream',
      'application/x-cbr' => 'application/octet-stream',
      _ => mime,
    };
    return FileType(".$ext", mime);
  }
}

final _resolver = MimeTypeResolver()
  // zip
  ..addMagicNumber([0x50, 0x4B], 'application/zip')
  // 7z
  ..addMagicNumber([
    0x37,
    0x7A,
    0xBC,
    0xAF,
    0x27,
    0x1C,
  ], 'application/x-7z-compressed')
  // rar
  ..addMagicNumber([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07], 'application/vnd.rar');

int _uint32(List<int> data, int offset) =>
    (data[offset] << 24) |
    (data[offset + 1] << 16) |
    (data[offset + 2] << 8) |
    data[offset + 3];

String _fourcc(List<int> data, int offset) =>
    String.fromCharCodes(data.getRange(offset, offset + 4));

/// Whether [data] has an ISO BMFF `ftyp` box declaring an AVIF/AVIS brand.
bool isAvifImage(List<int> data) => _isAvif(data);

/// Whether [data] is a still AVIF image (`avif` brand without `avis` sequence).
bool isStillAvifImage(List<int> data) => _isAvif(data, allowAnimated: false);

bool _isAvif(List<int> data, {bool allowAnimated = true}) {
  var offset = 0;
  // Inspect top-level file type metadata, never strings inside media payloads.
  while (offset + 8 <= data.length) {
    var size = _uint32(data, offset);
    final type = _fourcc(data, offset + 4);
    var header = 8;
    if (size == 1) {
      if (offset + 16 > data.length) return false;
      final high = _uint32(data, offset + 8);
      if (high > 0x7fffffff) return false;
      size = high * 0x100000000 + _uint32(data, offset + 12);
      header = 16;
    } else if (size == 0) {
      size = data.length - offset;
    }
    if (size < header || size > data.length - offset) return false;
    if (type == 'ftyp') {
      if (size < header + 8 || (size - header) % 4 != 0) return false;
      var hasAvif = false;
      var hasAvis = false;
      final major = _fourcc(data, offset + header);
      if (major == 'avif') hasAvif = true;
      if (major == 'avis') hasAvis = true;
      for (var at = offset + header + 8; at + 4 <= offset + size; at += 4) {
        final brand = _fourcc(data, at);
        if (brand == 'avif') hasAvif = true;
        if (brand == 'avis') hasAvis = true;
      }
      if (hasAvis) return allowAnimated;
      return hasAvif;
    }
    if (type != 'free' && type != 'skip' && type != 'wide') return false;
    offset += size;
  }
  return false;
}

/// Whether [data] carries a recognised image magic number.
///
/// Only a conclusive magic number can skip the decode probe of a
/// download; anything else has to decode as an image.
bool hasImageMagicNumber(List<int> data) {
  final mime = _detectMime(data);
  return mime != null &&
      mime != 'application/octet-stream' &&
      mime.startsWith('image/');
}

String? _detectMime(List<int> data) => _isAvif(data)
    ? 'image/avif'
    : _resolver.lookup('no-file', headerBytes: data);

/// Detects textual payloads so an HTML or JSON error page can never be
/// stored as an image through the URL extension fallback.
String? _detectTextMime(List<int> data) {
  if (data.isEmpty) return null;
  final text = utf8.decode(data.take(512).toList(), allowMalformed: true);
  for (final rune in text.runes) {
    if (!_isTextRune(rune)) return null;
  }
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('<')) return 'text/html';
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    return 'application/json';
  }
  return 'text/plain';
}

bool _isTextRune(int rune) =>
    rune == 0x09 ||
    rune == 0x0a ||
    rune == 0x0d ||
    (rune >= 0x20 && rune != 0x7f);

FileType detectFileType(List<int> data, {String? fallbackExtension}) {
  var mime = _detectMime(data);
  if (mime == null || mime == 'application/octet-stream') {
    // Text payloads are never images, so a URL extension must not
    // promote an error page to one.
    final textMime = _detectTextMime(data);
    if (textMime != null) {
      return FileType('.${extensionFromMime(textMime)}', textMime);
    }
    if (fallbackExtension != null && data.isNotEmpty) {
      final fallback = FileType.fromExtension(fallbackExtension);
      if (fallback.mime.startsWith('image/')) return fallback;
    }
  }
  var ext = mime == null ? '' : extensionFromMime(mime);
  if (ext == 'jpe') {
    ext = 'jpg';
  }
  return FileType(".$ext", mime ?? 'application/octet-stream');
}
