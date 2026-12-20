import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/links/line_frames.dart';

void main() {
  test(
    'writes exactly one LF and preserves split UTF-8 and coalesced lines',
    () async {
      const first = '{"unit":"\u00b0"}';
      const second = '{"id":2,"ok":true,"data":{}}';
      final bytes = encodeLineFrame(first);
      expect(bytes, utf8.encode('$first\n'));
      final split = bytes.indexOf(0xc2) + 1;
      final frames = decodeLineFrames(
        Stream.fromIterable([
          bytes.sublist(0, split),
          [...bytes.sublist(split, bytes.length - 1), 13],
          [10, 10, ...encodeLineFrame(second)],
        ]),
      );
      expect(await frames.toList(), [first, second]);
    },
  );

  test(
    'drops malformed and oversized input but still emits complete objects',
    () async {
      final frames = decodeLineFrames(
        Stream.fromIterable([
          [0xff, 10, ...utf8.encode('123456789')],
          [10, ...utf8.encode('{}\n  \n{}')],
        ]),
        maxFrameBytes: 8,
      );
      expect(await frames.toList(), ['{}', '{}']);
    },
  );

  test('accepts a complete JSON object without a newline', () async {
    final frames = decodeLineFrames(
      Stream.fromIterable([
        utf8.encode('{"id":1,"ok":true,"data":'),
        utf8.encode('{"x":5}}'),
      ]),
    );
    expect(await frames.toList(), ['{"id":1,"ok":true,"data":{"x":5}}']);
  });

  test(
    'accepts no-newline JSON after boot text and braces inside strings',
    () async {
      final frames = decodeLineFrames(
        Stream.fromIterable([
          utf8.encode('booting {"id":1,"data":{"text":"a } b"}'),
          utf8.encode('}{"id":2,"ok":true,"data":{}}'),
        ]),
      );
      expect(await frames.toList(), [
        '{"id":1,"data":{"text":"a } b"}}',
        '{"id":2,"ok":true,"data":{}}',
      ]);
    },
  );

  test('emits no-newline JSON from a live broadcast stream', () async {
    final controller = StreamController<List<int>>.broadcast();
    final frames = <String>[];
    final subscription = decodeLineFrames(controller.stream).listen(frames.add);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    controller.add(utf8.encode('{"id":1,"ok":true,"data":{"unit":"mm"}}'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(frames, ['{"id":1,"ok":true,"data":{"unit":"mm"}}']);
    await controller.close();
    await subscription.cancel();
  });

  test('does not append a second LF when message already ends with LF', () {
    expect(encodeLineFrame('P\n'), utf8.encode('P\n'));
    expect(encodeLineFrame('x+5.0'), utf8.encode('x+5.0\n'));
  });

  test('splits a BLE frame into ordered chunks', () {
    final bytes = encodeLineFrame('{"id":1,"cmd":"get_config","args":{}}');
    final chunks = chunkBytes(bytes, 20);
    expect(chunks.expand((chunk) => chunk), bytes);
    expect(chunks.every((chunk) => chunk.length <= 20), isTrue);
    expect(chunks.length, greaterThan(1));
  });
}
