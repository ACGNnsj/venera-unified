import 'package:venera_unified/foundation/comic_open_settings.dart';
import 'package:venera_unified/foundation/history_contract.dart';
import 'package:venera_unified/foundation/history_store_scope.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/components/file_save_task.dart';

import 'favorite_models.dart';
import 'favorite_folder.dart';
import 'favorite_folder_path.dart';
import 'folder_move_dialog.dart';
import 'folder_order_dialog.dart';

import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/services.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/flyout.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/components/window_selection_task.dart';
import 'package:venera_unified/routing/comic_collection_actions.dart';
import 'package:venera_unified/routing/comic_navigation.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart'
    hide openComicPage;
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/features/favorites/favorite_actions.dart';
import 'package:venera_unified/features/favorites/favorites_display.dart';
import 'package:venera_unified/features/favorites/favorites_constants.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/favorites/comic_reorder_page.dart';
import 'package:venera_unified/features/favorites/folder_rename_dialog.dart';
import 'package:venera_unified/features/favorites/favorite_confirmation_dialog.dart';
import 'package:venera_unified/features/favorites/favorite_transfer_dialog.dart';
import 'package:venera_unified/features/favorites/favorite_metadata_dialog.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';
import 'package:venera_unified/foundation/appdata.dart';

import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/layout_policy.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

part 'local_favorites_page_state.dart';
part 'local_favorites_page_build.dart';
part 'local_favorites_page_slivers.dart';
part 'local_favorites_page_widgets.dart';

/// If the number of comics in a folder exceeds this limit, it will be
/// fetched asynchronously.
const _asyncDataFetchLimit = 500;

class LocalFavoritesPage extends StatefulWidget {
  const LocalFavoritesPage({
    required this.folder,
    required this.showFolders,
    required this.onFolderSelected,
    required this.updateFolderList,
    this.importFolder = importNetworkFolder,
    this.downloadToLocal,
    super.key,
  });

  final String folder;
  final VoidCallback showFolders;
  final void Function(bool isNetwork, String? folder) onFolderSelected;
  final VoidCallback updateFolderList;
  final Future<void> Function(
    BuildContext context,
    String source,
    int pages,
    String folder,
    String remoteFolder,
  )
  importFolder;

  /// Downloads a favorite into the local library. Supplied by the app shell
  /// composition; null hides the download actions.
  final bool Function(FavoriteItem)? downloadToLocal;

  @override
  State<LocalFavoritesPage> createState() => _LocalFavoritesPageState();
}

class _LocalFavoritesPageState extends State<LocalFavoritesPage> {
  void _setState(VoidCallback fn) => setState(fn);

  late List<FavoriteItem> comics;

  String? networkSource;
  String? networkFolder;

  Map<Comic, bool> selectedComics = {};

  String keyword = "";
  bool searchHasUpper = false;
  final _searchController = TextEditingController();

  bool searchMode = false;

  bool multiSelectMode = false;

  Comic? _rangeStart;
  bool _pickingRangeEnd = false;

  void _resetRange() {
    _rangeStart = null;
    _pickingRangeEnd = false;
  }

  void _selectComic(FavoriteItem comic, {bool extend = false}) {
    if (!_canReadObservedFolder || isLoading || _isFiltering || _hasListError) {
      return;
    }
    final visible = _visibleComics;
    final index = visible.indexOf(comic);
    if (index < 0) return;
    final extendSelection =
        extend || _pickingRangeEnd || HardwareKeyboard.instance.isShiftPressed;
    final start = extendSelection && _rangeStart != null
        ? visible.indexWhere((item) => item == _rangeStart)
        : -1;
    setState(() {
      if (start >= 0) {
        final first = start < index ? start : index;
        final last = start > index ? start : index;
        for (var i = first; i <= last; i++) {
          selectedComics[visible[i]] = true;
        }
      } else if (selectedComics.remove(comic) == null) {
        selectedComics[comic] = true;
      }
      multiSelectMode = selectedComics.isNotEmpty;
      if (selectedComics.containsKey(comic)) {
        _rangeStart = comic;
      } else if (_rangeStart == comic) {
        _rangeStart = selectedComics.keys.lastOrNull;
      }
      _pickingRangeEnd = false;
    });
  }

  late final FavoriteStoreBinding _store;

  late final LocalFavoritesManager _observedManager;
  late final int _observedGeneration;
  late final String _observedDataPath;
  WindowSelectionTask? _queryOwner;
  final _metadataTasks = <WindowSelectionTask>{};

  bool isLoading = false;
  int _queryGeneration = 0;
  int _filterRequest = 0;
  bool _leavingMissingFolder = false;
  // Rename/delete from this page publish the replacement selection themselves;
  // the missing-folder fallback must not publish a second time.
  bool _pagePublishedSelection = false;
  // Rename/delete run on behalf of this page: while their dialog is still up the
  // old folder name is already gone, and the fallback must not publish null.
  int _ownFolderMutations = 0;
  ModalRoute<dynamic>? _updateFlyoutRoute;
  Object? _loadError;
  bool _comicsDirty = true;
  List<FavoriteItem>? _pendingComics;
  bool _tickerEnabled = true;
  final _parentRoutes = <ModalRoute<dynamic>>[];
  bool _parentWasCovered = false;
  FocusScopeNode? _routeFocus;
  bool _routeHadFocus = false;

  late String readFilterSelect;

  HistoryCompletionStore? _history;
  Set<(String, int)>? _completed;
  List<FavoriteItem>? _completionInput;
  int _readingGeneration = 0;
  bool _readingLoading = false;
  Object? _readingError;
  List<FavoriteItem>? _displayedCache;
  List<FavoriteItem>? _allowedCache;
  List<FavoriteItem>? _allowedInput;
  List<FavoriteItem>? _visibleCache;
  List<FavoriteItem>? _visibleInput;
  List<FavoriteItem>? _gridInput;
  List<FavoriteItem>? _gridVisibleInput;
  Map<Comic, bool>? _gridSelection;
  String? _gridFolder;
  bool? _gridCanUse;
  Widget? _comicGrid;
  late var _keywordFilter = KeywordFilter.fromSettings(appdata.settings);
  late bool _filterPersonalLists = comicKeywordFilteringEnabled(
    appdata.settings,
    ComicKeywordScope.personal,
  );
  late var _blockDisplayMode = appdata.settings['comicDisplayMode'];
  var _contentMaskStrength =
      appdata.settings[AppPreferences.contentMaskStrength.key];
  var _sourceContentLevels = _snapshotSourceLevels();
  final _blockedCache = Map<FavoriteItem, bool>.identity();

  static Map<Object?, Object?> _snapshotSourceLevels() {
    final raw = appdata.settings[AppPreferences.sourceContentLevels.key];
    return raw is Map ? Map<Object?, Object?>.from(raw) : const {};
  }

  var searchResults = <FavoriteItem>[];

  @override
  void initState() {
    super.initState();
    _store = FavoritesScope.capture(context);
    _observedManager = _store.manager;
    _observedGeneration = _observedManager.connectionGeneration;
    _observedDataPath = App.dataPath;
    readFilterSelect =
        appdata.implicitData["local_favorites_read_filter"] ??
        readFilterList[0];
    if (!isAllFolder) {
      var (a, b) = _observedManager.findLinked(widget.folder);
      networkSource = a;
      networkFolder = b;
    } else {
      networkSource = null;
      networkFolder = null;
    }
    comics = [];
    _keywordFilter = KeywordFilter.fromSettings(appdata.settings);
    _observedManager.addListener(updateComics);
    appdata.settings.addListener(_onSettingsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    final routeFocus = FocusScope.of(context, createDependency: false);
    if (!identical(routeFocus, _routeFocus)) {
      _routeFocus?.removeListener(_onRouteFocusChanged);
      _routeFocus = routeFocus;
      _routeHadFocus = routeFocus.hasFocus;
      routeFocus.addListener(_onRouteFocusChanged);
    }
    final parents = <ModalRoute<dynamic>>[];
    var route = ModalRoute.of(context);
    while (route != null && !parents.contains(route)) {
      parents.add(route);
      final navigatorContext = route.navigator?.context;
      route = navigatorContext == null ? null : ModalRoute.of(navigatorContext);
    }
    if (!listEquals(parents, _parentRoutes)) {
      for (final parent in _parentRoutes.skip(1)) {
        parent.secondaryAnimation?.removeStatusListener(_onParentTransition);
      }
      _parentRoutes
        ..clear()
        ..addAll(parents);
      _parentWasCovered = _parentRoutes
          .skip(1)
          .any((parent) => !parent.isCurrent);
      for (final parent in _parentRoutes.skip(1)) {
        parent.secondaryAnimation?.addStatusListener(_onParentTransition);
      }
    }
    final history = context
        .dependOnInheritedWidgetOfExactType<HistoryStoreScope>()
        ?.store;
    if (!identical(history, _history)) {
      _history?.removeListener(_onHistoryChanged);
      _history = history?..addListener(_onHistoryChanged);
      _invalidateCompletion();
      _invalidateDisplay();
    }
    if (_queryOwner != null) {
      _resumeVisibleWork();
      return;
    }
    _queryOwner = WindowSelectionTask(context);
    final cached = _store.cachedFolder(widget.folder, _observedDataPath);
    if (cached == null || !_canReadObservedFolder) {
      updateComics();
    } else {
      _comicsDirty = false;
      _replaceComics(cached);
    }
  }

  void _onParentTransition(AnimationStatus status) {
    _resumeAfterCover();
  }

  void _onRouteFocusChanged() {
    final hasFocus = _routeFocus?.hasFocus == true;
    if (hasFocus == _routeHadFocus) return;
    _routeHadFocus = hasFocus;
    // Root popups need not drive the parent route's secondary animation.
    _resumeAfterCover();
  }

  void _resumeAfterCover() {
    if (_parentRoutes.any((parent) => !parent.isCurrent)) {
      _parentWasCovered = true;
      return;
    }
    if (!_parentWasCovered) return;
    _parentWasCovered = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canReadObservedFolder) return;
      if (!_canRefresh) {
        _parentWasCovered = true;
        return;
      }
      setState(() {
        _comicGrid = null;
        _resumeVisibleWork();
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _retireUpdateFlyout() {
    final route = _updateFlyoutRoute;
    _updateFlyoutRoute = null;
    scheduleMicrotask(() {
      final navigator = route?.navigator;
      if (navigator?.mounted == true && route!.isActive) {
        navigator!.removeRoute(route);
      }
    });
  }

  @override
  void didUpdateWidget(LocalFavoritesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folder != widget.folder) {
      _pagePublishedSelection = false;
      _cancelMetadataUpdates();
      _filterRequest++;
      selectedComics.clear();
      _resetRange();
      multiSelectMode = false;
      searchMode = false;
      keyword = '';
      _searchController.clear();
      final linked = isAllFolder || !_canReadObservedFolder
          ? (null, null)
          : _observedManager.findLinked(widget.folder);
      networkSource = linked.$1;
      networkFolder = linked.$2;
      // A replacement folder is an explicit widget input, not a background
      // notification. Never retain the previous folder under its new label.
      comics = [];
      searchResults = [];
      _invalidateCompletion();
      _invalidateDisplay();
      updateComics(force: true);
    }
    if (oldWidget.folder != widget.folder ||
        oldWidget.importFolder != widget.importFolder) {
      _retireUpdateFlyout();
    }
  }

  @override
  void dispose() {
    _cancelMetadataUpdates();
    _retireUpdateFlyout();
    _observedManager.removeListener(updateComics);
    _history?.removeListener(_onHistoryChanged);
    appdata.settings.removeListener(_onSettingsChanged);
    _routeFocus?.removeListener(_onRouteFocusChanged);
    for (final parent in _parentRoutes.skip(1)) {
      parent.secondaryAnimation?.removeStatusListener(_onParentTransition);
    }
    _searchController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void selectAll() {
    if (!_canReadObservedFolder || isLoading || _isFiltering || _hasListError) {
      return;
    }
    setState(() {
      selectedComics = {for (final comic in _visibleComics) comic: true};
      _pickingRangeEnd = false;
      _rangeStart = selectedComics.keys.lastOrNull;
    });
  }

  void _onSettingsChanged() {
    final filter = KeywordFilter.fromSettings(appdata.settings);
    final displayMode = appdata.settings['comicDisplayMode'];
    final filterPersonalLists = comicKeywordFilteringEnabled(
      appdata.settings,
      ComicKeywordScope.personal,
    );
    final contentMaskStrength =
        appdata.settings[AppPreferences.contentMaskStrength.key];
    final sourceContentLevels = _snapshotSourceLevels();
    if (_canReadObservedFolder &&
        (!listEquals(filter.rules, _keywordFilter.rules) ||
            displayMode != _blockDisplayMode ||
            filterPersonalLists != _filterPersonalLists ||
            contentMaskStrength != _contentMaskStrength ||
            !mapEquals(sourceContentLevels, _sourceContentLevels))) {
      _keywordFilter = filter;
      _blockDisplayMode = displayMode;
      _filterPersonalLists = filterPersonalLists;
      _contentMaskStrength = contentMaskStrength;
      _sourceContentLevels = sourceContentLevels;
      _blockedCache.clear();
      _allowedCache = null;
      _allowedInput = null;
      _visibleCache = null;
      _visibleInput = null;
      if (_canRefresh) _setState(_reconcileSelection);
    }
  }

  void _onHistoryChanged() {
    if (!_canReadObservedFolder) return;
    _invalidateCompletion();
    if (_usesReadingFilter && _canRefresh) {
      _setState(_refreshReadingFilter);
    }
  }

  void updateComics({bool force = false}) {
    if (!_canReadObservedFolder) return;
    _comicsDirty = true;
    _pendingComics = null;
    // A burst of cover writes needs one follow-up query, not one per tile.
    if (!force && (isLoading || !_canRefresh)) return;
    _loadComics();
  }

  var scrollController = ScrollController();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _build(context, constraints.maxWidth),
  );
}
