part of 'translation_service.dart';

extension ImageTranslationServiceGlossary on ImageTranslationService {
  Map<String, Map<String, String>> get _allGlossaries {
    if (_glossaries == null) {
      var stored =
          appdata.implicitData[ImageTranslationService._comicGlossaryKey];
      _glossaries = <String, Map<String, String>>{};
      var cleaned = false;
      if (stored is Map) {
        stored.forEach((k, v) {
          if (v is! Map) return;
          var glossary = <String, String>{};
          v.forEach((ik, iv) {
            var source = ik.toString();
            var translation = iv.toString();
            // Drop entries an earlier version stored before the term filter
            // existed (whole sentences, URLs, numbers) so they stop being fed
            // back to the model and inflating the prompt.
            if (LlmTranslator.isValidGlossaryTerm(source, translation)) {
              glossary[source] = translation;
            } else {
              cleaned = true;
            }
          });
          if (glossary.length > ImageTranslationService._maxGlossaryEntries) {
            var keys = glossary.keys.toList();
            for (var key in keys.take(
              glossary.length - ImageTranslationService._maxGlossaryEntries,
            )) {
              glossary.remove(key);
            }
            cleaned = true;
          }
          _glossaries![k.toString()] = glossary;
        });
      }
      // Persist the cleaned form once so the cost is paid a single time.
      if (cleaned) {
        appdata.implicitData[ImageTranslationService._comicGlossaryKey] =
            _glossaries;
        appdata.writeImplicitData();
      }
    }
    return _glossaries!;
  }

  Map<String, String> _glossaryFor(String comicKey) {
    return _allGlossaries[comicKey] ?? const {};
  }

  /// The learned glossary of a comic ('cid@sourceKey'), as an unmodifiable copy
  /// for the per-comic glossary editor.
  Map<String, String> glossaryOf(String cid, String sourceKey) {
    return Map.unmodifiable(_glossaryFor('$cid@$sourceKey'));
  }

  /// Adds or updates one glossary entry for a comic, correcting or seeding a
  /// name translation by hand. Takes effect on the next page/chapter without a
  /// re-translate. Returns false if the term is rejected (too long / URL /
  /// sentence) or the cap is reached for a new key.
  bool setGlossaryEntry(
    String cid,
    String sourceKey,
    String source,
    String translation,
  ) {
    source = source.trim();
    translation = translation.trim();
    if (!LlmTranslator.isValidGlossaryTerm(source, translation)) {
      return false;
    }
    var comicKey = '$cid@$sourceKey';
    var all = _allGlossaries;
    var glossary = all.putIfAbsent(comicKey, () => <String, String>{});
    if (!glossary.containsKey(source) &&
        glossary.length >= ImageTranslationService._maxGlossaryEntries) {
      return false;
    }
    glossary[source] = translation;
    // Adding a term by hand means the user wants it, so lift any prior block.
    _allBlockedTerms[comicKey]?.remove(source);
    _persistBlockedTerms();
    appdata.implicitData[ImageTranslationService._comicGlossaryKey] = all;
    appdata.writeImplicitData();
    _notify();
    return true;
  }

  /// Removes one glossary entry for a comic. When [block] is true the source
  /// term is also added to the comic's block list so it will not be re-learned
  /// on later pages (a plain delete would just reappear next time the model
  /// reports it).
  void removeGlossaryEntry(
    String cid,
    String sourceKey,
    String source, {
    bool block = false,
  }) {
    var comicKey = '$cid@$sourceKey';
    var glossary = _allGlossaries[comicKey];
    var removed = glossary != null && glossary.remove(source) != null;
    if (removed) {
      appdata.implicitData[ImageTranslationService._comicGlossaryKey] =
          _allGlossaries;
    }
    if (block) {
      _addBlockedTerm(comicKey, source);
    }
    if (removed || block) {
      appdata.writeImplicitData();
      _notify();
    }
  }

  /// Merges a decoded glossary file (or another comic's table) into a comic.
  ///
  /// [replace] drops the terms this file does not carry, which is what a user
  /// re-importing a corrected file expects. Without it the file is added to
  /// what the comic already learned. On a conflict [preferImported] decides
  /// whether the file's translation wins over the established one. Returns the
  /// number of terms added or changed.
  int importGlossary(
    String cid,
    String sourceKey,
    Map<String, String> terms, {
    bool replace = false,
    bool preferImported = false,
  }) {
    var comicKey = '$cid@$sourceKey';
    var all = _allGlossaries;
    var current = all.putIfAbsent(comicKey, () => <String, String>{});
    var merged = <String, String>{};
    var changed = 0;
    for (final entry in terms.entries) {
      final source = entry.key.trim();
      final translation = entry.value.trim();
      if (!LlmTranslator.isValidGlossaryTerm(source, translation)) continue;
      merged[source] = translation;
    }
    if (replace && merged.isEmpty) return 0;
    if (replace) {
      changed = merged.length;
      current
        ..clear()
        ..addAll(merged);
      // The file is the new truth: an imported name must not be filtered out
      // later by a block the user set on the old one.
      _unblockImported(comicKey, merged.keys);
    } else {
      merged.forEach((source, translation) {
        final existing = current[source];
        if (existing == translation) return;
        if (existing != null && !preferImported) return;
        current[source] = translation;
        changed++;
      });
      _unblockImported(comicKey, merged.keys);
    }
    if (changed == 0) return 0;
    while (current.length > ImageTranslationService._maxGlossaryEntries) {
      current.remove(current.keys.first);
    }
    appdata.implicitData[ImageTranslationService._comicGlossaryKey] = all;
    appdata.writeImplicitData();
    _notify();
    return changed;
  }

  /// Lifts blocks on freshly imported terms: an imported name is a deliberate
  /// instruction, so a stale block must not keep it out of later pages.
  void _unblockImported(String comicKey, Iterable<String> sources) {
    var blocked = _allBlockedTerms[comicKey];
    if (blocked == null) return;
    var changed = false;
    for (final source in sources) {
      if (blocked.remove(source)) changed = true;
    }
    if (changed) _persistBlockedTerms();
  }

  Map<String, Set<String>> get _allBlockedTerms {
    if (_blockedTerms == null) {
      var stored =
          appdata.implicitData[ImageTranslationService._blockedTermsKey];
      _blockedTerms = <String, Set<String>>{};
      if (stored is Map) {
        stored.forEach((k, v) {
          if (v is List) {
            _blockedTerms![k.toString()] = v.map((e) => e.toString()).toSet();
          }
        });
      }
    }
    return _blockedTerms!;
  }

  void _addBlockedTerm(String comicKey, String source) {
    if (source.isEmpty) return;
    var set = _allBlockedTerms.putIfAbsent(comicKey, () => <String>{});
    set.add(source);
    _persistBlockedTerms();
  }

  void _persistBlockedTerms() {
    appdata.implicitData[ImageTranslationService._blockedTermsKey] =
        _allBlockedTerms.map((k, v) => MapEntry(k, v.toList()));
  }

  /// The blocked source terms of a comic, for the glossary editor.
  List<String> blockedTermsOf(String cid, String sourceKey) {
    return _allBlockedTerms['$cid@$sourceKey']?.toList() ?? const [];
  }

  /// Lifts the block on a term so it can be learned/added again.
  void unblockTerm(String cid, String sourceKey, String source) {
    var comicKey = '$cid@$sourceKey';
    var set = _allBlockedTerms[comicKey];
    if (set == null || !set.remove(source)) return;
    _persistBlockedTerms();
    appdata.writeImplicitData();
    _notify();
  }

  bool _isBlocked(String comicKey, String source) {
    return _allBlockedTerms[comicKey]?.contains(source) ?? false;
  }

  void _mergeGlossary(String comicKey, Map<String, String> discovered) {
    if (discovered.isEmpty) return;
    var all = _allGlossaries;
    var glossary = all.putIfAbsent(comicKey, () => <String, String>{});
    var changed = false;
    discovered.forEach((source, translation) {
      // First agreed translation wins: an established name is not overwritten
      // by a later page's rephrasing, which keeps it stable.
      // Validate here too: the parse-time filter is the primary guard, but a
      // future caller of _mergeGlossary must not be able to insert bloat.
      if (!LlmTranslator.isValidGlossaryTerm(source, translation)) return;
      // Blocked terms must never be re-learned, even if the model keeps
      // reporting them.
      if (_isBlocked(comicKey, source)) return;
      if (!glossary.containsKey(source)) {
        glossary[source] = translation;
        changed = true;
      }
    });
    if (!changed) return;
    while (glossary.length > ImageTranslationService._maxGlossaryEntries) {
      glossary.remove(glossary.keys.first);
    }
    appdata.implicitData[ImageTranslationService._comicGlossaryKey] = all;
    appdata.writeImplicitData();
  }

  /// Drops a comic's learned glossary. Called on re-translate so a wrong name
  /// established on an earlier run does not get re-fed to the model and
  /// perpetuated.
  void _clearGlossary(String comicKey) {
    var all = _allGlossaries;
    if (all.remove(comicKey) == null) return;
    appdata.implicitData[ImageTranslationService._comicGlossaryKey] = all;
    appdata.writeImplicitData();
  }
}
