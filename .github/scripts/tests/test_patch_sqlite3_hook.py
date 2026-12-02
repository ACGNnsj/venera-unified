import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / 'patch_sqlite3_hook.py'
SPEC = importlib.util.spec_from_file_location('patch_sqlite3_hook', SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(MODULE)

SOURCE = '''  @override
  Stream<Uint8List> _fetchFromSource(
    BuildInput input,
    BuildOutputBuilder output,
    String filename,
  ) async* {
    final client = HttpClient();
    final uri = downloadUri(filename);
    HttpClientResponse response;
    try {
      final request = await client.getUrl(uri);
      response = await request.close();
    } catch (e, s) {
      Error.throwWithStackTrace(CouldNotDownloadException(uri, e), s);
    }
    await for (final chunk in response) {
      yield chunk;
    }
    client.close();
  }

  Future<File> download(BuildInput input, BuildOutputBuilder output) async {
    final tmp = File('${downloadedFile.path}.tmp');
    await fetch(input, output, library).cast<List<int>>().pipe(tmp.openWrite());
    tmp.renameSync(downloadedFile.path);
    return downloadedFile;
  }
'''


class PatchSqlite3HookTest(unittest.TestCase):
    def make_hook(self, root: str) -> Path:
        hook = (
            Path(root)
            / 'hosted/pub.dev/sqlite3-3.8.0/lib/src/hook/compile/description.dart'
        )
        hook.parent.mkdir(parents=True)
        hook.write_text(SOURCE, encoding='utf-8')
        return hook

    def test_pub_cache_patch_is_idempotent_and_preserves_hash_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            hook = self.make_hook(tmp)
            with mock.patch.dict(os.environ, {'PUB_CACHE': tmp}):
                self.assertEqual(MODULE.main(['patch_sqlite3_hook.py']), 0)
                patched = hook.read_text(encoding='utf-8')
                self.assertIn('SQLITE3_DOWNLOAD_RETRY', patched)
                self.assertIn('response.statusCode != HttpStatus.ok', patched)
                self.assertIn('await fetch(input, output, library)', patched)
                self.assertEqual(patched.count('while (true)'), 1)
                self.assertEqual(MODULE.main(['patch_sqlite3_hook.py']), 0)
                self.assertEqual(hook.read_text(encoding='utf-8'), patched)

    def test_flatpak_prebuilt_and_retry_can_share_one_hook(self):
        with tempfile.TemporaryDirectory() as tmp:
            hook = self.make_hook(tmp)
            MODULE.patch_hook(hook, '/app/sqlite3')
            patched = hook.read_text(encoding='utf-8')
            self.assertIn('SQLITE3_PREBUILT_LOCAL', patched)
            self.assertIn('SQLITE3_DOWNLOAD_RETRY', patched)
            self.assertLess(patched.index('final prebuilt'), patched.index('while (true)'))
            self.assertIn('/app/sqlite3/3.8.0/libsqlite3.x64.linux.so', patched)

    def test_unknown_hook_layout_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            hook = self.make_hook(tmp)
            hook.write_text('// unrelated upstream layout\n', encoding='utf-8')
            with self.assertRaisesRegex(SystemExit, 'download anchors not found'):
                MODULE.patch_hook(hook)


if __name__ == '__main__':
    unittest.main()
