import 'dart:convert';

import 'package:venera_unified/foundation/image_translation/llm_translator.dart';

/// A glossary file parsed into usable terms plus the rows that were rejected.
class GlossaryFileData {
  GlossaryFileData({
    required Map<String, String> terms,
    required List<MapEntry<String, String>> invalidEntries,
    this.sourceLang,
    this.targetLang,
  }) : terms = Map.unmodifiable(terms),
       invalidEntries = List.unmodifiable(invalidEntries);

  final Map<String, String> terms;
  final List<MapEntry<String, String>> invalidEntries;
  final String? sourceLang;
  final String? targetLang;
}

/// Reads and writes glossary files so a comic's names can be prepared on a
/// computer and shared with another reader.
///
/// Accepted formats: json (this app's own export), csv/tsv with a
/// `source,translation` header, and txt (one `source<TAB>translation` or
/// `source=translation` pair per line).
abstract final class GlossaryFile {
  static const extensions = ['json', 'csv', 'tsv', 'txt'];

  /// Larger files are refused before decoding: a glossary is a few thousand
  /// short pairs, never megabytes.
  static const maxBytes = 2 * 1024 * 1024;

  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  static GlossaryFileData decode(List<int> bytes, String extension) {
    final format = _format(extension);
    if (bytes.length > maxBytes) {
      throw const FormatException('Glossary file is too large');
    }
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('Glossary file must use UTF-8');
    }
    if (text.startsWith('\ufeff')) text = text.substring(1);
    switch (format) {
      case 'json':
        return _json(text);
      case 'csv':
      case 'tsv':
        final rows = _table(text, format == 'csv' ? ',' : '\t');
        if (rows.isEmpty ||
            rows.first.length != 2 ||
            rows.first[0].trim().toLowerCase() != 'source' ||
            rows.first[1].trim().toLowerCase() != 'translation') {
          throw const FormatException('Invalid glossary file format');
        }
        return _entries(_twoColumns(rows.skip(1)));
      default:
        return _entries([
          for (final line in const LineSplitter().convert(text))
            if (line.trim().isNotEmpty) _textEntry(line),
        ]);
    }
  }

  static String encode(
    Map<String, String> terms,
    String extension, {
    String? sourceLang,
    String? targetLang,
  }) {
    final format = _format(extension);
    if (format == 'json') {
      return '${const JsonEncoder.withIndent('  ').convert({'version': 1, 'sourceLang': ?sourceLang, 'targetLang': ?targetLang, 'terms': terms})}\n';
    }
    if (format == 'txt') {
      return terms.entries
          .map((entry) => '${entry.key}\t${entry.value}\n')
          .join();
    }
    final separator = format == 'csv' ? ',' : '\t';
    String quote(String value) =>
        value.contains(separator) || value.contains(RegExp('["\r\n]'))
        ? '"${value.replaceAll('"', '""')}"'
        : value;
    final rows = [
      'source${separator}translation',
      for (final entry in terms.entries)
        '${quote(entry.key)}$separator${quote(entry.value)}',
    ];
    return '${rows.join('\n')}\n';
  }

  static String _format(String extension) {
    final format = extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (!extensions.contains(format)) {
      throw const FormatException('Unsupported glossary file format');
    }
    return format;
  }

  static GlossaryFileData _json(String text) {
    dynamic value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Invalid glossary file format');
    }
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid glossary file format');
    }
    // A flat {source: translation} map is accepted too, so a hand-written
    // file works without knowing this app's envelope.
    if (value.values.every((entry) => entry is String)) {
      return _entries([
        for (final entry in value.entries)
          MapEntry(entry.key, entry.value as String),
      ]);
    }
    const allowed = {'version', 'sourceLang', 'targetLang', 'terms'};
    if (value.keys.any((key) => !allowed.contains(key)) ||
        value['version'] != 1 ||
        value['terms'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid glossary file format');
    }
    for (final key in ['sourceLang', 'targetLang']) {
      if (value.containsKey(key) &&
          (value[key] is! String || (value[key] as String).trim().isEmpty)) {
        throw const FormatException('Invalid glossary file format');
      }
    }
    final terms = value['terms'] as Map<String, dynamic>;
    if (terms.values.any((entry) => entry is! String)) {
      throw const FormatException('Invalid glossary file format');
    }
    return _entries(
      [
        for (final entry in terms.entries)
          MapEntry(entry.key, entry.value as String),
      ],
      sourceLang: (value['sourceLang'] as String?)?.trim(),
      targetLang: (value['targetLang'] as String?)?.trim(),
    );
  }

  static GlossaryFileData _entries(
    Iterable<MapEntry<String, String>> entries, {
    String? sourceLang,
    String? targetLang,
  }) {
    final terms = <String, String>{};
    final invalid = <String, String>{};
    for (final entry in entries) {
      final source = entry.key.trim();
      final translation = entry.value.trim();
      final previous = terms[source] ?? invalid[source];
      // The same source twice is fine when it agrees; a disagreement cannot be
      // resolved for the user, so the file is refused instead of guessed at.
      if (previous != null) {
        if (previous != translation) {
          throw const FormatException(
            'Glossary file has conflicting duplicate terms',
          );
        }
        continue;
      }
      if (_controls.hasMatch(entry.key) ||
          _controls.hasMatch(entry.value) ||
          !LlmTranslator.isValidGlossaryTerm(source, translation)) {
        invalid[source] = translation;
      } else {
        terms[source] = translation;
      }
    }
    return GlossaryFileData(
      terms: terms,
      invalidEntries: invalid.entries.toList(),
      sourceLang: sourceLang,
      targetLang: targetLang,
    );
  }

  static MapEntry<String, String> _textEntry(String line) {
    if (line.contains('\t')) {
      final columns = line.split('\t');
      if (columns.length != 2) {
        throw const FormatException('Invalid glossary file format');
      }
      return MapEntry(columns[0], columns[1]);
    }
    final separator = line.indexOf('=');
    if (separator < 0) {
      throw const FormatException('Invalid glossary file format');
    }
    return MapEntry(
      line.substring(0, separator),
      line.substring(separator + 1),
    );
  }

  static Iterable<MapEntry<String, String>> _twoColumns(
    Iterable<List<String>> rows,
  ) sync* {
    for (final row in rows) {
      if (row.length != 2) {
        throw const FormatException('Invalid glossary file format');
      }
      yield MapEntry(row[0], row[1]);
    }
  }

  /// RFC 4180 style reader: quoted fields may hold separators, newlines and
  /// doubled quotes.
  static List<List<String>> _table(String text, String separator) {
    final rows = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    var rowHasContent = false;

    void finishField() {
      row.add(field.toString());
      field = StringBuffer();
      closedQuote = false;
    }

    void finishRow() {
      finishField();
      if (rowHasContent || row.length > 1) rows.add(row);
      row = [];
      rowHasContent = false;
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
            closedQuote = true;
          }
        } else {
          field.write(char);
        }
      } else if (char == separator) {
        rowHasContent = true;
        finishField();
      } else if (char == '\r' || char == '\n') {
        finishRow();
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      } else if (closedQuote || (char == '"' && field.isNotEmpty)) {
        throw const FormatException('Invalid glossary file format');
      } else if (char == '"') {
        quoted = true;
        rowHasContent = true;
      } else {
        field.write(char);
        if (char.trim().isNotEmpty) rowHasContent = true;
      }
    }
    if (quoted) throw const FormatException('Invalid glossary file format');
    finishRow();
    return rows;
  }
}
