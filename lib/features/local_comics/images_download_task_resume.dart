part of 'images_download_task.dart';

extension _ImagesDownloadResume on ImagesDownloadTask {
  Future<Res<T>> _runDownloadStepWithRetry<T>(
    int generation,
    Future<T> Function() task,
  ) async {
    try {
      if (!_isCurrentRun(generation)) {
        throw OperationFailure.message('Canceled', kind: FailureKind.cancelled);
      }
      return Res(await _retry!.run(task, retryUnknown: true));
    } catch (error, stack) {
      return Res.fromException(error, stack);
    }
  }

  /// Resolves a chapter's page list for downloading.
  ///
  /// A collection serves already-downloaded chapters as `file://` paths so the
  /// reader can use them offline, but this path feeds the URLs straight to the
  /// HTTP client. Asking the collection for the download variant makes it skip
  /// that shortcut and return real network URLs. With no hooks registered the
  /// source is used directly, exactly as before collections existed.
  Future<Res<List<String>>> _loadPagesForDownload(String? ep) {
    final hooks = collectionDownloadHooks;
    if (hooks != null && hooks.isCollectionSource(source.key)) {
      return hooks.loadPagesForDownload(comicId, ep);
    }
    return source.loadComicPages!(comicId, ep);
  }

  void _scheduleTasks() {
    if (!_isRunning) return;
    final generation = _runGeneration;
    var images = _images![_images!.keys.elementAt(_chapter)]!;
    var downloading = 0;
    for (var i = _index; i < images.length; i++) {
      if (downloading >= _maxConcurrentTasks) {
        return;
      }
      if (tasks[i] != null) {
        if (!tasks[i]!.isComplete) {
          downloading++;
        }
        // The main loop owns exhausted failures. Prefetch completion must not
        // recreate a failed wrapper and silently reset its retry budget.
        continue;
      }
      var task = _createImageTask(_images!.keys.elementAt(_chapter), i);
      tasks[i] = task;
      task.wait().then((task) {
        if (task.isComplete && _isCurrentRun(generation)) {
          _scheduleTasks();
        }
      });
      downloading++;
    }
  }

  Future<void> _resume(int generation) async {
    if (!_isCurrentRun(generation)) return;
    final stopped = _pendingStops;
    if (stopped != null) {
      await stopped;
      if (identical(_pendingStops, stopped)) _pendingStops = null;
    }
    if (!_isCurrentRun(generation)) return;
    runRecorder();

    if (comic == null) {
      _message = "Fetching comic info...".tl;
      _notify();
      var res = await _runDownloadStepWithRetry(generation, () async {
        var r = await source.loadComicInfo!(comicId);
        return r.data;
      });
      if (!_isCurrentRun(generation)) {
        return;
      }
      if (res.error) {
        _setError("Error: ${res.errorMessage}");
        return;
      } else {
        comic = res.data;
      }
    }

    if (path == null) {
      try {
        final allocation = _allocationFuture = _allocateOutput();
        try {
          await allocation;
        } finally {
          if (identical(_allocationFuture, allocation)) {
            _allocationFuture = null;
          }
        }
        if (!_isCurrentRun(generation)) return;
      } catch (e, s) {
        if (!_isCurrentRun(generation)) return;
        Log.error("Download", e.toString(), s);
        _setError("Error: $e");
        return;
      }
    }

    await _storage.saveCurrentDownloadingTasks();
    if (!_isCurrentRun(generation)) return;

    if (_cover == null) {
      _message = "Downloading cover...".tl;
      _notify();
      var res = await _runDownloadStepWithRetry(generation, () async {
        Uint8List? data;
        final thumbnail = StreamIterator(
          _loadThumbnail(comic!.cover, source.key),
        );
        _thumbnail = thumbnail;
        try {
          while (await thumbnail.moveNext()) {
            if (!_isCurrentRun(generation)) return null;
            final progress = thumbnail.current;
            if (progress.imageBytes != null) data = progress.imageBytes;
          }
        } finally {
          await thumbnail.cancel();
          if (identical(_thumbnail, thumbnail)) _thumbnail = null;
        }
        // A stream may already have produced bytes when cancellation starts.
        // Never write those bytes into a canceled or replacement run's path.
        if (!_isCurrentRun(generation)) return null;
        if (data == null) {
          throw OperationFailure.message("Failed to download cover");
        }
        final outputPath = path;
        if (outputPath == null) return null;
        var coverBytes = await upscaleIfEnabled(
          data,
          cacheKey: 'dl:$comicId:cover',
          enabled: GlobalPreferenceStore(
            appdata.settings,
          ).read(ReaderPreferences.upscaleApplyToDownloads),
        );
        if (!_isCurrentRun(generation)) return null;
        var fileType = detectFileType(coverBytes);
        var file = File(FilePath.join(outputPath, "cover${fileType.ext}"));
        file.writeAsBytesSync(coverBytes);
        return "file://${file.path}";
      });
      if (!_isCurrentRun(generation)) {
        return;
      }
      if (res.error) {
        Log.error("Download", res.errorMessage!);
        _setError("Error: ${res.errorMessage}");
        return;
      } else {
        _cover = res.data;
        _notify();
      }
      await _storage.saveCurrentDownloadingTasks();
      if (!_isCurrentRun(generation)) return;
    }

    if (_images == null) {
      final collectionHooks = collectionDownloadHooks;
      if (collectionHooks != null &&
          collectionHooks.isCollectionSource(source.key)) {
        final resolved = await _runDownloadStepWithRetry(generation, () async {
          final expansion = await collectionHooks.resolveChapters(
            comic: comic!,
            chapters: _filterChapters,
            isCancelled: () => !_isCurrentRun(generation),
          );
          if (!_isCurrentRun(generation)) {
            throw OperationFailure.message(
              'Canceled',
              kind: FailureKind.cancelled,
            );
          }
          comic = expansion.comic;
          _activeChapters = expansion.chapters;
        });
        if (!_isCurrentRun(generation)) {
          return;
        }
        if (resolved.error) {
          Log.error("Download", resolved.errorMessage!);
          _setError("Error: ${resolved.errorMessage}");
          return;
        }
        await _storage.saveCurrentDownloadingTasks();
        if (!_isCurrentRun(generation)) return;
      }
      if (comic!.chapters == null) {
        _message = "Fetching image list...".tl;
        _notify();
        var res = await _runDownloadStepWithRetry(generation, () async {
          var r = await _loadPagesForDownload(null);
          return r.data;
        });
        if (!_isCurrentRun(generation)) {
          return;
        }
        if (res.error) {
          Log.error("Download", res.errorMessage!);
          _setError("Error: ${res.errorMessage}");
          return;
        } else {
          _images = {'': res.data};
          _totalCount = _images!['']!.length;
        }
      } else {
        final fetchedImages = <String, List<String>>{};
        var totalCount = 0;
        int cpCount = 0;
        int totalCpCount =
            _filterChapters?.length ?? comic!.chapters!.allChapters.length;
        for (var i in comic!.chapters!.allChapters.keys) {
          if (_filterChapters != null && !_filterChapters!.contains(i)) {
            continue;
          }
          _message = "Fetching image list (@a/@b)...".tlParams({
            "a": cpCount,
            "b": totalCpCount,
          });
          _notify();
          var res = await _runDownloadStepWithRetry(generation, () async {
            var r = await _loadPagesForDownload(i);
            return r.data;
          });
          if (!_isCurrentRun(generation)) {
            return;
          }
          if (res.error) {
            Log.error("Download", res.errorMessage!);
            _setError("Error: ${res.errorMessage}");
            return;
          } else {
            fetchedImages[i] = res.data;
            totalCount += res.data.length;
            cpCount++;
          }
        }
        // Publish only a complete list owned by this run. A paused partial
        // fetch must not look ready to the next resume attempt.
        _images = fetchedImages;
        _totalCount = totalCount;
      }
      _message = "$_downloadedCount/$_totalCount";
      _notify();
      await _storage.saveCurrentDownloadingTasks();
      if (!_isCurrentRun(generation)) return;
    }

    tasks.clear();
    if (!await _retryMissingImages(generation)) return;
    while (_chapter < _images!.length) {
      var images = _images![_images!.keys.elementAt(_chapter)]!;
      tasks.clear();
      while (_index < images.length) {
        _scheduleTasks();
        var task = tasks[_index]!;
        await task.wait();
        if (!_isCurrentRun(generation)) {
          return;
        }
        if (task.error != null) {
          Log.error("Download", task.error.toString());
          if (!skipUnavailableImages || !task.canSkip) {
            _setError("Error: ${task.error}");
            return;
          }
          (_missingImages[_images!.keys.elementAt(_chapter)] ??= {}).add(
            _index,
          );
        } else {
          _downloadedCount++;
        }
        _index++;
        _message = _progressMessage;
        _notify();
        await _storage.saveCurrentDownloadingTasks();
        if (!_isCurrentRun(generation)) return;
      }
      _index = 0;
      _chapter++;
    }

    if (missingImageCount > 0) {
      _stopRun();
      _awaitingMissingPages = true;
      try {
        _storage.retainIncompleteTask(this);
        _ownedOutputPath = null;
      } catch (error, stack) {
        _awaitingMissingPages = false;
        Log.error('Download', error, stack);
        _setError('Error: $error');
        return;
      }
      _notify();
      return;
    }
    _storage.completeTask(this);
    _ownedOutputPath = null;
    _isRunning = false;
    stopRecorder();
  }
}
