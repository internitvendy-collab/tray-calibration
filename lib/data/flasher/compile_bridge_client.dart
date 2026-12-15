// Talks to the optional local PC `compile_bridge.py` service so arbitrary
// user-edited `.ino` C++ code can be compiled into a `.hex` (and optionally
// flashed over a PC COM port) right from the app.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class BridgeHealth {
  const BridgeHealth({
    required this.ok,
    required this.arduinoCliAvailable,
    required this.avrCoreInstalled,
    required this.ports,
    this.error,
  });

  final bool ok;
  final bool arduinoCliAvailable;
  final bool avrCoreInstalled;
  final List<String> ports;
  final String? error;
}

class CompileResult {
  const CompileResult({
    required this.ok,
    this.hex,
    this.programBytes,
    required this.log,
  });

  final bool ok;
  final String? hex;
  final int? programBytes;
  final String log;
}

class CompileBridgeClient {
  CompileBridgeClient({HttpClient Function()? createHttp})
    : _createHttp = createHttp ?? HttpClient.new;

  final HttpClient Function() _createHttp;

  Uri _endpoint(String baseUrl, String path) {
    var normalized = baseUrl.trim();
    if (!normalized.startsWith('http://') &&
        !normalized.startsWith('https://')) {
      normalized = 'http://$normalized';
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return Uri.parse('$normalized$path');
  }

  Future<BridgeHealth> health(String baseUrl) async {
    try {
      final response = await _requestJson('GET', _endpoint(baseUrl, '/health'));
      return BridgeHealth(
        ok: response['ok'] == true,
        arduinoCliAvailable: response['arduino_cli'] == true,
        avrCoreInstalled: response['avr_core'] == true,
        ports: [
          if (response['ports'] case final List<Object?> items)
            for (final item in items)
              if (item is String) item,
        ],
      );
    } on Exception catch (error) {
      return BridgeHealth(
        ok: false,
        arduinoCliAvailable: false,
        avrCoreInstalled: false,
        ports: const [],
        error: '$error',
      );
    }
  }

  Future<CompileResult> compile({
    required String baseUrl,
    required String sketchSource,
    String fqbn = 'arduino:avr:nano',
  }) async {
    final response = await _requestJson(
      'POST',
      _endpoint(baseUrl, '/compile'),
      body: {'sketch': sketchSource, 'fqbn': fqbn},
      timeout: const Duration(seconds: 60),
    );
    return CompileResult(
      ok: response['ok'] == true,
      hex: response['hex'] is String ? response['hex'] as String : null,
      programBytes: response['size'] is int ? response['size'] as int : null,
      log: response['log'] is String ? response['log'] as String : '',
    );
  }

  Future<CompileResult> flashViaPc({
    required String baseUrl,
    required String sketchSource,
    required String port,
    String fqbn = 'arduino:avr:nano',
  }) async {
    final response = await _requestJson(
      'POST',
      _endpoint(baseUrl, '/flash'),
      body: {'sketch': sketchSource, 'port': port, 'fqbn': fqbn},
      timeout: const Duration(seconds: 90),
    );
    return CompileResult(
      ok: response['ok'] == true,
      log: response['log'] is String ? response['log'] as String : '',
    );
  }

  Future<Map<String, Object?>> _requestJson(
    String method,
    Uri uri, {
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = _createHttp()..connectionTimeout = timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (body != null) {
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(timeout);
      final raw = await utf8.decoder.bind(response).join().timeout(timeout);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) return decoded;
      throw const FormatException('Invalid JSON from compiler bridge.');
    } finally {
      client.close(force: true);
    }
  }
}
