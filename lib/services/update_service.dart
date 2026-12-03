import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Official public release source; private repositories are unavailable anonymously.
const updateRepository = 'MaxiYuma/MoonRoad';

enum UpdateStatus {
  notConfigured,
  current,
  available,
  unavailable,
  rateLimited,
  failed,
}

class UpdateResult {
  const UpdateResult(this.status, {this.version, this.asset, this.notes = ''});
  final UpdateStatus status;
  final String? version;
  final UpdateAsset? asset;
  final String notes;
}

/// Only the official, exact Windows installer and GitHub-provided digest.
class UpdateAsset {
  const UpdateAsset._(this.url, this.size, this.sha256, this.name);
  final Uri url;
  final int size;
  final String sha256;
  final String name;
  static const maxBytes = 256 * 1024 * 1024;

  static UpdateAsset? fromRelease(Map<String, dynamic> data, String version) {
    final tag = data['tag_name'];
    if (tag != 'v$version' && tag != version) return null;
    if (_versionParts(version) == null) return null;
    final name = 'MoonRoad-Setup-$version-x64.exe';
    final expected = Uri.https('github.com', '/$updateRepository/releases/download/$tag/$name');
    final assets = data['assets'];
    if (assets is! List) return null;
    final matches = assets.whereType<Map<String, dynamic>>()
        .where((asset) => asset['name'] == name).toList();
    if (matches.length != 1) return null;
    final asset = matches.single;
    final size = asset['size'];
    final digest = asset['digest'];
    if (asset['state'] != 'uploaded' || asset['browser_download_url'] != expected.toString() ||
        size is! int || size <= 0 || size > maxBytes || digest is! String ||
        digest.length != 71 || !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)) {
      return null;
    }
    return UpdateAsset._(expected, size, digest.substring(7).toLowerCase(), name);
  }
}

/// Release notes are displayed as text, never as executable HTML or links.
String localizedReleaseNotes(String notes, String language) {
  final parts = notes.split(RegExp(r'^## (Русский|English|Downloads)\s*$', multiLine: true));
  final headings = RegExp(r'^## (Русский|English|Downloads)\s*$', multiLine: true).allMatches(notes).toList();
  final target = language == 'en' ? 'English' : 'Русский';
  for (var i = 0; i < headings.length; i++) {
    if (headings[i].group(1) == target) return parts[i + 1].trim();
  }
  return notes.trim();
}

final _repositoryPattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$',
);
final _versionPattern = RegExp(
  r'^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$',
);

Uri? latestReleaseUri(String repository) {
  final match = _repositoryPattern.firstMatch(repository);
  if (match == null || match.end != repository.length) {
    return null;
  }
  final parts = repository.split('/');
  if (parts.last == '.' || parts.last == '..') {
    return null;
  }
  return Uri.https(
    'api.github.com',
    '/repos/${parts[0]}/${parts[1]}/releases/latest',
  );
}

List<int>? _versionParts(String value) {
  final match = _versionPattern.firstMatch(value);
  if (match == null || match.end != value.length) {
    return null;
  }
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

/// Notify at most once per version, even if GitHub temporarily points back to an older release.
/// Invalid stored values do not suppress a valid release.
bool shouldNotifyUpdate(String release, Iterable<String?> previous) {
  final candidate = _versionParts(release);
  if (candidate == null) return false;
  for (final value in previous) {
    final old = value == null ? null : _versionParts(value);
    if (old == null) continue;
    var comparison = 0;
    for (var i = 0; i < 3; i++) {
      comparison = candidate[i].compareTo(old[i]);
      if (comparison != 0) break;
    }
    if (comparison <= 0) return false;
  }
  return true;
}

/// Only stable numeric release tags are supported. Release data is untrusted.
UpdateResult evaluateLatestRelease(Object? data, String installedVersion) {
  final installed = _versionParts(installedVersion);
  if (installed == null ||
      data is! Map<String, dynamic> ||
      data['draft'] != false ||
      data['prerelease'] != false ||
      data['tag_name'] is! String) {
    return const UpdateResult(UpdateStatus.failed);
  }
  final tag = data['tag_name'] as String;
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  final candidate = _versionParts(version);
  if (candidate == null) {
    return const UpdateResult(UpdateStatus.failed);
  }
  for (var i = 0; i < 3; i++) {
    if (candidate[i] > installed[i]) {
      final body = data['body'];
      return UpdateResult(UpdateStatus.available, version: version,
        asset: UpdateAsset.fromRelease(data, version),
        notes: body is String ? body.substring(0, body.length > 32768 ? 32768 : body.length) : '');
    }
    if (candidate[i] < installed[i]) {
      break;
    }
  }
  return const UpdateResult(UpdateStatus.current);
}

/// Read-only release discovery; download and installation are separate.
class UpdateService {
  const UpdateService({this.repository = updateRepository});
  final String repository;
  static const _timeout = Duration(seconds: 15);
  static const _maxBytes = 1024 * 1024;

  Future<UpdateResult> check(String installedVersion) async {
    final uri = latestReleaseUri(repository);
    if (uri == null) {
      return const UpdateResult(UpdateStatus.notConfigured);
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await _request(client, uri, installedVersion).timeout(_timeout);
    } catch (_) {
      return const UpdateResult(UpdateStatus.failed);
    } finally {
      client.close(force: true);
    }
  }

  Future<UpdateResult> _request(
    HttpClient client,
    Uri uri,
    String installedVersion,
  ) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'MoonRoad/$installedVersion',
    );
    final response = await request.close();
    if (response.statusCode == 404) {
      return const UpdateResult(UpdateStatus.unavailable);
    }
    if (response.statusCode == 429 ||
        (response.statusCode == 403 &&
            (response.headers.value('x-ratelimit-remaining') == '0' ||
                response.headers.value('retry-after') != null))) {
      return const UpdateResult(UpdateStatus.rateLimited);
    }
    if (response.statusCode != 200 || response.contentLength > _maxBytes) {
      return const UpdateResult(UpdateStatus.failed);
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxBytes) {
        return const UpdateResult(UpdateStatus.failed);
      }
      bytes.addAll(chunk);
    }
    return evaluateLatestRelease(
      jsonDecode(utf8.decode(bytes)),
      installedVersion,
    );
  }
}
