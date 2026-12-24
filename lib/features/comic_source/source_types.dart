part of 'source.dart';

/// One draft application with retryable persistence in its original source.
class SourceDataEdit {
  SourceDataEdit._(
    ComicSource source,
    String path,
    int epoch,
    void Function(Map<String, dynamic>) edit,
  ) : _source = source,
      _path = path,
      _epoch = epoch,
      _edit = edit;
  final ComicSource _source;
  final String _path;
  final int _epoch;
  final void Function(Map<String, dynamic>) _edit;
  bool _applied = false;

  void checkCurrent() {
    _source._checkDataWrites();
    _source._checkDataAdmission(_epoch);
    if (App.dataPath != _path) {
      throw StateError('Source edit belongs to another directory');
    }
  }

  Future<void> save() => _source._saveEdit(this);
}

/// Authentication succeeded; only the captured data edit needs retrying.
class SourceLoginPersistenceFailure implements Exception {
  SourceLoginPersistenceFailure(this.edit, this.cause, this.stackTrace);
  final SourceDataEdit edit;
  final Object cause;
  final StackTrace stackTrace;
  @override
  String toString() => cause.toString();
}

/// A single authentication attempt. Once authentication or its credential edit
/// succeeds, retries finish persistence without repeating the network action.
class SourceLoginAttempt {
  SourceLoginAttempt.password(this.source, String username, String password)
    : _authenticate = (() => source.account!.login!(username, password)),
      _cookies = false,
      _path = App.dataPath,
      _epoch = source._writeEpoch;

  SourceLoginAttempt.cookies(this.source, List<String> cookies)
    : _authenticate = _cookieValidator(source, cookies),
      _cookies = true,
      _path = App.dataPath,
      _epoch = source._writeEpoch;

  static Future<Res<bool>> Function() _cookieValidator(
    ComicSource source,
    List<String> cookies,
  ) {
    final captured = List<String>.unmodifiable(cookies);
    final validate = source.account!.validateCookies!;
    return () async => Res(await validate(List.of(captured)));
  }

  final ComicSource source;
  final Future<Res<bool>> Function() _authenticate;
  final bool _cookies;
  final String _path;
  final int _epoch;
  SourceDataEdit? _edit;
  bool _authenticated = false;
  bool _saving = false;

  Future<Res<bool>> save() async {
    if (_saving) throw StateError('Login attempt is already running');
    _saving = true;
    try {
      return await _save();
    } finally {
      _saving = false;
    }
  }

  Future<Res<bool>> _save() async {
    source._checkDataWrites();
    source._checkDataAdmission(_epoch);
    if (App.dataPath != _path) {
      throw StateError('Login belongs to another directory');
    }
    if (!_authenticated) {
      final result = await _authenticate();
      source._checkDataWrites();
      source._checkDataAdmission(_epoch);
      if (App.dataPath != _path) {
        throw StateError('Login belongs to another directory');
      }
      final failure = result.failure?.cause;
      if (failure is SourceLoginPersistenceFailure) {
        _edit = failure.edit;
        _authenticated = true;
        Error.throwWithStackTrace(failure.cause, failure.stackTrace);
      }
      if (result.error || !result.data) return result;
      _authenticated = true;
      if (_cookies) {
        _edit = source.prepareDataEdit((draft) => draft['account'] = 'ok');
      }
    }
    await _edit?.save();
    return const Res(true);
  }
}

/// A reversible owner for one source's admitted-write drain and data snapshot.
class SourceDataWriteFreeze {
  SourceDataWriteFreeze._(
    ComicSource source,
    int epoch,
    String? snapshot,
    Future<void> settled,
  ) : _source = source,
      _epoch = epoch,
      _snapshot = snapshot,
      _settled = settled;
  final ComicSource _source;
  final int _epoch;
  final String? _snapshot;
  final Future<void> _settled;

  Map<String, dynamic> get data => Map.from(
    jsonDecode(
      _snapshot ??
          (throw StateError('This freeze does not capture source data')),
    ),
  );

  // Failed writes still settle the barrier. Their callers and eventual close
  // retain the failure; an old failure must not prevent an import from restoring
  // data. This barrier prevents overlap, not a claim that old data is durable.
  Future<void> waitForWrites() => _settled;

  void resume() {
    if (_source._writeEpoch != _epoch ||
        !identical(_source._writeFreeze, this)) {
      throw StateError('Source write freeze has expired');
    }
    if (_source._dataCloseFuture != null) {
      throw StateError('Source data is closed');
    }
    _source._writeFreeze = null;
  }
}

class AccountConfig {
  final LoginFunction? login;

  final String? loginWebsite;

  final String? registerWebsite;

  final FutureOr<void> Function() logout;

  final List<AccountInfoItem> infoItems;

  final bool Function(String url, String title)? checkLoginStatus;

  final FutureOr<void> Function()? onLoginWithWebviewSuccess;

  final List<String>? cookieFields;

  final Future<bool> Function(List<String>)? validateCookies;

  const AccountConfig(
    this.login,
    this.loginWebsite,
    this.registerWebsite,
    this.logout,
    this.checkLoginStatus,
    this.onLoginWithWebviewSuccess,
    this.cookieFields,
    this.validateCookies,
  ) : infoItems = const [];
}

class AccountInfoItem {
  final String title;
  final String Function()? data;
  final void Function()? onTap;
  final WidgetBuilder? builder;

  AccountInfoItem({required this.title, this.data, this.onTap, this.builder});
}

class LoadImageRequest {
  String url;

  Map<String, String> headers;

  LoadImageRequest(this.url, this.headers);
}

typedef SearchFunction =
    Future<Res<List<Comic>>> Function(
      String keyword,
      int page,
      List<String> searchOption,
    );

typedef SearchNextFunction =
    Future<Res<List<Comic>>> Function(
      String keyword,
      String? next,
      List<String> searchOption,
    );

/// 可选的精确标签搜索接口（配合搜索层 `tag:` 语法）。
/// [tag] 为标签名，[keyword] 为剥离特殊语法后的剩余普通关键词（可为空）。
/// 书源 JS 侧对应可选实现 `search.tagSearch(tag, keyword, options, page)`。
typedef TagSearchFunction =
    Future<Res<List<Comic>>> Function(
      String tag,
      String keyword,
      int page,
      List<String> searchOption,
    );

class SearchPageData {
  /// If this is not null, the default value of search options will be first element.
  final List<SearchOptions>? searchOptions;

  final SearchFunction? loadPage;

  final SearchNextFunction? loadNext;

  /// 书源实现的精确标签搜索（可选）。非 null 时，搜索层遇到 `tag:` 语法
  /// 优先下推给书源精确搜索；null 时退回「全文搜索 + 客户端过滤」。
  final TagSearchFunction? tagSearch;

  const SearchPageData(
    this.searchOptions,
    this.loadPage,
    this.loadNext, {
    this.tagSearch,
  });
}

class SearchOptions {
  final LinkedHashMap<String, String> options;

  final String label;

  final String type;

  final String? defaultVal;

  const SearchOptions(this.options, this.label, this.type, this.defaultVal);

  String get defaultValue => defaultVal ?? options.keys.firstOrNull ?? "";
}

class LinkHandler {
  final List<String> domains;

  final String? Function(String url) linkToId;

  const LinkHandler(this.domains, this.linkToId);
}

class ArchiveDownloader {
  final Future<Res<List<ArchiveInfo>>> Function(String cid) getArchives;

  final Future<Res<String>> Function(String cid, String aid) getDownloadUrl;

  const ArchiveDownloader(this.getArchives, this.getDownloadUrl);
}
