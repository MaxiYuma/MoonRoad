import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'update_service.dart';

/// GitHub may redirect the asset to a time-limited CDN URL. No arbitrary host,
/// credentials, insecure transport, or nonstandard port is accepted.
bool allowedAssetRedirect(Uri uri) =>
    uri.scheme == 'https' && uri.userInfo.isEmpty && !uri.hasFragment &&
    uri.port == 443 &&
    const {'release-assets.githubusercontent.com', 'objects.githubusercontent.com'}
        .contains(uri.host);

class DownloadedUpdate {
  DownloadedUpdate(this.file, this.asset);
  final File file;
  final UpdateAsset asset;

  Future<bool> verify() async =>
      await file.length() == asset.size &&
      (await sha256.bind(file.openRead()).first).toString() == asset.sha256;

  Future<void> remove() async {
    try {
      await file.parent.delete(recursive: true);
    } catch (_) { /* A later OS temp cleanup may remove the file. */ }
  }
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

/// One download, no execution. Cancellation closes the HTTP connection and
/// deletes incomplete files. File length and digest must both match metadata.
class UpdateDownload {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..autoUncompress = false;
  bool _cancelled = false;
  bool _started = false;

  void cancel() {
    _cancelled = true;
    _client.close(force: true);
  }

  void _check() {
    if (_cancelled) throw const UpdateCancelled();
  }

  Future<DownloadedUpdate> run(UpdateAsset asset, void Function(int, int) progress) async {
    if (_started) throw StateError('Download already started');
    _started = true;
    Directory? directory;
    IOSink? sink;
    var success = false;
    final deadline = Timer(const Duration(minutes: 15), () => _client.close(force: true));
    try {
      _check();
      directory = await Directory.systemTemp.createTemp('MoonRoad-update-');
      final file = File('${directory.path}${Platform.pathSeparator}${asset.name}');
      var uri = asset.url;
      HttpClientResponse? response;
      for (var i = 0; i < 5; i++) {
        _check();
        final request = await _client.getUrl(uri);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'MoonRoad updater');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        final candidate = await request.close().timeout(const Duration(seconds: 30));
        if (candidate.statusCode == 200) {
          response = candidate;
          break;
        }
        if (!const {301, 302, 303, 307, 308}.contains(candidate.statusCode)) {
          throw const FormatException('Asset HTTP status');
        }
        final location = candidate.headers.value(HttpHeaders.locationHeader);
        if (location == null) throw const FormatException('Missing redirect');
        final next = uri.resolve(location);
        if (!allowedAssetRedirect(next)) throw const FormatException('Untrusted redirect');
        // Do not drain an unbounded redirect body from a remote endpoint.
        var redirectBytes = 0;
        await for (final chunk in candidate.timeout(const Duration(seconds: 10))) {
          redirectBytes += chunk.length;
          if (redirectBytes > 64 * 1024) {
            throw const FormatException('Redirect response too large');
          }
        }
        uri = next;
      }
      if (response == null || (response.contentLength != -1 && response.contentLength != asset.size)) {
        throw const FormatException('Unexpected asset length or redirect');
      }
      sink = file.openWrite();
      var count = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        _check();
        count += chunk.length;
        if (count > asset.size) throw const FormatException('Asset too large');
        sink.add(chunk);
        // Bound pending write buffers instead of accumulating the entire file.
        await sink.flush();
        progress(count, asset.size);
      }
      await sink.close();
      sink = null;
      _check();
      final result = DownloadedUpdate(file, asset);
      if (count != asset.size || !await result.verify()) {
        throw const FormatException('Asset integrity mismatch');
      }
      _check();
      success = true;
      return result;
    } catch (_) {
      if (_cancelled) throw const UpdateCancelled();
      rethrow;
    } finally {
      deadline.cancel();
      _client.close(force: true);
      if (sink != null) {
        try { await sink.close(); } catch (_) {}
      }
      if (!success && directory != null) {
        try { await directory.delete(recursive: true); } catch (_) {}
      }
    }
  }
}
