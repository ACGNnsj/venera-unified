#!/usr/bin/env python3
"""为 sqlite3 构建 hook 提供离线预置库和可靠的联网下载。

不带参数时修补 Pub 缓存里的所有 sqlite3 hook；传入 hook 和 asset-dir 时
额外保留 Flatpak 离线构建所需的本地预置库逻辑。
"""

import os
import re
import sys
from pathlib import Path

PREBUILT_MARKER = 'SQLITE3_PREBUILT_LOCAL'
RETRY_MARKER = 'SQLITE3_DOWNLOAD_RETRY'
ANCHOR = "    final tmp = File('${downloadedFile.path}.tmp');\n"
ASSET = 'libsqlite3.x64.linux.so'
RESPONSE_ANCHOR = '      response = await request.close();\n'
FETCH_ANCHOR = (
    '    await fetch(input, output, library).cast<List<int>>().pipe(tmp.openWrite());\n'
    '    tmp.renameSync(downloadedFile.path);\n'
    '    return downloadedFile;\n'
)
STATUS_PATCH = RESPONSE_ANCHOR + """      if (response.statusCode != HttpStatus.ok) {
        client.close();
        throw CouldNotDownloadException(
          uri,
          'Unexpected response code: ${response.statusCode} ${response.reasonPhrase}',
        );
      }
"""
RETRY_FETCH = """    // SQLITE3_DOWNLOAD_RETRY: fetch() 自带 SHA-256 校验，错误页和残缺字节都会重试。
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        await fetch(input, output, library).cast<List<int>>().pipe(tmp.openWrite());
        tmp.renameSync(downloadedFile.path);
        return downloadedFile;
      } catch (error, stack) {
        if (attempt == 4) {
          Error.throwWithStackTrace(error, stack);
        }
        print('sqlite3 hook: download attempt $attempt/4 failed: $error');
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    }
"""


def version_of(hook: Path) -> str:
    match = re.search(r'sqlite3-([^\\/]+)', str(hook))
    if not match:
        raise SystemExit(f'路径里没有 sqlite3 版本号: {hook}')
    return match.group(1)


def patch_hook(hook: Path, asset_dir: str | None = None) -> None:
    text = hook.read_text(encoding='utf-8')
    changed = False
    if RETRY_MARKER not in text:
        if RESPONSE_ANCHOR not in text or FETCH_ANCHOR not in text:
            raise SystemExit(f'download anchors not found in {hook}')
        text = text.replace(RESPONSE_ANCHOR, STATUS_PATCH, 1)
        text = text.replace(FETCH_ANCHOR, RETRY_FETCH, 1)
        changed = True
    if asset_dir is not None and PREBUILT_MARKER not in text:
        if ANCHOR not in text:
            raise SystemExit(f'prebuilt anchor not found in {hook}')
        version = version_of(hook)
        prebuilt = f'{asset_dir.rstrip(chr(47))}/{version}/{ASSET}'
        patch = (
            '    // SQLITE3_PREBUILT_LOCAL\n'
            f"    final prebuilt = '{prebuilt}';\n"
            "    print('sqlite3 hook: prebuilt=' + prebuilt);\n"
            "    if (File(prebuilt).existsSync()) {\n"
            "      await File(prebuilt).copy(downloadedFile.path);\n"
            "      return downloadedFile;\n"
            "    }\n"
            "    print('sqlite3 hook: 本地库不存在，退回联网下载');\n"
        ) + ANCHOR
        text = text.replace(ANCHOR, patch, 1)
        changed = True
    if changed:
        hook.write_text(text, encoding='utf-8')
        print(f'patched: {hook}')
    else:
        print(f'already patched: {hook}')


def pub_cache() -> Path:
    if os.environ.get('PUB_CACHE'):
        return Path(os.environ['PUB_CACHE'])
    if os.name == 'nt' and os.environ.get('LOCALAPPDATA'):
        return Path(os.environ['LOCALAPPDATA']) / 'Pub' / 'Cache'
    return Path.home() / '.pub-cache'


def main(argv: list[str]) -> int:
    if len(argv) == 1:
        hooks = sorted(pub_cache().glob('hosted/*/sqlite3-*/lib/src/hook/compile/description.dart'))
        if not hooks:
            raise SystemExit(f'没有找到 sqlite3 hook: {pub_cache()}')
        for hook in hooks:
            patch_hook(hook)
        return 0
    if len(argv) not in (2, 3):
        raise SystemExit('usage: patch_sqlite3_hook.py [<description.dart> [<asset-dir>]]')
    patch_hook(Path(argv[1]), argv[2] if len(argv) == 3 else None)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
