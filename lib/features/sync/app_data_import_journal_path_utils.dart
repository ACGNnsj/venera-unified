part of 'app_data_import_journal.dart';

String _id(Object? value) {
  if (value is! String ||
      !RegExp(
        '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\$',
      ).hasMatch(value)) {
    throw const FormatException('Invalid import operation identity');
  }
  return value;
}

String _phase(Row row) {
  final phase = row['phase'];
  if (phase is! String ||
      !const {
        'preparing',
        'prepared',
        'applying',
        'rollingBack',
        'rolledBack',
        'applied',
      }.contains(phase)) {
    throw const FormatException('Invalid import operation phase');
  }
  return phase;
}

void _checkName(Object? name) {
  if (name is! String || !_allowed.contains(name)) {
    throw ArgumentError.value(name, 'resource', 'Unknown import resource');
  }
}

String _resourceManifest(List<Row> rows) => jsonEncode([
  for (final row in rows)
    [row['name'], row['kind'], row['existed'], row['before_hash']],
]);

void _checkDirectoryLocation(String path) {
  if (_type(path) != FileSystemEntityType.directory || _hasLinkAncestor(path)) {
    throw FileSystemException(
      'Import destination parent is missing or aliased',
      path,
    );
  }
}

FileSystemEntityType _type(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);

bool _samePath(String first, String second) =>
    _canonical(first) == _canonical(second);

String _canonical(String path) {
  final normalized = p.normalize(p.absolute(_withoutLongPathPrefix(path)));
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}

// GetFinalPathNameByHandle 返回的长路径前缀与普通路径形式不一致，比较前先剥掉，
// 包括 UNC 长路径的 UNC 段，否则合法路径会被误报为别名。
String _withoutLongPathPrefix(String path) {
  if (!Platform.isWindows || path.length < 4) return path;
  if (!_hasSeparatorAt(path, 0) ||
      !_hasSeparatorAt(path, 1) ||
      path[2] != '?' ||
      !_hasSeparatorAt(path, 3)) {
    return path;
  }
  final rest = path.substring(4);
  if (rest.length >= 4 && rest.startsWith('UNC') && _hasSeparatorAt(rest, 3)) {
    return String.fromCharCodes(const [92, 92]) + rest.substring(4);
  }
  return rest;
}

bool _hasSeparatorAt(String value, int index) =>
    value.codeUnitAt(index) == 92 || value.codeUnitAt(index) == 47;

bool _isWithinSamePath(String child, String root) {
  final canonicalChild = _canonical(child);
  final canonicalRoot = _canonical(root);
  final prefix = canonicalRoot.endsWith(p.separator)
      ? canonicalRoot
      : canonicalRoot + p.separator;
  return canonicalChild.startsWith(prefix);
}

String _resolve(String path) => File(path).resolveSymbolicLinksSync();

bool _hasLinkAncestor(String path) {
  var current = p.normalize(p.absolute(path));
  while (true) {
    if (_type(current) == FileSystemEntityType.link) return true;
    final parent = p.dirname(current);
    if (parent == current) return false;
    current = parent;
  }
}

void _checkPath(String root, String path) {
  final absolute = p.normalize(p.absolute(path));
  if (!_samePath(root, absolute) && !_isWithinSamePath(absolute, root)) {
    throw FileSystemException('Import path escapes its data directory', path);
  }
  var current = absolute;
  String? rootResolved;
  while (!_samePath(current, root)) {
    final type = _type(current);
    if (type == FileSystemEntityType.link) {
      throw FileSystemException('Import paths cannot contain links', current);
    }
    if (type != FileSystemEntityType.notFound) {
      final resolved = _resolve(current);
      if (!_samePath(current, resolved)) {
        // MSIX 打包进程中 resolve 返回 LocalCache 物理路径，与逻辑路径形式不一致，
        // 但仍在物理根之内；只有解析后逃出物理根才算跨别名，junction 组件已由 link 检查拒绝。
        rootResolved ??= _type(root) == FileSystemEntityType.notFound
            ? root
            : _resolve(root);
        if (!_samePath(resolved, rootResolved) &&
            !_isWithinSamePath(resolved, rootResolved)) {
          throw FileSystemException(
            'Import paths cannot cross filesystem aliases',
            current,
          );
        }
      }
    }
    current = p.dirname(current);
  }
}

void _checkTree(String path) {
  // 应用数据根和缓存根的系统别名应由入口先解析；这里仍须拒绝根目录内的链接。
  // 不能用 resolve 结果与原路径是否相等判定别名：MSIX 下合法路径的 resolve 会映射到
  // LocalCache 物理路径。junction/符号链接祖先的类型为 link，逐祖先查 link 拒绝别名来源，
  // 又不会误报系统虚拟化映射。
  final absolute = p.normalize(p.absolute(path));
  final type = _type(absolute);
  if (type == FileSystemEntityType.notFound) return;
  if (type != FileSystemEntityType.file &&
      type != FileSystemEntityType.directory) {
    throw FileSystemException('Unsupported import filesystem entry', path);
  }
  if (_hasLinkAncestor(absolute)) {
    throw FileSystemException('Import filesystem entry is an alias', path);
  }
  if (type == FileSystemEntityType.directory) {
    for (final child in Directory(absolute).listSync(followLinks: false)) {
      _checkTree(child.path);
    }
  }
}

Future<String?> _fingerprint(String path) async {
  _checkTree(path);
  final type = _type(path);
  if (type == FileSystemEntityType.notFound) return null;
  if (type == FileSystemEntityType.file) {
    return (await sha256.bind(File(path).openRead()).first).toString();
  }
  final entries = Directory(path).listSync(recursive: true, followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  final manifest = <Object>[];
  for (final entry in entries) {
    manifest.add([
      p.relative(entry.path, from: path),
      entry is Directory ? 'directory' : await _fingerprint(entry.path),
    ]);
  }
  return sha256.convert(utf8.encode(jsonEncode(manifest))).toString();
}

Future<void> _copy(String source, String destination) async {
  _checkTree(source);
  _checkDirectoryLocation(p.dirname(destination));
  if (_type(source) == FileSystemEntityType.file) {
    await File(source).copy(destination);
    final file = await File(destination).open(mode: FileMode.append);
    try {
      await file.flush();
    } finally {
      await file.close();
    }
  } else if (_type(source) == FileSystemEntityType.directory) {
    Directory(destination).createSync();
    for (final entry in Directory(source).listSync(followLinks: false)) {
      await _copy(entry.path, p.join(destination, p.basename(entry.path)));
    }
  } else {
    throw FileSystemException('Import source is missing', source);
  }
}

void _rename(String source, String destination) {
  _checkTree(source);
  _checkDirectoryLocation(p.dirname(destination));
  if (_type(destination) != FileSystemEntityType.notFound) {
    throw FileSystemException('Import destination is occupied', destination);
  }
  if (_type(source) == FileSystemEntityType.directory) {
    Directory(source).renameSync(destination);
  } else {
    File(source).renameSync(destination);
  }
}

Future<void> _deleteOwned(String root, String path) async {
  if (!p.isWithin(root, path)) {
    throw FileSystemException('Cannot remove an unowned import path', path);
  }
  _checkPath(root, path);
  _checkTree(path);
  final type = _type(path);
  if (type == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  } else if (type == FileSystemEntityType.file) {
    await File(path).delete();
  }
}
