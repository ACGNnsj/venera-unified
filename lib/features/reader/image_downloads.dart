import 'dart:async';

import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/network/image_http_client.dart';
import 'package:venera_unified/network/image_loading_config.dart';
import 'package:venera_unified/network/image_stream.dart';
import 'package:venera_unified/network/images.dart';
import 'package:venera_unified/network/request_scope.dart';

import 'package:venera_unified/foundation/image_work.dart';

/// A view owns its subscriptions; the reading session owns their actual finish.
class ReaderImageDownloads {
  ReaderImageDownloads({
    required ImageWork work,
    Stream<ImageDownloadProgress> Function(String, String?, String, String)?
    loader,
  }) : _work = work,
       _loader = loader ?? ImageDownloader.loadComicImage;

  final ImageWork _work;
  final Stream<ImageDownloadProgress> Function(String, String?, String, String)
  _loader;
  final _pending =
      <
        (String, String?, String, String),
        ({
          ImageWorkTask task,
          RequestScope scope,
          void Function(bool success)? onDone,
        })
      >{};
  Future<void>? _disposal;

  /// Whether the image is now scheduled, already pending, or needs no
  /// download. False means admission was refused (for example during an
  /// [ImageWork] hold); callers must not mark the image as prefetched and
  /// may retry once admission resumes. When a download is scheduled,
  /// [onDone] receives its final outcome; a refused or already-pending
  /// request never invokes it.
  bool preload(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid, {
    void Function(bool success)? onDone,
  }) {
    if (imageKey.startsWith('file://')) return true;
    if (_disposal != null) return false;
    final key = (imageKey, sourceKey, cid, eid);
    if (_pending.containsKey(key)) return true;
    final scope = RequestScope();
    final task = _work.start(onCancel: scope.cancel);
    if (task == null) {
      scope.dispose();
      return false;
    }
    final download = (task: task, scope: scope, onDone: onDone);
    _pending[key] = download;
    unawaited(_download(key, download));
    return true;
  }

  Future<void> _download(
    (String, String?, String, String) key,
    ({
      ImageWorkTask task,
      RequestScope scope,
      void Function(bool success)? onDone,
    })
    download,
  ) async {
    var success = false;
    try {
      download.task.check();
      final stream = _loader(key.$1, key.$2, key.$3, key.$4);
      download.task.check();
      await readImageStream(
        stream,
        cancelSignal: download.scope.whenCancelled,
        checkStop: download.scope.check,
      );
      success = true;
    } on RequestCancelled {
      // Only this view's subscription is released on cancellation.
    } on ImageWorkTaskCancelled {
      // Admission can be cancelled reentrantly by an injected loader.
    } catch (error, stack) {
      if (download.task.isCancelled ||
          error is ImageStreamCleanupFailure ||
          error is ImageHttpCleanupFailure ||
          error is ImageLoadingConfigFailure ||
          error is ImageLoadingConfigCleanupFailure) {
        download.task.recordFailure(error, stack);
      } else {
        Log.error('Reader preload', error, stack);
      }
    } finally {
      download.scope.dispose();
      _pending.remove(key);
      download.task.finish();
      final onDone = download.onDone;
      if (onDone != null) {
        // Run after preload() has returned so a synchronous failure cannot
        // clear the mark before the caller records the scheduled state.
        scheduleMicrotask(() => onDone(success));
      }
    }
  }

  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    final pending = _pending.values.toList();
    final completion = Completer<void>();
    _disposal = completion.future;
    for (final download in pending) {
      download.task.cancel();
    }
    completion.complete(
      Future.wait(pending.map((e) => e.task.done)).then((_) {}),
    );
    return completion.future;
  }
}
