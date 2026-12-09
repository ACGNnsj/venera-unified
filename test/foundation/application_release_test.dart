import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/application_release.dart';

void main() {
  const tag = 'v2.0.0';
  const name = 'VeneraNext-2.0.0-android.apk';
  const official =
      'https://github.com/CyrilPeng/venera-next/releases/download/v2.0.0/VeneraNext-2.0.0-android.apk';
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
      official.replaceFirst('CyrilPeng', 'OtherAccount'),
      official.replaceFirst('venera-next', 'other-next'),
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
}
