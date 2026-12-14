import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:venera_unified/network/app_dio.dart';
import 'package:venera_unified/foundation/extensions.dart';

class FileDownloader {
  final String url;
  final String savePath;
  final int maxConcurrent;

  /// How many newly written bytes may accumulate before the resume status
  /// sidecar is rewritten. Zero restores the old write-on-every-buffer behavior.
  final int statusWriteInterval;

  FileDownloader(
    this.url,
    this.savePath, {
    this.maxConcurrent = 4,
    int? chunkSize,
    this.statusWriteInterval = 1024 * 1024,
  }) {
    if (chunkSize != null) {
      _kChunkSize = chunkSize;
    }
  }

  int _currentBytes = 0;

  int _bytesSinceStatusWrite = 0;

  int _lastBytes = 0;

  late int _fileSize;

  final _dio = Dio();

  final _cancelToken = CancelToken();

  RandomAccessFile? _file;

  Future<void> _writeQueue = Future.value();

  int _kChunkSize = 16 * 1024 * 1024;

  bool _canceled = false;

  late List<_DownloadBlock> _blocks;

  void _cancelActiveRequests([String reason = 'Download canceled']) {
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel(reason);
    }
    _dio.close(force: true);
  }

  Future<void> _writeStatus() async {
    var file = File("$savePath.download");
    await file.writeAsString(_blocks.map((e) => e.toString()).join("\n"));
    _bytesSinceStatusWrite = 0;
  }

  Future<void> _readStatus() async {
    var file = File("$savePath.download");
    if (!await file.exists()) {
      return;
    }

    var lines = await file.readAsLines();
    _blocks = lines.map((e) => _DownloadBlock.fromString(e)).toList();
  }

  /// create file and write empty bytes
  Future<void> _prepareFile() async {
    var file = File(savePath);
    if (await file.exists()) {
      if (file.lengthSync() == _fileSize &&
          File("$savePath.download").existsSync()) {
        _file = await file.open(mode: FileMode.append);
        return;
      } else {
        await file.delete();
      }
    }

    await file.create(recursive: true);
    _file = await file.open(mode: FileMode.append);
    await _file!.truncate(_fileSize);
  }

  Future<void> _createTasks() async {
    var res = await _dio.head(url, cancelToken: _cancelToken);
    var length = res.headers["content-length"]?.first;
    _fileSize = length == null ? 0 : int.parse(length);

    await _prepareFile();

    if (File("$savePath.download").existsSync()) {
      await _readStatus();
      _currentBytes = _blocks.fold<int>(
        0,
        (previousValue, element) => previousValue + element.downloadedBytes,
      );
    } else {
      if (_fileSize > 1024 * 1024 * 1024) {
        _kChunkSize = 64 * 1024 * 1024;
      } else if (_fileSize > 512 * 1024 * 1024) {
        _kChunkSize = 32 * 1024 * 1024;
      }

      _blocks = [];
      for (var i = 0; i < _fileSize; i += _kChunkSize) {
        var end = i + _kChunkSize;
        if (end > _fileSize) {
          _blocks.add(_DownloadBlock(i, _fileSize, 0, false));
        } else {
          _blocks.add(_DownloadBlock(i, i + _kChunkSize, 0, false));
        }
      }
      // Persist the block plan before any range request so an early failure (or
      // process death) still leaves a resumable status file.
      await _writeStatus();
    }
  }

  Stream<DownloadingStatus> start() {
    var stream = StreamController<DownloadingStatus>();
    _download(stream);
    return stream.stream;
  }

  void _reportStatus(StreamController<DownloadingStatus> stream) {
    stream.add(DownloadingStatus(_currentBytes, _fileSize, 0));
  }

  void _download(StreamController<DownloadingStatus> resultStream) async {
    Timer? statusTimer;
    try {
      // Pooled rhttp client: proxy/DNS/TLS come from RHttpAdapter.settings.
      _dio.httpClientAdapter = RHttpAdapter();

      // get file size
      await _createTasks();

      if (_canceled) {
        await _file?.close();
        _file = null;
        resultStream.close();
        return;
      }

      // The file on disk is pre-allocated to the reported size, so a
      // missing or empty content-length means nothing was downloaded.
      if (_fileSize <= 0) {
        await _file?.close();
        _file = null;
        resultStream.addError(
          Exception("Download failed: the server reported an empty file."),
        );
        resultStream.close();
        return;
      }

      // check if file is downloaded
      if (_currentBytes >= _fileSize) {
        await _file!.close();
        _file = null;
        _reportStatus(resultStream);
        resultStream.close();
        return;
      }

      _reportStatus(resultStream);

      statusTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_canceled || _currentBytes >= _fileSize) {
          timer.cancel();
          return;
        }
        resultStream.add(
          DownloadingStatus(
            _currentBytes,
            _fileSize,
            _currentBytes - _lastBytes,
          ),
        );
        _lastBytes = _currentBytes;
      });

      // start downloading
      await _scheduleDownload();
      if (_canceled) {
        resultStream.close();
        return;
      }
      await _writeQueue;
      await _flushStatus();
      await _file!.close();
      _file = null;
      await File("$savePath.download").delete();

      // check if download is finished
      if (_currentBytes < _fileSize) {
        resultStream.addError(
          Exception(
            "Download failed: Expected $_fileSize bytes, "
            "but only $_currentBytes bytes downloaded.",
          ),
        );
        resultStream.close();
        return;
      }

      resultStream.add(DownloadingStatus(_currentBytes, _fileSize, 0, true));
      resultStream.close();
    } catch (e, s) {
      final wasCanceled = _canceled;
      _canceled = true;
      _cancelActiveRequests();
      await _writeQueue.catchError((_) {});
      await _flushStatus();
      await _file?.close();
      _file = null;
      if (wasCanceled &&
          e is DioException &&
          e.type == DioExceptionType.cancel) {
        resultStream.close();
        return;
      }
      resultStream.addError(e, s);
      resultStream.close();
    } finally {
      statusTimer?.cancel();
    }
  }

  Future<void> _scheduleDownload() async {
    final tasks = <Future<void>>[];
    Object? firstError;
    StackTrace? firstStackTrace;

    void captureError(Object error, StackTrace stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
      _canceled = true;
      _cancelActiveRequests('Download block failed');
    }

    while (true) {
      if (_canceled) break;
      if (tasks.length >= maxConcurrent) {
        await Future.any(tasks);
        continue;
      }
      final block = _blocks.firstWhereOrNull(
        (element) =>
            !element.downloading &&
            element.end - element.start > element.downloadedBytes,
      );
      if (block == null) {
        break;
      }
      block.downloading = true;
      late final Future<void> task;
      task = _fetchBlock(block)
          .catchError((Object error, StackTrace stackTrace) {
            if (_canceled &&
                error is DioException &&
                error.type == DioExceptionType.cancel) {
              return;
            }
            captureError(error, stackTrace);
          })
          .whenComplete(() {
            block.downloading = false;
            tasks.remove(task);
          });
      tasks.add(task);
    }
    if (!_canceled) {
      await Future.wait(tasks);
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStackTrace!);
    }
  }

  /// Guards against a server ignoring the Range header (200 + full body)
  /// or returning a partial body that does not line up with the requested
  /// file offset. Any mismatch is a terminal [DioExceptionType.badResponse]:
  /// retrying would only append the wrong bytes again. A missing
  /// Content-Range header is tolerated (some origins omit it on 206); the
  /// total-length check only applies when the header is present.
  void _validateRangeResponse(Response<dynamic> res, int requestedStart) {
    DioException badResponse(String detail) => DioException(
      requestOptions: res.requestOptions,
      response: res,
      type: DioExceptionType.badResponse,
      message: 'Invalid range response for $url: $detail',
    );
    if (res.statusCode != HttpStatus.partialContent) {
      throw badResponse('expected 206 Partial Content, got ${res.statusCode}');
    }
    final header = res.headers.value(HttpHeaders.contentRangeHeader);
    if (header == null) return;
    final match = RegExp(
      r'^bytes (\d+)-(\d+)/(\d+)$',
    ).firstMatch(header.trim());
    if (match == null) {
      // '*' total (unknown length) cannot be cross-checked; only the
      // start offset is verifiable then, so parse leniently.
      final star = RegExp(r'^bytes (\d+)-(\d+)/\*$').firstMatch(header.trim());
      if (star == null) {
        throw badResponse('unparseable Content-Range "$header"');
      }
      if (int.parse(star.group(1)!) != requestedStart) {
        throw badResponse(
          'Content-Range "$header" starts at ${star.group(1)}, expected $requestedStart',
        );
      }
      return;
    }
    if (int.parse(match.group(1)!) != requestedStart ||
        int.parse(match.group(3)!) != _fileSize) {
      throw badResponse(
        'Content-Range "$header" does not match requested start $requestedStart of $_fileSize bytes',
      );
    }
  }

  Future<void> _fetchBlock(_DownloadBlock block) async {
    final start = block.start;
    final end = block.end;

    if (start > _fileSize) {
      return;
    }

    var options = Options(
      responseType: ResponseType.stream,
      headers: {
        "Range": "bytes=${start + block.downloadedBytes}-${end - 1}",
        "Accept": "*/*",
        "Accept-Encoding": "deflate, gzip",
      },
      preserveHeaderCase: true,
    );
    var res = await _dio.get<ResponseBody>(
      url,
      options: options,
      cancelToken: _cancelToken,
    );
    if (_canceled) return;
    if (res.data == null) {
      throw Exception("Failed to block $start-$end");
    }
    _validateRangeResponse(res, start + block.downloadedBytes);

    // Chunks larger than the threshold are handed to the write queue as-is;
    // only small chunks are aggregated, so no second copy of each chunk is made.
    final builder = BytesBuilder(copy: false);
    await for (var data in res.data!.stream) {
      if (_canceled) return;
      if (data.isEmpty) continue;
      if (builder.isEmpty && data.length > 16 * 1024) {
        await _writeBlockBytes(block, data);
      } else {
        builder.add(data);
        if (builder.length > 16 * 1024) {
          await _writeBlockBytes(block, builder.takeBytes());
        }
      }
    }

    if (builder.isNotEmpty) {
      await _writeBlockBytes(block, builder.takeBytes());
    }
  }

  Future<void> _writeBlockBytes(_DownloadBlock block, Uint8List bytes) {
    if (bytes.isEmpty) {
      return Future.value();
    }
    return _enqueueWrite(() async {
      if (_canceled || _file == null) {
        return;
      }
      await _file!.setPosition(block.start + block.downloadedBytes);
      await _file!.writeFrom(bytes);
      block.downloadedBytes += bytes.length;
      _currentBytes += bytes.length;
      _bytesSinceStatusWrite += bytes.length;
      if (statusWriteInterval <= 0 ||
          _bytesSinceStatusWrite >= statusWriteInterval) {
        await _writeStatus();
      }
    });
  }

  Future<void> _enqueueWrite(Future<void> Function() write) {
    final next = _writeQueue.then((_) => write(), onError: (_) => write());
    _writeQueue = next.catchError((Object _) {});
    return next;
  }

  /// Writes progress the throttle held back. Call after the write queue has
  /// drained; safe even after cancellation because the data is already on disk.
  Future<void> _flushStatus() async {
    if (_bytesSinceStatusWrite > 0 && _file != null) {
      await _writeStatus();
    }
  }

  Future<void> stop() async {
    _canceled = true;
    _cancelActiveRequests();
    await _writeQueue.catchError((_) {});
    await _flushStatus();
    await _file?.close();
    _file = null;
  }
}

class DownloadingStatus {
  /// The current downloaded bytes
  final int downloadedBytes;

  /// The total bytes of the file
  final int totalBytes;

  /// Whether the download is finished
  final bool isFinished;

  /// The download speed in bytes per second
  final int bytesPerSecond;

  const DownloadingStatus(
    this.downloadedBytes,
    this.totalBytes,
    this.bytesPerSecond, [
    this.isFinished = false,
  ]);

  @override
  String toString() {
    return "Downloaded: $downloadedBytes/$totalBytes ${isFinished ? "Finished" : ""}";
  }
}

class _DownloadBlock {
  final int start;
  final int end;
  int downloadedBytes;
  bool downloading;

  _DownloadBlock(this.start, this.end, this.downloadedBytes, this.downloading);

  @override
  String toString() {
    return "$start-$end-$downloadedBytes";
  }

  _DownloadBlock.fromString(String str)
    : start = int.parse(str.split("-")[0]),
      end = int.parse(str.split("-")[1]),
      downloadedBytes = int.parse(str.split("-")[2]),
      downloading = false;
}
