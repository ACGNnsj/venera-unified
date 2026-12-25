part of 'source_transaction_journal.dart';

extension _SourceTransactionJournalIntent on SourceTransactionJournal {
  List<Map<String, dynamic>> get _entries =>
      (_intent!['entries'] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic> get _owned => _intent!['owned'] as Map<String, dynamic>;

  void _save() {
    _checkActive();
    final payload = jsonEncode(_intent);
    _db.execute('INSERT OR REPLACE INTO mutations VALUES (?, ?, ?)', [
      _intent!['id'],
      payload,
      sha256.convert(utf8.encode(payload)).toString(),
    ]);
  }

  void _checkActive() {
    if (_closed || _finished) {
      throw StateError('Source transaction is closed or resolved');
    }
  }

  Future<void> _event(String phase) async => _observer?.call(phase);

  void _load(String id, String payload, String digest) {
    if (digest != sha256.convert(utf8.encode(payload)).toString()) {
      throw const FormatException('Source transaction digest mismatch');
    }
    _intent = jsonDecode(payload) as Map<String, dynamic>;
    _finished = false;
    _validate(id);
  }

  void _checkDelta(Map<String, dynamic> delta) {
    final fields = delta['fields'] as Map<String, dynamic>;
    if (fields.keys.any(
      (key) => !SourceTransactionJournal._fields.contains(key),
    )) {
      throw const FormatException('Unexpected source settings field');
    }
    for (final change in fields.values) {
      if (change is! Map ||
          !change.containsKey('before') ||
          !change.containsKey('after')) {
        throw const FormatException('Invalid source settings change');
      }
    }
    final origin = delta['origin'] as Map?;
    if (origin != null &&
        (origin['key'] is! String ||
            !SourceTransactionJournal._keys.hasMatch(origin['key'] as String) ||
            !origin.containsKey('before') ||
            !origin.containsKey('after'))) {
      throw const FormatException('Invalid source origin change');
    }
  }
}
