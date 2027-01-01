/// Official release-asset metadata checks for application updates.
///
/// Origin and digest rules live here so every update caller applies the same
/// contract. Download URLs are never guessed: only assets published by the
/// official repository are accepted. APK signing identity is validated by the
/// existing native installer (`AndroidAppInstaller.validate`/`install`);
/// ApplicationReleaseAsset.verify accepts that verdict as signatureValid.
library;

import 'changelog_document.dart';

const applicationReleaseRepository = 'ACGNnsj/venera-unified';

enum ApplicationReleaseVerification {
  verified,
  unverifiable,
  untrustedOrigin,
  invalidSize,
  sizeMismatch,
  hashMismatch,
  signatureMismatch,
}

class ApplicationReleaseAsset {
  const ApplicationReleaseAsset({
    required this.name,
    required this.size,
    required this.downloadUrl,
    required this.tag,
    this.sha256,
  });

  final String name;
  final int size;
  final String downloadUrl;
  final String tag;
  final String? sha256;

  static const _repoSegments = [
    'ACGNnsj',
    'venera-unified',
    'releases',
    'download',
  ];

  bool get canVerify => sha256 != null;

  /// Rejects foreign repositories, mirror/redirect URLs and malformed metadata.
  static ApplicationReleaseAsset? fromJson(Map json, String tag) {
    final name = json['name'];
    final size = json['size'];
    final url = json['browser_download_url'];
    if (json['state'] != 'uploaded' ||
        name is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+\-]{0,200}$').hasMatch(name) ||
        size is! int ||
        size <= 0 ||
        url is! String) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'github.com' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.length != 6 ||
        uri.pathSegments[0].toLowerCase() != _repoSegments[0].toLowerCase() ||
        uri.pathSegments[1].toLowerCase() != _repoSegments[1].toLowerCase() ||
        uri.pathSegments[2] != _repoSegments[2] ||
        uri.pathSegments[3] != _repoSegments[3] ||
        uri.pathSegments[4] != tag ||
        uri.pathSegments[5] != name) {
      return null;
    }
    final digest = json['digest'];
    final hash = digest is String && digest.startsWith('sha256:')
        ? digest.substring(7).toLowerCase()
        : null;
    return ApplicationReleaseAsset(
      name: name,
      size: size,
      downloadUrl: url,
      tag: tag,
      sha256: hash != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)
          ? hash
          : null,
    );
  }

  /// Compares the bytes already downloaded with the published metadata.
  ApplicationReleaseVerification verify({
    required int actualSize,
    String? actualSha256,
    bool? signatureValid,
  }) {
    if (signatureValid == false) {
      return ApplicationReleaseVerification.signatureMismatch;
    }
    if (actualSize <= 0 || actualSize != size) {
      return ApplicationReleaseVerification.sizeMismatch;
    }
    if (sha256 == null) return ApplicationReleaseVerification.unverifiable;
    if (actualSha256 == null) {
      return ApplicationReleaseVerification.unverifiable;
    }
    return actualSha256.toLowerCase() == sha256
        ? ApplicationReleaseVerification.verified
        : ApplicationReleaseVerification.hashMismatch;
  }
}

/// Keeps only officially published assets and normalizes their digest field.
/// The returned maps stay compatible with the in-app update asset parser.
List<Map<String, dynamic>> verifiedReleaseAssets(
  Iterable<Map> entries,
  String tag,
) => [
  for (final entry in entries)
    if (ApplicationReleaseAsset.fromJson(entry, tag) case final asset?)
      <String, dynamic>{
        ...Map<String, dynamic>.from(entry),
        'digest': asset.sha256 == null ? null : 'sha256:${asset.sha256}',
      },
];

/// Extracts the release greeting and version-scoped notes from a GitHub
/// release body, falling back to the raw trimmed body for unversioned notes.
({String notes, List<String> greeting}) applicationReleaseContent(
  String body,
  String version,
) {
  final sections = parseChangelog(body);
  final index = findChangelogVersion(sections, version);
  if (index != null) {
    final section = sections[index];
    return (notes: section.lines.join('\n'), greeting: section.greeting);
  }
  if (sections.any(
    (section) =>
        section.isUnreleased ||
        RegExp(r'^\[?[vV]?\d+\.\d+\.\d+').hasMatch(section.title),
  )) {
    return (notes: '', greeting: const <String>[]);
  }
  final unversioned = body.replaceFirst(RegExp(r'^\uFEFF'), '').trimLeft();
  if (version.trim().isNotEmpty &&
      RegExp(
        r'^<!-- (?:VeneraNext|VeneraUnified): release greeting -->(?:\r?\n|$)',
      ).hasMatch(unversioned)) {
    final wrapped = parseChangelog('## ${version.trim()}\n$unversioned');
    final wrappedIndex = findChangelogVersion(wrapped, version);
    if (wrappedIndex != null) {
      final section = wrapped[wrappedIndex];
      return (notes: section.lines.join('\n'), greeting: section.greeting);
    }
  }
  return (notes: body.trim(), greeting: const <String>[]);
}
