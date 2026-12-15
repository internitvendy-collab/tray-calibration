import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/flasher/compile_bridge_client.dart';

void main() {
  test(
    'CompileBridgeClient checks health and compiles sketches over HTTP',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final path = request.uri.path;
        final body = await utf8.decoder.bind(request).join();
        if (path == '/health') {
          request.response
            ..statusCode = 200
            ..write(
              jsonEncode({
                'ok': true,
                'arduino_cli': true,
                'avr_core': true,
                'ports': ['COM11'],
              }),
            );
        } else if (path == '/compile') {
          final json = jsonDecode(body) as Map<String, Object?>;
          expect(json['fqbn'], 'arduino:avr:nano');
          request.response
            ..statusCode = 200
            ..write(
              jsonEncode({
                'ok': true,
                'hex': ':0400000001020304F2\n:00000001FF\n',
                'size': 31,
                'log': 'Compiled cleanly',
              }),
            );
        }
        await request.response.close();
      });

      final client = CompileBridgeClient();
      final baseUrl = '127.0.0.1:${server.port}';
      final health = await client.health(baseUrl);
      expect(health.ok, isTrue);
      expect(health.ports, ['COM11']);

      final compiled = await client.compile(
        baseUrl: baseUrl,
        sketchSource: 'void setup(){} void loop(){}',
      );
      expect(compiled.ok, isTrue);
      expect(compiled.hex, contains(':00000001FF'));
    },
  );
}
