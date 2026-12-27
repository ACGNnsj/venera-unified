---
files:
  - "lib/features/local_comics/images_download_task*.dart"
  - "lib/features/local_comics/archive_download_task.dart"
  - "lib/features/local_comics/download_queue.dart"
  - "lib/features/reader/auto_reading.dart"
  - "lib/features/reader/pre_translation_tasks*.dart"
  - "lib/features/reader/status_polling.dart"
  - "lib/features/sync/data_sync_controller*.dart"
---

# 异步任务状态机在 await 之后必须重新检查取消与代次

下载任务、预翻译任务、自动阅读和数据同步控制器都是可暂停、取消、重新开始的状态机。任何 `await`（包括等待下载槽位、超分、图片校验、章节解析、远端 I/O）期间，用户或监听器都可能调用 `pause()`、`cancel()`、`stop()`、`resume()`，或产生新的本地修改。等待结束后，原来的运行可能已被取消或被新一轮运行取代。

## 要求

在这些文件中，每个 `await`（以及会同步回调外部代码的调用，如 `_notify()`、`canAdvance()`、`advance()`、`_onChanged?.call()`）之后，只要接下来会产生副作用，就必须先重新检查该状态机自己的令牌，失效时直接返回或抛出取消：

- `ImagesDownloadTask`：`_isCurrentRun(generation)`；页面下载器：`isCancelled`。
- 预翻译：`_canceledIds.contains(task.id)` 以及 `chapter.canceled`，两者都要检查。
- `AutoReadingController._tick()`：`!isActive || _pauses.isNotEmpty`。
- `DataSyncController`：在 `await` 之前捕获 `_changeGeneration`，之后与当前值比较；不相等时不能用旧结果覆盖 `pending` 等状态，也要重新确认 `_disposed`、配置是否变化等条件。

“副作用”包括：写入文件（页面、封面）、修改 `comic`、`_activeChapters`、`_resumeFuture` 等字段、设置状态（`_setStatus`、`_isRunning`、`pending`）、调用 `notifyListeners()`，以及安排下一次任务或重试。

同时满足：

- 在 `await` 之前捕获之后要用的可变字段（例如先 `final outputPath = path;` 再超分），不要在等待之后重新读取可能已被换掉的字段。
- 排队等待的任务（例如在 `_downloadTaskSlots.withPermit` 里）在真正开始时也要先检查令牌，避免已暂停的任务在拿到槽位后启动。
- 取消路径要让 `finally`、`drain()`、`_pendingStop` 等清理照常完成；回调抛出的同步异常不能跳过清理。
- 新增或修改这类检查时，应有回归测试在等待中途取消，并断言没有写文件、没有修改状态。

## 为什么重要

缺少检查时，已取消的下载仍会把页面或封面写进被删除或被替换的目录；暂停的任务会在槽位释放后自行启动或卡在 `_isRunning == true`；自动阅读会把刚被暂停的状态改回 `running`；同步会用过期的“无变化”结果清掉并发的本地修改，导致数据不上传。这类竞争依赖时序，测试通常不稳定复现，合入后很难发现。#148、#149、#150 都是在修这一类问题。

## 示例

错误：超分期间任务被取消，等待结束后仍然写文件，并重新读取可能已变化的 `path`。

```dart
var coverBytes = await upscaleIfEnabled(data, cacheKey: 'dl:$comicId:cover');
var file = File(FilePath.join(path!, "cover${detectFileType(coverBytes).ext}"));
file.writeAsBytesSync(coverBytes);
```

正确：等待前捕获路径，等待后先检查当前运行。

```dart
final outputPath = path;
if (outputPath == null) return null;
var coverBytes = await upscaleIfEnabled(data, cacheKey: 'dl:$comicId:cover');
if (!_isCurrentRun(generation)) return null;
var file = File(FilePath.join(outputPath, "cover${detectFileType(coverBytes).ext}"));
file.writeAsBytesSync(coverBytes);
```

错误：同步检查期间出现新的本地修改，旧结果把 `pending` 清掉。

```dart
final state = await _content!.inspect(values, config.excludedFields);
_syncPreferences.pending = state == DataSyncContentState.changed;
```

正确：

```dart
final generation = _changeGeneration;
final state = await _content!.inspect(values, config.excludedFields);
if (_disposed || !_started) return;
_syncPreferences.pending =
    state == DataSyncContentState.changed || _changeGeneration != generation;
```
