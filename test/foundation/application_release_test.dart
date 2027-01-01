import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/application_release.dart';

void main() {
  const tag = 'v2.0.0';
  const name = 'VeneraNext-2.0.0-android.apk';
  const official =
      'https://github.com/ACGNnsj/venera-unified/releases/download/v2.0.0/VeneraNext-2.0.0-android.apk';
  final hash = 'a' * 64;

  Map<String, Object> assetJson({
    String url = official,
    String? digest,
    int size = 10,
    String state = 'uploaded',
    String assetName = name,
  }) => {
    'name': assetName,
    'state': state,
    'size': size,
    'digest': digest ?? 'sha256:$hash',
    'browser_download_url': url,
  };

  test('official asset metadata is accepted and normalized', () {
    final asset = ApplicationReleaseAsset.fromJson(assetJson(), tag)!;
    expect(asset.canVerify, isTrue);
    expect(asset.sha256, hash);
    expect(asset.downloadUrl, official);
    expect(
      asset.verify(actualSize: 10, actualSha256: hash.toUpperCase()),
      ApplicationReleaseVerification.verified,
    );
  });

  test('foreign repositories, mirrors and rewritten URLs are rejected', () {
    for (final url in [
      official.replaceFirst('ACGNnsj', 'OtherAccount'),
      official.replaceFirst('venera-unified', 'other-unified'),
      'https://v4.gh-proxy.org/$official',
      official.replaceFirst('https:', 'http:'),
      '$official?token=example',
      official.replaceFirst('/v2.0.0/', '/v1.0.0/'),
      official.replaceFirst(name, 'other.apk'),
    ]) {
      expect(
        ApplicationReleaseAsset.fromJson(assetJson(url: url), tag),
        isNull,
      );
    }
    expect(ApplicationReleaseAsset.fromJson(assetJson(size: 0), tag), isNull);
    expect(
      ApplicationReleaseAsset.fromJson(assetJson(state: 'draft'), tag),
      isNull,
    );
    expect(
      ApplicationReleaseAsset.fromJson(
        assetJson(assetName: '../evil.apk'),
        tag,
      ),
      isNull,
    );
    expect(
      ApplicationReleaseAsset.fromJson(
        assetJson(digest: 'sha256:wrong'),
        tag,
      )!.canVerify,
      isFalse,
    );
  });

  test('size, hash and signature verdicts are distinguished', () {
    final asset = ApplicationReleaseAsset.fromJson(assetJson(), tag)!;
    expect(
      asset.verify(actualSize: 9, actualSha256: hash),
      ApplicationReleaseVerification.sizeMismatch,
    );
    expect(
      asset.verify(actualSize: 10, actualSha256: 'b' * 64),
      ApplicationReleaseVerification.hashMismatch,
    );
    expect(
      asset.verify(actualSize: 10),
      ApplicationReleaseVerification.unverifiable,
    );
    expect(
      asset.verify(actualSize: 10, actualSha256: hash, signatureValid: false),
      ApplicationReleaseVerification.signatureMismatch,
    );
  });

  test('only official assets reach the in-app update parser', () {
    final filtered = verifiedReleaseAssets([
      assetJson(),
      assetJson(url: 'https://mirror.invalid/$official'),
      assetJson(digest: 'sha256:wrong'),
    ], tag);
    expect(filtered, hasLength(2));
    expect(filtered.last['digest'], isNull);
  });

  test('only a short greeting for the requested version is promoted', () {
    ({String notes, List<String> greeting}) read(
      String heading, {
      String version = '2.0.0-rc.1',
    }) => applicationReleaseContent(
      '\uFEFF<!-- VeneraUnified: release greeting\r\n## v2.0.0-rc.1 -->\r\n'
      '$heading\r\n\r\n- Changes\r\n\r\n## Windows\r\nFooter',
      version,
    );

    expect(read('# 祝好').greeting, ['祝好']);
    expect(read('# 祝好').notes, '- Changes');
    final different = read('# 祝好', version: '2.0.0');
    expect(different.greeting, isEmpty);
    expect(different.notes, isEmpty);
    for (final heading in [
      '# *Untrusted formatting*',
      '# ${'a' * 161}',
      '# One\n# Two\n# Three',
    ]) {
      final malformed = read(heading);
      expect(malformed.greeting, isEmpty);
      expect(malformed.notes, '$heading\n\n- Changes');
    }
  });

  test(
    'standalone greeting marker in unversioned release body is promoted',
    () {
      final content = applicationReleaseContent(
        '<!-- VeneraNext: release greeting -->\n'
            '# 祝好\n\n'
            '- Offline reading\n',
        '2.0.0',
      );
      expect(content.greeting, ['祝好']);
      expect(content.notes, '- Offline reading');

      final plain = applicationReleaseContent(
        '- Plain release notes\n',
        '2.0.0',
      );
      expect(plain.greeting, isEmpty);
      expect(plain.notes, '- Plain release notes');
    },
  );
}
