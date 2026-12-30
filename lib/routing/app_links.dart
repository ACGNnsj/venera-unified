import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:venera_unified/foundation/event_subscription.dart';
import 'package:venera_unified/foundation/application_update_completion.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:app_links/app_links.dart';
import 'package:venera_unified/routing/app_link_uri.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/comic_details/comic_details.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';
import 'package:venera_unified/features/search/search.dart';
import 'package:venera_unified/routing/pending_app_links.dart';
import 'package:venera_unified/routing/reading_widget_route.dart';

EventSubscription<Uri> createAppLinkSubscription() => EventSubscription(
  events: AppLinks().uriLinkStream,
  handle: (uri, isActive) async {
    await handleAppLink(uri, isActive: isActive);
  },
  onError: (error, stack) => Log.error('App links', error, stack),
);

/// The top-most route of a navigator, without changing the stack.
Route<dynamic>? _currentTopRoute(NavigatorState navigator) {
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}

/// Lets the visible reader finish saving before a new page takes its place.
///
/// Pages stacked over the reader are closed first, because the reader only
/// exits while it is the current route. A reader that refuses to leave (failed
/// save) keeps the route active, so the link stays unopened instead of
/// covering the reader.
Future<bool> _dismissReader({bool Function()? isActive}) async {
  final rootNavigator = appNavigation.rootNavigatorKey.currentState;
  if (rootNavigator == null || !rootNavigator.mounted) return true;
  Route<dynamic>? previous;
  while (rootNavigator.mounted && rootNavigator.canPop()) {
    final route = _currentTopRoute(rootNavigator);
    if (route == null) return true;
    if (identical(route, previous)) {
      return false;
    }
    previous = route;
    if (route.settings.name == applicationUpdateCompletionRouteName) {
      // An incoming comic link temporarily retires the notice; it is not an
      // explicit acknowledgment. The notice can return on the main page.
      rootNavigator.removeRoute(route, false);
      continue;
    }
    final readerExit = ReaderExitGuard.requestRouteExit(route);
    if (readerExit != null) {
      await readerExit;
      if (isActive?.call() == false) return false;
      return !route.isActive;
    }
    if (route.isFirst) {
      return true;
    }
    if (!ReaderExitGuard.hasActiveReader(rootNavigator)) {
      return true;
    }
    final popped = await rootNavigator.maybePop();
    if (!popped) return false;
    await route.popped;
  }
  return true;
}

/// Opens above a visible root page, or inside the main navigator.
BuildContext? _comicTargetContext() {
  final root = appNavigation.rootNavigatorKey;
  if (root.currentState?.canPop() == true) return root.currentContext;
  return appNavigation.mainNavigatorKey?.currentContext;
}

/// Opens a linked page once the reader has left and the app is unlocked.
Future<bool> _openLinkedPage({
  required Widget Function() buildPage,
  required BuildContext? Function() target,
  bool Function()? isActive,
}) async {
  if (!appNavigation.isReadyForNavigation) return false;
  if (!await _dismissReader(isActive: isActive)) return false;
  if (isActive?.call() == false) return false;
  final context = target();
  if (context == null || !context.mounted) return false;
  context.to(buildPage);
  return true;
}

/// Cold-start / unlock readiness gates (ported from prime `handleLinks`).
///
/// The `app_links` stream also delivers the initial Android intent, so links
/// are queued in [_pending] until sources, navigation, navigator mount and
/// the auth-page unlock all report ready, then drained in order.
// Cold-start source gate. Non-null only while the sources are still loading.
//
// A module-level future that is already complete must never be awaited from
// another zone: its continuation is scheduled in the zone that created it, so
// the await would never resume there.
Future<void>? _sourcesReady;
bool _sourcesInitialized = false;
bool _navigationReady = false;
bool _navigatorMounted = false;
bool _unlocked = true;
final _pending = PendingAppLinks((uri) async {
  await handleAppLink(uri);
}, (error, stack) => Log.error('App links', error, stack));

void setAppLinkNavigationReady(bool ready) {
  _navigationReady = ready;
  _updateReadiness();
}

void setAppLinkNavigatorMounted(bool mounted) {
  _navigatorMounted = mounted;
  _updateReadiness();
}

/// Auth-page unlock gate (unified-specific; prime has no lock screen).
/// Call with true on successful auth; defaults to true when no lock is set.
void setAppLinkUnlocked(bool unlocked) {
  _unlocked = unlocked;
  _updateReadiness();
}

void _updateReadiness() => _pending.setReady(
  _navigationReady && _navigatorMounted && _sourcesInitialized && _unlocked,
);

/// Start the cold-start chain: subscribe once, queue intents, and consume the
/// initial URI delivered via `getInitialUri` (missed when the app was killed).
void handleLinks(Future<void> sourcesReady, {Future<void>? unlocked}) {
  _sourcesReady = sourcesReady;
  _sourcesInitialized = false;
  _unlocked = unlocked == null;
  _pending.setReady(false);
  if (unlocked != null) {
    unawaited(
      unlocked.then(
        (_) {
          setAppLinkUnlocked(true);
        },
        onError: (Object error, StackTrace stack) {
          Log.error('App links unlock', error, stack);
        },
      ),
    );
  }
  _subscription ??= AppLinks().uriLinkStream.listen(
    _pending.add,
    onError: (Object error, StackTrace stack) =>
        Log.error('App links', error, stack),
  );
  unawaited(_consumeInitialUri());
  unawaited(
    sourcesReady.then(
      (_) {
        _sourcesReady = null;
        _sourcesInitialized = true;
        _updateReadiness();
      },
      onError: (Object error, StackTrace stack) {
        Log.error('App links source initialization', error, stack);
      },
    ),
  );
}

StreamSubscription<Uri>? _subscription;

Future<void> _consumeInitialUri() async {
  try {
    // Installed app_links 7.2.2 names it getInitialLink (prime's plugin
    // revision called it getInitialUri); the pending queue covers the rest.
    final uri = await AppLinks().getInitialLink();
    if (uri != null) _pending.add(uri);
  } catch (error, stack) {
    Log.error('App links initial URI', error, stack);
  }
}

Future<bool> handleAppLink(
  Uri uri, {
  bool Function()? isActive,
  Widget Function(String id, String sourceKey)? comicPageBuilder,
}) async {
  if (isActive?.call() == false || !await _waitForLinkSources()) {
    return false;
  }
  if (isActive?.call() == false) return false;
  if (uri.scheme == appLinkScheme) {
    return _handleAppLinkScheme(uri, isActive, comicPageBuilder);
  }
  final comic = _matchWebComic(uri);
  if (comic == null) return false;
  return _openWebComic(comic, isActive, comicPageBuilder);
}

Future<bool> _waitForLinkSources() async {
  final ready = _sourcesReady;
  if (ready == null) return true;
  try {
    await ready;
    return true;
  } catch (error, stack) {
    Log.error('App links source initialization', error, stack);
    return false;
  }
}

({ComicSource source, String id, int? page})? _matchWebComic(Uri uri) {
  if ((uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final target = comicLinkTarget(uri);
  for (final source in ComicSource.all()) {
    final handler = source.linkHandler;
    if (handler == null ||
        !handler.domains.any(
          (domain) => domain.toLowerCase() == uri.host.toLowerCase(),
        )) {
      continue;
    }
    try {
      final id = handler.linkToId(target.uri.toString());
      if (id != null && id.trim().isNotEmpty) {
        return (source: source, id: id, page: target.page);
      }
    } catch (error, stack) {
      Log.error('App links (${source.key})', error, stack);
    }
  }
  return null;
}

Future<bool> _openWebComic(
  ({ComicSource source, String id, int? page}) comic,
  bool Function()? isActive,
  Widget Function(String id, String sourceKey)? comicPageBuilder,
) async {
  Future<bool> open() => _openLinkedPage(
    isActive: isActive,
    target: _comicTargetContext,
    buildPage: () =>
        comicPageBuilder?.call(comic.id, comic.source.key) ??
        ComicPage(
          id: comic.id,
          sourceKey: comic.source.key,
          initialPage: comic.page,
        ),
  );
  if (!appNavigation.isReadyForNavigation) {
    appNavigation.deferUntilReady(
      () async {
        await open();
      },
      isActive: isActive,
      onError: (error, stack) => Log.error('App links', error, stack),
    );
    return true;
  }
  appNavigation.clearPendingNavigation();
  return open();
}

/// Synchronous match for WebView navigation delegates. Opens a matched link
/// after startup without calling the extension handler a second time.
bool tryHandleComicLink(Uri uri) {
  final comic = _matchWebComic(uri);
  if (comic == null) return false;
  unawaited(
    _waitForLinkSources().then<void>((ready) async {
      if (ready && ComicSource.all().contains(comic.source)) {
        await _openWebComic(comic, null, null);
      }
    }),
  );
  return true;
}

/// Custom `venera-unified://` branch. Returns true only when consumed.
///
/// A link whose source is not installed degrades to an aggregated search
/// on the link title (when present), mirroring venera upstream. No toast is
/// shown for the missing source: translations are frozen, so there is no
/// localized string to show.
Future<bool> _handleAppLinkScheme(
  Uri uri,
  bool Function()? isActive,
  Widget Function(String id, String sourceKey)? comicPageBuilder,
) async {
  if (uri.scheme != appLinkScheme) return false;
  if (await handleReadingWidgetLink(
    uri,
    isActive: isActive,
    dismissReader: _dismissReader,
  )) {
    return true;
  }
  final comic = parseComicFromUri(uri);
  if (comic == null) return false;
  final source = ComicSource.find(comic.sourceKey);
  if (source != null) {
    return _openWebComic(
      (source: source, id: comic.id, page: null),
      isActive,
      comicPageBuilder,
    );
  }
  if (comic.title != null && comic.title!.isNotEmpty) {
    return _openSharedSearch(comic.title!, isActive);
  }
  return true;
}

/// Opens an aggregated search for a link whose source is not installed.
Future<bool> _openSharedSearch(String title, bool Function()? isActive) async {
  Future<bool> open() => _openLinkedPage(
    isActive: isActive,
    target: () => appNavigation.mainNavigatorKey?.currentContext,
    buildPage: () => AggregatedSearchPage(keyword: title),
  );
  if (!appNavigation.isReadyForNavigation) {
    appNavigation.deferUntilReady(
      () async {
        await open();
      },
      isActive: isActive,
      onError: (error, stack) => Log.error('App links', error, stack),
    );
    return true;
  }
  appNavigation.clearPendingNavigation();
  return open();
}
