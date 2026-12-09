enum KeywordMatchMode { contains, wholeWord, exactTag }

/// What a matching rule does to the comic.
enum KeywordRuleAction { hide, blur }

/// Options accompany the existing string lists, so reading old settings never
/// rewrites their order, whitespace, duplicates or case policy.
class KeywordRule {
  const KeywordRule(
    this.keyword, {
    this.mode = KeywordMatchMode.contains,
    this.caseSensitive = false,
    this.action = KeywordRuleAction.hide,
  }) : isLegacy = false;

  const KeywordRule.legacy(this.keyword, {this.caseSensitive = true})
    : mode = KeywordMatchMode.contains,
      action = KeywordRuleAction.hide,
      isLegacy = true;

  factory KeywordRule.suggested(String keyword, {bool tag = false}) =>
      KeywordRule(
        keyword,
        mode: tag
            ? KeywordMatchMode.exactTag
            : isShortAbbreviation(keyword)
            ? KeywordMatchMode.wholeWord
            : KeywordMatchMode.contains,
      );

  static final _shortAbbreviation = RegExp(r'^[a-zA-Z]{1,3}$');
  static bool isShortAbbreviation(String word) =>
      _shortAbbreviation.hasMatch(word.trim());

  factory KeywordRule.read(
    String keyword,
    String? options, {
    bool comments = false,
  }) {
    final parts = options?.split(':');
    if (parts != null &&
        (parts.length == 2 || parts.length == 3) &&
        keyword.trim().isNotEmpty) {
      final mode = switch (parts[0]) {
        'contains' => KeywordMatchMode.contains,
        'wholeWord' => KeywordMatchMode.wholeWord,
        'exactTag' when !comments => KeywordMatchMode.exactTag,
        _ => null,
      };
      final sensitive = switch (parts[1]) {
        'sensitive' => true,
        'insensitive' => false,
        _ => null,
      };
      final action = parts.length == 3
          ? switch (parts[2]) {
              'hide' => KeywordRuleAction.hide,
              'blur' => KeywordRuleAction.blur,
              _ => null,
            }
          : KeywordRuleAction.hide;
      if (mode != null && sensitive != null && action != null) {
        return KeywordRule(
          keyword,
          mode: mode,
          caseSensitive: sensitive,
          action: action,
        );
      }
    }
    return KeywordRule.legacy(keyword, caseSensitive: !comments);
  }

  final String keyword;
  final KeywordMatchMode mode;
  final bool caseSensitive;
  final KeywordRuleAction action;
  final bool isLegacy;

  String? get storageOptions => isLegacy
      ? null
      : '${mode.name}:${caseSensitive ? 'sensitive' : 'insensitive'}'
            '${action == KeywordRuleAction.hide ? '' : ':${action.name}'}';

  /// Targeted namespace of this rule (`artist` / `exactid`), or null when the
  /// rule matches text and tags as usual.
  String? get namespace {
    final colon = keyword.indexOf(':');
    if (colon <= 0) return null;
    final name = keyword.substring(0, colon).trim().toLowerCase();
    return isTargetedNamespace(name) ? name : null;
  }

  /// Value after the targeted namespace prefix.
  String get namespaceValue =>
      keyword.substring(keyword.indexOf(':') + 1).trim();

  bool namespaceMatches(String value) => caseSensitive
      ? value == namespaceValue
      : value.toLowerCase() == namespaceValue.toLowerCase();

  @override
  bool operator ==(Object other) =>
      other is KeywordRule &&
      keyword == other.keyword &&
      mode == other.mode &&
      caseSensitive == other.caseSensitive &&
      action == other.action &&
      isLegacy == other.isLegacy;

  @override
  int get hashCode =>
      Object.hash(keyword, mode, caseSensitive, action, isLegacy);
}

enum KeywordMatchField {
  title,
  subtitle,
  description,
  tag,
  artist,
  exactId,
  comment,
}

/// Namespaces a rule can target instead of matching text or tags.
const _targetedNamespaces = {'artist', 'exactid'};

/// Whether a tag namespace names the comic's author.
bool isAuthorNamespace(String namespace) {
  const authorNamespaces = {
    'author',
    'authors',
    'artist',
    'artists',
    '作者',
    '画师',
  };
  return authorNamespaces.contains(namespace.trim().toLowerCase());
}

bool isTargetedNamespace(String namespace) =>
    _targetedNamespaces.contains(namespace.trim().toLowerCase());

/// Turns a details tag map into the flat `namespace:value` tags that lists
/// already carry, so one matcher serves both shapes.
List<String> flattenTagNamespaces(Map<String, List<String>> tags) => [
  for (final entry in tags.entries)
    for (final value in entry.value)
      if (value.trim().isNotEmpty) '${entry.key.trim()}:${value.trim()}',
];

/// Offsets refer to the original text, including case-insensitive matches.
class KeywordMatch {
  const KeywordMatch({
    required this.rule,
    required this.field,
    required this.text,
    required this.start,
    required this.end,
  });

  final KeywordRule rule;
  final KeywordMatchField field;
  final String text;
  final int start;
  final int end;
}
