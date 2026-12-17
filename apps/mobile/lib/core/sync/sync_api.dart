import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// The Spindle server, as the phone sees it.
class SyncApi {
  SyncApi({required this.origin, required this.token, http.Client? client})
      : _client = client ?? http.Client();

  final String origin;
  final String token;
  final http.Client _client;

  static const _timeout = Duration(seconds: 30);

  Map<String, String> get _auth => {'Authorization': 'Bearer $token'};

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$origin$path').replace(queryParameters: query);

  static String normalizeOrigin(String raw) {
    var value = raw.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (!value.contains('://')) value = 'https://$value';
    return value;
  }

  Never _fail(http.Response response) {
    var message = response.body;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['error'] != null) message = '${decoded['error']}';
    } on FormatException {
      // Not JSON; the raw body is the message.
    }
    throw SyncHttpException(response.statusCode, message);
  }

  Future<Map<String, dynamic>> _json(http.Response response) async {
    if (response.statusCode < 200 || response.statusCode >= 300) _fail(response);
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  /// Exchanges a six-digit pairing code for this phone's own token.
  static Future<String> claim(String origin, String code, {String deviceName = 'phone', http.Client? client}) async {
    final c = client ?? http.Client();
    final response = await c
        .post(
          Uri.parse('${normalizeOrigin(origin)}/v1/pair/claim'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'code': code.trim(), 'deviceName': deviceName}),
        )
        .timeout(_timeout);
    if (response.statusCode != 200) {
      var message = 'pairing failed (${response.statusCode})';
      try {
        message = (jsonDecode(response.body) as Map)['error'] as String? ?? message;
      } on Object {
        // keep the generic message
      }
      throw SyncHttpException(response.statusCode, message);
    }
    return (jsonDecode(response.body) as Map)['token'] as String;
  }

  Future<Map<String, dynamic>> push(List<Map<String, Object?>> changes) async {
    final response = await _client
        .post(
          _uri('/v1/sync/push'),
          headers: {..._auth, 'Content-Type': 'application/json'},
          body: jsonEncode({'changes': changes}),
        )
        .timeout(_timeout);
    return _json(response);
  }

  Future<Map<String, dynamic>> pull(int since, {int limit = 500}) async {
    final response = await _client
        .get(_uri('/v1/sync/pull', {'since': '$since', 'limit': '$limit'}), headers: _auth)
        .timeout(_timeout);
    return _json(response);
  }

  Future<void> uploadReceipt(String uid, File file) async {
    final bytes = await file.readAsBytes();
    final response = await _client
        .put(
          _uri('/v1/receipts/${Uri.encodeComponent(uid)}'),
          headers: {..._auth, 'Content-Type': mimeFor(file.path, bytes)},
          body: bytes,
        )
        .timeout(const Duration(minutes: 2));
    if (response.statusCode < 200 || response.statusCode >= 300) _fail(response);
  }

  /// Null when the server has no photo for this slip.
  Future<Uint8List?> downloadReceipt(String uid) async {
    final response = await _client
        .get(_uri('/v1/receipts/${Uri.encodeComponent(uid)}'), headers: _auth)
        .timeout(const Duration(minutes: 2));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) _fail(response);
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> googleStatus() async =>
      _json(await _client.get(_uri('/v1/google/status'), headers: _auth).timeout(_timeout));

  /// A one-time Google sign-in link, opened in the browser.
  Future<String> googleConnectUrl() async {
    final body = await _json(
      await _client.post(_uri('/v1/google/connect'), headers: _auth).timeout(_timeout),
    );
    return body['url'] as String;
  }

  Future<void> disconnectGoogle(String accountId) async {
    await _json(
      await _client
          .delete(_uri('/v1/google/accounts/${Uri.encodeComponent(accountId)}'), headers: _auth)
          .timeout(_timeout),
    );
  }

  Future<void> refreshGoogle() async {
    await _json(await _client.post(_uri('/v1/google/sync'), headers: _auth).timeout(_timeout));
  }

  Future<Map<String, dynamic>> accountantStatus() async =>
      _json(await _client.get(_uri('/v1/accountant/status'), headers: _auth).timeout(_timeout));

  Future<List<String>> sendToAccountant(List<String> uids) async {
    final body = await _json(
      await _client
          .post(
            _uri('/v1/accountant/send'),
            headers: {..._auth, 'Content-Type': 'application/json'},
            body: jsonEncode({'uids': uids}),
          )
          .timeout(_timeout),
    );
    return (body['queued'] as List).cast<String>();
  }

  /// The WhatsApp QR as PNG bytes, or null when the desk is already linked.
  Future<Uint8List?> deskQr() async {
    final response = await _client.get(_uri('/v1/accountant/qr'), headers: _auth).timeout(_timeout);
    if (response.statusCode == 200 && (response.headers['content-type'] ?? '').startsWith('image/')) {
      return response.bodyBytes;
    }
    if (response.statusCode == 200) return null;
    _fail(response);
  }

  static String mimeFor(String path, List<int> bytes) {
    if (bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50) return 'image/png';
    if (bytes.length > 4 && bytes[0] == 0x25 && bytes[1] == 0x50) return 'application/pdf';
    if (bytes.length > 12 && bytes[8] == 0x57 && bytes[9] == 0x45) return 'image/webp';
    final lower = path.toLowerCase();
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }
}

class SyncHttpException implements Exception {
  SyncHttpException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'HTTP $status: $message';
}
