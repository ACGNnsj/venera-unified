import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:venera_saf/venera_saf.dart';
import 'package:path/path.dart' as path;
import 'package:venera_unified/foundation/harmonyos.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/comic_source/source_data_storage.dart';
import 'package:venera_unified/features/comic_source/source_transaction_journal.dart';
import 'package:venera_unified/features/comic_collection/collection_source.dart';
import 'package:venera_unified/features/comic_collection/comic_collection_store.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/local_comics/local_related_data.dart';
import 'package:venera_unified/features/local_comics/collection_download_hooks.dart';
import 'package:venera_unified/features/sync/app_data_import_journal.dart';
import 'package:venera_unified/features/sync/data_sync_ownership.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/cache_maintenance_service.dart';
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/comic_archive_contract.dart';
import 'package:venera_unified/foundation/comic_cover.dart';
import 'package:venera_unified/foundation/js_engine.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/network/cookie_jar.dart';

import 'package:venera_unified/features/sync/legacy_auto_sync_migration.dart';

import 'core_bootstrap.dart';
import 'comic_archive_port.dart';
import 'local_related_data.dart';
import 'application_update_completion.dart';
import 'cache_settings.dart';
import 'core_infrastructure.dart';
import 'webdav_library.dart';

/// Core startup never registers window callbacks or automatic sync timers.
/// The caller owns this bootstrap instance and its data-change callback.
CoreBootstrap createCoreBootstrap({
  Future<void> Function()? environment,
  required void Function() onDataChanged,
  void Function(String phase, Object error, StackTrace stack)? onStartupFailure,
}) {
  final cleanup = <CoreStartupCleanup>[];
  final producers = <CoreStartupCleanup>[];
  SqliteDataSyncOwnership? applicationOwnership;
  var storeCleanupIndex = 0;
  var failureReported = false;
  void reportFailure(String phase, Object error, StackTrace stack) {
    if (failureReported) return;
    failureReported = true;
    Log.error('Startup', '$phase failed: $error', stack);
    onStartupFailure?.call(phase, error, stack);
  }

  void registerProducer(String name, FutureOr<void> Function() close) {
    Future<void>? closing;
    final resource = (
      name: name,
      close: () => closing ??= Future<void>.sync(close),
    );
    cleanup.add(resource);
    producers.add(resource);
  }

  return CoreBootstrap(
    failureCleanup: cleanup,
    onStartupFailure: reportFailure,
    releaseOwnership: () => applicationOwnership?.release(),
    shutdownPreparation: () async {
      // A failed producer can still retain native resources. Keep its stores
      // and the remaining runtime dependencies available for diagnostics.
      for (final producer in producers.reversed) {
        try {
          await producer.close();
        } catch (error, stack) {
          throw CoreShutdownFailure([
            (store: producer.name, error: error, stack: stack),
          ]);
        }
      }
    },
    environment: environment ?? App.init,
    settings: () async {
      // One core owns this directory, including its isolates and accepted
      // descendants, until stores close. In-process snapshots still use
      // AppDataOperations; the lease also excludes other headless/UI processes.
      final ownershipForApplication = applicationOwnership =
          SqliteDataSyncOwnership.applicationData(() => App.dataPath);
      ownershipForApplication.acquire();
      final logDirectory = App.isAndroid
          ? (App.externalStoragePath ?? App.dataPath)
          : App.dataPath;
      final closeLogs = await Log.startFileSession(
        File(path.join(logDirectory, 'logs.txt')),
      );
      cleanup.add((name: 'logs', close: closeLogs));
      // Import recovery precedes settings fallback and every database opener.
      // No live application resource may observe a partly replaced snapshot.
      final ownership = SqliteDataSyncOwnership(() => App.dataPath);
      AppDataImportJournal? imports;
      final recoveryCleanup = (
        name: 'startup sync recovery',
        close: () {
          imports?.close();
          ownership.release();
        },
      );
      cleanup.add(recoveryCleanup);
      try {
        ownership.acquire();
        imports = AppDataImportJournal.open(App.dataPath);
        await imports.recoverPending();
        imports.close();
        await SourceTransactionJournal.recover(App.dataPath);
        await const SourceDataStorage().recover(App.dataPath);
        await appdata.init();
        await initializeApplicationUpdateBaseline();
      } finally {
        recoveryCleanup.close();
        cleanup.remove(recoveryCleanup);
      }
    },
    infrastructure: () async {
      // Restore external-library grants before sources and stores touch them.
      // An unavailable provider is reported without discarding its bookmark.
      if (App.isIOS || App.isMacOS) {
        final failures = await const MethodChannel(
          'venera/method_channel',
        ).invokeMapMethod<String, String>('restoreDirectoryAccess');
        for (final failure in (failures ?? const <String, String>{}).entries) {
          Log.error(
            'Directory access',
            '${failure.key}: ${failure.value}. Select the directory again to renew access.',
          );
        }
      }
      final previousCookies = SingleInstanceCookieJar.instance;
      await initializeCoreInfrastructure(
        directory: App.dataPath,
        services: [
          HarmonyOS.initializeHttp,
          if (!App.isHarmonyOS)
            () => _optional('SAF worker', () => SAFTaskWorker().init()),
          () => _optional('App translations', AppTranslation.init),
          () => _optional('Tag translations', TagsTranslation.readData),
          OpenCC.init,
        ],
      );
      final cookies = SingleInstanceCookieJar.instance;
      if (cookies != null && !identical(previousCookies, cookies)) {
        cleanup.add((
          name: 'cookies',
          close: () {
            cookies.dispose();
            // Data import replaces this application's connection. The core
            // owns its replacement too, but never a different database.
            final replacement = SingleInstanceCookieJar.instance;
            if (replacement != null &&
                path.equals(replacement.path, cookies.path)) {
              replacement.dispose();
            }
          },
        ));
      }
    },
    sources: () async {
      storeCleanupIndex = cleanup.length;
      cleanup.add((
        name: 'source bindings',
        close: () {
          configureComicSourceDataSavedHandler(null);
          configureRuntimeComicSourcesProvider(null);
          configureCollectionDownloadHooks(null);
        },
      ));
      configureComicTypeSourceKeyResolver();
      configureComicSourceDataSavedHandler(() async => onDataChanged());
      final library = webDavLibrary;
      registerProducer('WebDAV library', library.source.closeAndWait);
      configureRuntimeComicSourcesProvider(() {
        final sources = <ComicSource>[
          if (library.settings.read().connection.isValid)
            library.source.create(),
          for (final collection in ComicCollectionStore.all())
            buildComicCollectionSource(collection),
        ];
        return sources;
      });
      registerCollectionDownloadHooks();
      final engine = JsEngine();
      registerProducer('JS engine', engine.closeAndWait);
      await engine.init();
      final sources = ComicSourceManager();
      registerProducer('comic sources', sources.closeAndWait);
      await sources.init();
    },
    stores: () async {
      final history = HistoryManager();
      final favorites = LocalFavoritesManager();
      final local = LocalManager();
      configureLocalComicRelatedData(
        createManagedLocalComicRelatedData(
          favorites: favorites,
          history: history,
        ),
      );
      cleanup.add((
        name: 'local related data',
        close: () async => configureLocalComicRelatedData(null),
      ));
      final previousArchivePort = configuredComicArchivePort;
      final archivePort = createManagedComicArchivePort();
      configureComicArchivePort(archivePort);
      cleanup.add((
        name: 'comic archive port',
        close: () async {
          // Restore only the port this core displaced. A rejected contender
          // core that installed its own port and then failed must hand the
          // live core's port back instead of wiping it globally.
          if (identical(configuredComicArchivePort, archivePort)) {
            configureComicArchivePort(previousArchivePort);
          }
        },
      ));
      final stores = <CoreStoreStartup>[
        (
          name: 'history',
          initialize: history.init,
          close: () async {
            try {
              if (history.hasPendingWrites) await history.waitForAsyncWrites();
            } finally {
              history.close();
            }
          },
        ),
        (
          name: 'favorites',
          initialize: favorites.init,
          close: favorites.closeAndWait,
        ),
        (name: 'local', initialize: local.init, close: local.dispose),
      ];
      await initializeCoreStores(
        stores,
        onFailure: (error, stack) => reportFailure('stores', error, stack),
      );
      // The group handles its own failed attempt; retain only successful stores
      // for a failure in a later startup phase.
      cleanup.insertAll(
        storeCleanupIndex,
        stores.map((store) => (name: store.name, close: store.close)),
      );
    },
    finish: () async {
      await _checkOldConfigs();
      final cache = CacheManager();
      registerProducer('cache', cache.dispose);
      final covers = ComicCoverManager(
        cache: cache,
        loadMetadata: (identity, scope) async {
          final source = ComicSource.find(identity.sourceKey);
          final load = source?.loadComicInfo;
          if (load == null) return null;
          final response = await load(identity.id);
          scope.check();
          if (response.error) return null;
          final cover = response.data.cover;
          if (cover.isEmpty) return null;
          return ComicCoverMetadata(url: cover);
        },
      );
      ComicCoverManager.instance = covers;
      registerProducer('comic covers', covers.dispose);
      final cacheSettings = CacheSettingsBinding(appdata.settings, cache);
      registerProducer('cache settings', cacheSettings.dispose);
      final cacheMaintenance = CacheMaintenanceService.forCache(
        settings: appdata.settings,
        cache: cache,
      );
      cacheMaintenance.start();
      registerProducer('cache maintenance', cacheMaintenance.stop);
      // The cache owns and drains this scan; UI startup need not await it.
      unawaited(cache.start());
    },
  );
}

Future<void> _optional(
  String service,
  Future<void> Function() initialize,
) async {
  try {
    await initialize();
  } catch (error, stack) {
    Log.error('init', '$service unavailable: $error', stack);
  }
}

Future<void> _checkOldConfigs() async {
  if (appdata.settings['searchSources'] == null) {
    appdata.settings['searchSources'] = ComicSource.all()
        .where((e) => e.searchPageData != null)
        .map((e) => e.key)
        .toList();
  }

  await migrateLegacyAutoSync(
    implicitData: appdata.implicitData,
    webdav: appdata.settings['webdav'],
    persist: appdata.writeImplicitData,
  );
}
