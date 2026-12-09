/// Pure helpers for composing and parsing `tag:` filters in search queries.
///
/// Kept free of Flutter imports so the behaviour can be unit tested directly.
library;

/// Builds a search query string from [keyword] and a list of [tags].
///
/// Every tag becomes a `tag:<value>` word; values containing whitespace are
/// wrapped in double quotes so they survive whitespace tokenization.
/// Returns only the tag words when [keyword] is blank.
String composeTagQuery(List<String> tags, String keyword) {
  final parts = <String>[];
  final trimmedKeyword = keyword.trim();
  if (trimmedKeyword.isNotEmpty) parts.add(trimmedKeyword);
  for (final tag in tags) {
    final value = tag.trim();
    if (value.isEmpty) continue;
    final quoted = value.contains(RegExp(r'\s'));
    parts.add(quoted ? 'tag:"$value"' : 'tag:$value');
  }
  return parts.join(' ');
}

/// Extracts the values of all `tag:` include filters from [text].
///
/// Quoted values are unquoted and lowercased, matching the normalization used
/// by `SearchQuery`. Exclusion filters (`-tag:`) and other fields are ignored.
List<String> parseTagTokens(String text) {
  final tags = <String>[];
  for (final token in _tokenize(text)) {
    if (token.startsWith('-')) continue;
    final idx = token.indexOf(':');
    if (idx <= 0) continue;
    if (token.substring(0, idx).toLowerCase() != 'tag') continue;
    var value = token.substring(idx + 1);
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    value = value.trim().toLowerCase();
    if (value.isEmpty) continue;
    tags.add(value);
  }
  return tags;
}

/// Removes the `tag:` include filters from [text], keeping every other token.
String stripTagTokens(String text) {
  final kept = <String>[];
  for (final token in _tokenize(text)) {
    if (!token.startsWith('-')) {
      final idx = token.indexOf(':');
      if (idx > 0 && token.substring(0, idx).toLowerCase() == 'tag') continue;
    }
    kept.add(token);
  }
  return kept.join(' ');
}

/// Splits [text] into whitespace separated tokens, keeping quoted segments
/// (e.g. `tag:"big ass"`) in one piece.
List<String> _tokenize(String text) {
  final tokens = <String>[];
  final buffer = StringBuffer();
  var inQuotes = false;
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (char == '"') {
      inQuotes = !inQuotes;
      buffer.write(char);
    } else if (!inQuotes && _isSpace(char)) {
      if (buffer.isNotEmpty) {
        tokens.add(buffer.toString());
        buffer.clear();
      }
    } else {
      buffer.write(char);
    }
  }
  if (buffer.isNotEmpty) tokens.add(buffer.toString());
  return tokens;
}

bool _isSpace(String char) =>
    char == ' ' || char == '\t' || char == '\n' || char == '\r';
