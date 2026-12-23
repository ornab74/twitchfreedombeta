import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Bounded HTTPS control client. Tokens only travel in the Authorization header.
final class CloudStudioClient {
  CloudStudioClient({required String baseUrl, required this.token})
    : baseUri = _validatedBase(baseUrl);
  final Uri baseUri;
  final String token;
  static Uri _validatedBase(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const FormatException(
        'Use your HTTPS studio origin, such as https://studio.example.com.',
      );
    }
    return uri;
  }

  static String safeId(String id) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id)) {
      throw const FormatException('Invalid stream or device identifier.');
    }
    return id;
  }

  Future<Map<String, Object?>> request(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    if (token.isEmpty ||
        token.length > 512 ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(token)) {
      throw const FormatException('Enter a valid cloud studio access token.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.openUrl(method, baseUri.replace(path: path));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        if (bytes.length > 64 * 1024) {
          throw const FormatException('Control request is too large.');
        }
        request.headers.contentType = ContentType.json;
        request.add(bytes);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        if (bytes.length + chunk.length > 512 * 1024) {
          throw const FormatException('Cloud response exceeds the size limit.');
        }
        bytes.addAll(chunk);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Cloud studio request rejected (HTTP ${response.statusCode}).',
        );
      }
      if (bytes.isEmpty) return <String, Object?>{};
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('Invalid cloud studio response.');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, Object?>> analyzeClip(
    String streamId,
    Uint8List bytes,
    String mimeType, {
    required bool consented,
  }) async {
    if (!consented) {
      throw StateError('Explicit media upload consent is required.');
    }
    if (bytes.isEmpty ||
        bytes.length > 4 * 1024 * 1024 ||
        !const <String>{
          'video/mp4',
          'video/webm',
          'audio/wav',
          'audio/mpeg',
        }.contains(mimeType)) {
      throw const FormatException(
        'Choose an MP4, WebM, WAV, or MP3 clip of at most 4 MiB.',
      );
    }
    if (token.isEmpty ||
        token.length > 512 ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(token)) {
      throw const FormatException('Enter a valid cloud studio access token.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.postUrl(
        baseUri.replace(path: '/v1/streams/${safeId(streamId)}/monitor/clef'),
      );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set('X-Media-Consent', 'yes');
      request.headers.contentType = ContentType.parse(mimeType);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final body = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        if (body.length + chunk.length > 64 * 1024) {
          throw const FormatException(
            'Analysis response exceeds its size limit.',
          );
        }
        body.addAll(chunk);
      }
      if (response.statusCode == 503) {
        throw StateError('Clef is not configured on this cloud instance.');
      }
      if (response.statusCode == 429) {
        throw StateError(
          'Analysis limit reached. Wait before uploading another clip.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Cloud analysis rejected (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(utf8.decode(body));
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('Invalid analysis response.');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, Object?>> createStream(String name) =>
      request('POST', '/v1/streams', <String, Object?>{'name': name});
  Future<Map<String, Object?>> registerDevice(String streamId, String name) =>
      request(
        'POST',
        '/v1/streams/${safeId(streamId)}/devices',
        <String, Object?>{
          'name': name,
          'role': 'publisher',
          'ttl_seconds': 3600,
        },
      );
}
