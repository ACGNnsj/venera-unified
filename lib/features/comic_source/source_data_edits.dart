part of 'source.dart';

extension _SourceDataEdits on ComicSource {
  void _checkDataWrites() {
    if (_dataCloseFuture != null || _writeFreeze != null) {
      throw StateError('Comic source data is closing or frozen');
    }
    if (_hasDataOwner && !identical(ComicSource.find(key), this)) {
      throw StateError('Comic source data belongs to a retired instance');
    }
    if (_dataPath != null && _dataPath != App.dataPath) {
      throw StateError('Comic source data belongs to another directory');
    }
  }

  void _checkDataAdmission(int epoch) {
    if (epoch != _writeEpoch ||
        (_hasDataOwner && !identical(ComicSource.find(key), this))) {
      throw StateError(
        'Source data operation was invalidated before completion',
      );
    }
  }

  void _applyDataEdit(void Function(Map<String, dynamic>) edit) {
    final draft = Map<String, dynamic>.from(jsonDecode(jsonEncode(_data)));
    edit(draft);
    _replaceData(draft);
  }

  void _replaceData(Map<String, dynamic> value) {
    final next = ComicSource._snapshot(value);
    if (jsonEncode(_data['account']) != jsonEncode(next['account'])) {
      _accountRevision++;
    }
    _data = next;
  }

  Future<void> _saveEdit(SourceDataEdit edit) {
    try {
      _checkDataWrites();
      final writing = AppDataOperations.instance.access<int?>(() {
        _checkDataAdmission(edit._epoch);
        if (App.dataPath != edit._path) {
          throw StateError('Source edit belongs to another directory');
        }
        if (!edit._applied) {
          _applyDataEdit(edit._edit);
          edit._applied = true;
        }
        final contents = jsonEncode(_data);
        if (_stagingData) {
          _stagedSave = true;
          _stagedContents = contents;
          _stagedRevision++;
          return null;
        }
        return _enqueueFileWrite(edit._path, contents);
      });
      return _trackSave(_publishFileWrite(writing));
    } catch (error, stack) {
      return Future.error(error, stack);
    }
  }
}
