// Frames serial and BLE JSON as UTF-8 text, accepting LF lines or complete objects.

import 'dart:convert';
import 'dart:math';

List<int> encodeLineFrame(String message) =>
    utf8.encode(message.endsWith('\n') ? message : '$message\n');

Stream<String> decodeLineFrames(
  Stream<List<int>> chunks, {
  int maxFrameBytes = 256 * 1024,
}) async* {
  final buffer = <int>[];
  await for (final chunk in chunks) {
    buffer.addAll(chunk);
    while (true) {
      final newline = buffer.indexOf(10);
      if (newline >= 0) {
        final line = buffer.sublist(0, newline);
        buffer.removeRange(0, newline + 1);
        final text = _decodeLine(line);
        if (text != null) yield text;
        continue;
      }
      final object = _completeJsonObject(buffer);
      if (object == null) break;
      final bytes = buffer.sublist(object.start, object.end + 1);
      buffer.removeRange(0, object.end + 1);
      final text = _decode(bytes);
      if (text != null) yield text;
    }
    if (buffer.length >= maxFrameBytes) buffer.clear();
  }
}

String? _decodeLine(List<int> bytes) {
  final end = bytes.isNotEmpty && bytes.last == 13
      ? bytes.length - 1
      : bytes.length;
  return _decode(bytes.sublist(0, end));
}

String? _decode(List<int> bytes) {
  if (bytes.isEmpty) return null;
  try {
    final text = utf8.decode(bytes);
    return text.trim().isEmpty ? null : text;
  } on FormatException {
    return null;
  }
}

({int start, int end})? _completeJsonObject(List<int> bytes) {
  var start = -1;
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var index = 0; index < bytes.length; index++) {
    final byte = bytes[index];
    if (start < 0) {
      if (byte == 0x7b) {
        start = index;
        depth = 1;
      }
      continue;
    }
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (byte == 0x5c) {
        escaped = true;
      } else if (byte == 0x22) {
        inString = false;
      }
      continue;
    }
    if (byte == 0x22) {
      inString = true;
    } else if (byte == 0x7b) {
      depth++;
    } else if (byte == 0x7d) {
      depth--;
      if (depth == 0) return (start: start, end: index);
    }
  }
  return null;
}

List<List<int>> chunkBytes(List<int> bytes, int maxChunk) {
  if (maxChunk <= 0) throw ArgumentError.value(maxChunk, 'maxChunk');
  return [
    for (var start = 0; start < bytes.length; start += maxChunk)
      bytes.sublist(start, min(start + maxChunk, bytes.length)),
  ];
}
