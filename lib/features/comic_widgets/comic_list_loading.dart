part of 'comic_list.dart';

extension _ComicListLoading on ComicListState {
  void _restoreState(Object? state) {
    if (state is! _ComicListSnapshot || !enablePageStorage) {
      return;
    }
    _maxPage = state.maxPage;
    _data.clear();
    for (final entry in state.data.entries) {
      _data[entry.key] = List.of(entry.value);
    }
    _page = state.page;
    _error = state.error;
    _nextUrl = state.nextUrl;
  }

  bool _isCurrent(int generation) => mounted && generation == _generation;

  bool get _isPaging =>
      GlobalPreferenceStore(
        appdata.settings,
      ).read(DiscoveryPreferences.comicListDisplayMode) ==
      'paging';

  Future<void> _loadPage(int page) async {
    final generation = _generation;
    final loadPage = widget.loadPage;
    final loadNext = widget.loadNext;
    if (loadPage == null && loadNext == null) {
      _error = "loadPage and loadNext can't be null at the same time";
      Future.microtask(() {
        if (_isCurrent(generation)) _setState(() {});
      });
      return;
    }
    if (_data[page] != null || _loading[page] == true) {
      return;
    }
    _loading[page] = true;
    try {
      if (loadPage != null) {
        var res = await loadPage(page);
        if (!_isCurrent(generation)) return;
        if (res.success) {
          if (res.data.isEmpty) {
            _setState(() {
              _data[page] = <Comic>[];
              _maxPage ??= page;
            });
          } else {
            _setState(() {
              _data[page] = List<Comic>.from(res.data);
              if (res.subData != null && res.subData is int) {
                _maxPage = res.subData;
              }
            });
          }
        } else {
          _setState(() {
            _error = res.errorMessage ?? "Unknown error".tl;
          });
        }
      } else {
        while (_isCurrent(generation) && _data[page] == null) {
          await _fetchNext(loadNext!, generation);
        }
        if (_isCurrent(generation)) {
          _setState(() {});
        }
      }
    } catch (error) {
      if (_isCurrent(generation)) {
        _setState(() => _error = error.toString());
      }
    } finally {
      if (_isCurrent(generation)) {
        _loading[page] = false;
        storeState();
      }
    }
  }

  Future<void> _fetchNext(
    Future<Res<List<Comic>>> Function(String?) loadNext,
    int generation,
  ) async {
    var res = await loadNext(_nextUrl);
    if (!_isCurrent(generation)) return;
    res.throwIfError();
    _data[_data.length + 1] = List<Comic>.from(res.data);
    if (res.subData == null) {
      _maxPage = _data.length;
    } else {
      _nextUrl = res.subData as String;
    }
  }
}

/// PageStorage is an in-memory UI snapshot, not a persisted data format. Active
/// requests belong to their original State and are never restored as loading.
class _ComicListSnapshot {
  _ComicListSnapshot({
    required this.maxPage,
    required Map<int, List<Comic>> data,
    required this.page,
    required this.error,
    required this.nextUrl,
  }) : data = Map.unmodifiable({
         for (final entry in data.entries)
           entry.key: List<Comic>.unmodifiable(entry.value),
       });

  final int? maxPage;
  final Map<int, List<Comic>> data;
  final int page;
  final String? error;
  final String? nextUrl;
}
