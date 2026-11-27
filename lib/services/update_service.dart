import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Official public release source; private repositories are unavailable anonymously.
const updateRepository = 'MaxiYuma/NovaLink';

enum UpdateStatus {
  notConfigured,
  current,
  available,
  unavailable,
  rateLimited,
  failed,
}

class UpdateResult {
  const UpdateResult(this.status, {this.version});
  final UpdateStatus status;
  final String? version;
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
      return UpdateResult(UpdateStatus.available, version: version);
    }
    if (candidate[i] < installed[i]) {
      break;
    }
  }
  return const UpdateResult(UpdateStatus.current);
}

/// Manual, read-only release discovery; never downloads or launches an installer.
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
      'NovaLink/$installedVersion',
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
