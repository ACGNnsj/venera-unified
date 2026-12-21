import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/res.dart';

/// Parses a search query string with optional syntax and provides
/// client-side filtering on [Comic] results returned by sources.
///
/// Supported syntax:
///   `keyword`        — plain search term, sent to the source as-is.
///   `-term`          — exclude results whose text blob contains *term*.
///   `"exact phrase"` — require the phrase to appear as-is (not split).
///   `tag:value`      — only keep results whose tags contain *value*.
///   `-tag:value`     — exclude results whose tags contain *value*.
///   `author:value`   — only keep results whose author field contains *value*.
///   `-author:value`  — exclude results whose author field contains *value*.
///
/// Tokens that don't match any special syntax are joined with spaces
/// and become [cleanKeyword], which is what gets sent to the source.
class SearchQuery {
  /// The keyword to send to the source (special syntax stripped).
  final String cleanKeyword;

  /// 普通关键词（含引号短语），**永不回退**为原始输入。
  /// 与 [cleanKeyword] 的区别：当用户只输入过滤器（如 `tag:ntr`）时，
  /// [cleanKeyword] 会回退为原始文本，而本字段为空串。
  /// 用途：下推给书源精确标签搜索接口（`search.tagSearch`）的 keyword 参数。
  final String plainKeyword;

  /// Lowercased terms that must NOT appear anywhere in the comic's text.
  final List<String> excludes;

  /// Lowercased phrases that MUST appear (not split into words).
  final List<String> exactPhrases;

  /// (field, value) pairs for include filters, e.g. ("tag", "action").
  final List<MapEntry<String, String>> fieldFilters;

  /// (field, value) pairs for exclude filters, e.g. ("tag", "ntr").
  final List<MapEntry<String, String>> excludeFieldFilters;

  /// True when there are client-side filters to apply.
  bool get hasFilters =>
      excludes.isNotEmpty ||
      exactPhrases.isNotEmpty ||
      fieldFilters.isNotEmpty ||
      excludeFieldFilters.isNotEmpty;

  /// 首个 `tag:` 包含过滤器的值（如 `tag:ntr` → `ntr`），无则返回 null。
  /// 书源实现了精确标签搜索接口（`search.tagSearch`）时，搜索层会把该值
  /// 下推给书源做原生 tag 搜索；未实现时由 [matches] 在客户端过滤兜底。
  String? get firstTagFilter {
    for (final f in fieldFilters) {
      if (f.key == 'tag') return f.value;
    }
    return null;
  }

  /// 全部 `tag:` 包含过滤器的值（保持解析顺序，保持小写化口径）。
  /// 多个标签之间为 AND 语义。
  List<String> get tagFilters => [
    for (final f in fieldFilters)
      if (f.key == 'tag') f.value,
  ];

  /// 返回移除了首个 `tag:` 包含过滤器的新 [SearchQuery]。
  ///
  /// 用途：该标签已下推给书源（`search.tagSearch`）在服务器端过滤后，
  /// 客户端不应再重复过滤 —— 书源搜索结果的 tags 往往只有分类信息
  /// （如 JM 的 parseComic 只填 category），不含实际标签，
  /// 重复过滤会把服务器命中的结果全部滤空。
  /// 其余过滤器（其它 `tag:`、`author:`、排除词等）保留继续客户端兜底。
  SearchQuery stripFirstTagFilter() {
    final removed = [...fieldFilters];
    for (var i = 0; i < removed.length; i++) {
      if (removed[i].key == 'tag') {
        removed.removeAt(i);
        break;
      }
    }
    return SearchQuery._(
      cleanKeyword: cleanKeyword,
      plainKeyword: plainKeyword,
      excludes: excludes,
      exactPhrases: exactPhrases,
      fieldFilters: removed,
      excludeFieldFilters: excludeFieldFilters,
    );
  }

  /// Treats [input] as literal search text with no query syntax. Used when a
  /// comic title is forwarded as a keyword; manually typed queries keep syntax.
  factory SearchQuery.literal(String input) {
    final keyword = input.trim();
    return SearchQuery._(cleanKeyword: keyword, plainKeyword: keyword);
  }

  const SearchQuery._({
    required this.cleanKeyword,
    required this.plainKeyword,
    this.excludes = const [],
    this.exactPhrases = const [],
    this.fieldFilters = const [],
    this.excludeFieldFilters = const [],
  });

  /// Parse [input] into a [SearchQuery].
  /// If the input contains no special syntax, [cleanKeyword] equals the
  /// trimmed input and [hasFilters] is false — zero overhead.
  static SearchQuery parse(String input) {
    final excludes = <String>[];
    final exactPhrases = <String>[];
    final fieldFilters = <MapEntry<String, String>>[];
    final excludeFieldFilters = <MapEntry<String, String>>[];
    final keywordParts = <String>[];

    // `tag:"value with spaces"` 会被通用引号短语规则吞掉，先替换为占位符，
    // 解析后再还原，保证含空格的多标签也能被识别为 tag 过滤器
    final quotedTags = <String>[];
    final working = input.replaceAllMapped(
      RegExp(r'(?<![\w-])(-?)tag:"([^"]*)"', caseSensitive: false),
      (m) {
        quotedTags.add(m.group(2)!.toLowerCase());
        return '${m.group(1) ?? ''}tag:__venera_tag_${quotedTags.length - 1}__';
      },
    );

    // 1. Extract "exact phrases" first so they don't get split by whitespace.
    final quoteRegex = RegExp(r'"([^"]*)"');
    for (final m in quoteRegex.allMatches(working)) {
      final phrase = m.group(1)!;
      if (phrase.isNotEmpty) {
        exactPhrases.add(phrase.toLowerCase());
        keywordParts.add(phrase); // also send to source as plain text
      }
    }
    String remaining = working.replaceAll(quoteRegex, ' ');

    // 2. Tokenise by whitespace.
    final tokens = remaining
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    for (final token in tokens) {
      if (token.startsWith('-')) {
        final term = token.substring(1);
        if (term.isEmpty) continue;

        final entry = _parseField(term);
        if (entry != null) {
          excludeFieldFilters.add(entry);
        } else {
          excludes.add(term.toLowerCase());
        }
      } else {
        final entry = _parseField(token);
        if (entry != null) {
          fieldFilters.add(entry);
        } else {
          keywordParts.add(token);
        }
      }
    }

    var clean = keywordParts.join(' ').trim();
    // If everything was stripped (e.g. user typed only filters), fall back
    // to the original input so the source gets something to search with.
    if (clean.isEmpty && input.trim().isNotEmpty) {
      clean = input.trim();
    }

    return SearchQuery._(
      cleanKeyword: clean,
      // plainKeyword 不做回退：只由普通关键词 token 组成，
      // 供下推给书源 tagSearch 的 keyword 使用，避免把 `tag:` 等语法字面量传给书源
      plainKeyword: keywordParts.join(' ').trim(),
      excludes: excludes,
      exactPhrases: exactPhrases,
      fieldFilters: [
        for (final f in fieldFilters)
          MapEntry(f.key, _restoreQuotedTag(f.value, quotedTags)),
      ],
      excludeFieldFilters: [
        for (final f in excludeFieldFilters)
          MapEntry(f.key, _restoreQuotedTag(f.value, quotedTags)),
      ],
    );
  }

  /// Try to parse `field:value` into a MapEntry. Returns null if the token
  /// is not a recognised field filter.
  static MapEntry<String, String>? _parseField(String token) {
    final idx = token.indexOf(':');
    if (idx <= 0 || idx == token.length - 1) return null;
    final field = token.substring(0, idx).toLowerCase();
    final value = token.substring(idx + 1).toLowerCase();
    if (value.isEmpty) return null;
    if (field == 'tag' || field == 'author') {
      return MapEntry(field, value);
    }
    return null;
  }

  /// 还原被占位符替换掉的引号标签值。
  static String _restoreQuotedTag(String value, List<String> quotedTags) {
    final m = RegExp(r'^__venera_tag_(\d+)__$').firstMatch(value);
    if (m == null) return value;
    final index = int.parse(m.group(1)!);
    return index < quotedTags.length ? quotedTags[index] : value;
  }

  /// Returns true if [comic] passes all client-side filters.
  bool matches(Comic comic) {
    if (!hasFilters) return true;

    final tags = comic.tags ?? <String>[];
    final titleLower = comic.title.toLowerCase();
    final subtitleLower = comic.subtitle?.toLowerCase() ?? '';
    final descLower = comic.description.toLowerCase();

    // Full-text blob for exclude / exact-phrase matching.
    final blob = StringBuffer()
      ..write(titleLower)
      ..write(' ')
      ..write(subtitleLower)
      ..write(' ')
      ..write(descLower)
      ..write(' ');
    for (final t in tags) {
      blob.write(t.toLowerCase());
      blob.write(' ');
    }
    final blobStr = blob.toString();

    // Excludes (full-text)
    for (final ex in excludes) {
      if (blobStr.contains(ex)) return false;
    }

    // Exact phrases
    for (final phrase in exactPhrases) {
      if (!blobStr.contains(phrase)) return false;
    }

    // Field include filters
    for (final f in fieldFilters) {
      if (!_fieldMatches(f, tags, subtitleLower, descLower)) {
        return false;
      }
    }

    // Field exclude filters
    for (final f in excludeFieldFilters) {
      if (_fieldMatches(f, tags, subtitleLower, descLower)) {
        return false;
      }
    }

    return true;
  }

  static bool _fieldMatches(
    MapEntry<String, String> f,
    List<String> tags,
    String subtitleLower,
    String descLower,
  ) {
    switch (f.key) {
      case 'tag':
        for (final t in tags) {
          if (t.toLowerCase().contains(f.value)) return true;
        }
        return false;
      case 'author':
        return subtitleLower.contains(f.value) || descLower.contains(f.value);
      default:
        return false;
    }
  }

  /// Filter a [Res<List<Comic>>] in-place (returns a new [Res]).
  /// If no filters are active, returns [res] unchanged.
  Res<List<Comic>> filterResult(Res<List<Comic>> res) {
    if (!hasFilters || res.error) return res;
    final filtered = res.data.where(matches).toList();
    return Res(filtered, subData: res.subData);
  }
}
