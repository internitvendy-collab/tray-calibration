// Parses, patches, and re-encodes Intel HEX flash images for AVR microcontrollers.

import 'dart:math' as math;
import 'dart:typed_data';

class IntelHexImage {
  IntelHexImage._(this.bytes);

  final Uint8List bytes;

  int get length => bytes.length;

  factory IntelHexImage.parse(String source) {
    final chunks = <({int address, List<int> data})>[];
    var upperAddress = 0;
    var sawEof = false;
    var maxEnd = 0;

    final lines = source.split(RegExp(r'\r?\n'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (!line.startsWith(':')) {
        throw FormatException('Intel HEX line ${i + 1} must start with ":"');
      }
      if (line.length < 11 || (line.length - 1) % 2 != 0) {
        throw FormatException('Malformed Intel HEX record on line ${i + 1}');
      }
      final raw = _decodeHexBytes(line.substring(1), i + 1);
      final count = raw[0];
      if (raw.length != count + 5) {
        throw FormatException('Byte count mismatch on Intel HEX line ${i + 1}');
      }
      var sum = 0;
      for (final value in raw) {
        sum = (sum + value) & 0xFF;
      }
      if (sum != 0) {
        throw FormatException('Checksum mismatch on Intel HEX line ${i + 1}');
      }

      final addr16 = (raw[1] << 8) | raw[2];
      final type = raw[3];
      final payload = raw.sublist(4, 4 + count);

      switch (type) {
        case 0x00:
          final address = upperAddress + addr16;
          chunks.add((address: address, data: payload));
          maxEnd = math.max(maxEnd, address + count);
        case 0x01:
          sawEof = true;
        case 0x02:
          if (count != 2) {
            throw FormatException(
              'Invalid extended segment address on line ${i + 1}',
            );
          }
          upperAddress = ((payload[0] << 8) | payload[1]) << 4;
        case 0x04:
          if (count != 2) {
            throw FormatException(
              'Invalid extended linear address on line ${i + 1}',
            );
          }
          upperAddress = ((payload[0] << 8) | payload[1]) << 16;
        case 0x03 || 0x05:
          // Start address records are execution hints, not flash data.
          break;
        default:
          throw FormatException(
            'Unsupported Intel HEX record type 0x${type.toRadixString(16)}',
          );
      }
      if (sawEof) break;
    }

    if (!sawEof) {
      throw const FormatException('Intel HEX file is missing an EOF record');
    }
    final image = Uint8List(maxEnd)..fillRange(0, maxEnd, 0xFF);
    for (final chunk in chunks) {
      image.setRange(
        chunk.address,
        chunk.address + chunk.data.length,
        chunk.data,
      );
    }
    return IntelHexImage._(image);
  }

  factory IntelHexImage.fromBytes(Uint8List bytes) =>
      IntelHexImage._(Uint8List.fromList(bytes));

  static List<int> _decodeHexBytes(String hex, int lineNumber) {
    final result = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      final parsed = int.tryParse(hex.substring(i, i + 2), radix: 16);
      if (parsed == null) {
        throw FormatException('Invalid hex digit on line $lineNumber');
      }
      result.add(parsed);
    }
    return result;
  }

  int readInt32Le(int byteOffset) {
    if (byteOffset < 0 || byteOffset + 4 > bytes.length) {
      throw RangeError.range(byteOffset, 0, bytes.length - 4, 'byteOffset');
    }
    return ByteData.sublistView(
      bytes,
      byteOffset,
      byteOffset + 4,
    ).getInt32(0, Endian.little);
  }

  void writeInt32Le(int byteOffset, int value) {
    if (byteOffset < 0 || byteOffset + 4 > bytes.length) {
      throw RangeError.range(byteOffset, 0, bytes.length - 4, 'byteOffset');
    }
    ByteData.sublistView(
      bytes,
      byteOffset,
      byteOffset + 4,
    ).setInt32(0, value, Endian.little);
  }

  List<Uint8List> toPages({int pageSize = 128}) {
    final pages = <Uint8List>[];
    for (var offset = 0; offset < bytes.length; offset += pageSize) {
      final page = Uint8List(pageSize)..fillRange(0, pageSize, 0xFF);
      final end = math.min(offset + pageSize, bytes.length);
      page.setRange(0, end - offset, bytes, offset);
      pages.add(page);
    }
    return pages;
  }

  String toHexString({int bytesPerLine = 16}) {
    final buffer = StringBuffer();
    var currentHigh = -1;
    for (var offset = 0; offset < bytes.length; offset += bytesPerLine) {
      final high = (offset >> 16) & 0xFFFF;
      if (high != currentHigh && high != 0) {
        currentHigh = high;
        buffer.writeln(
          _formatRecord(0, 0x04, [(high >> 8) & 0xFF, high & 0xFF]),
        );
      }
      final end = math.min(offset + bytesPerLine, bytes.length);
      final slice = bytes.sublist(offset, end);
      buffer.writeln(_formatRecord(offset & 0xFFFF, 0x00, slice));
    }
    buffer.writeln(':00000001FF');
    return buffer.toString();
  }

  static String _formatRecord(int address, int type, List<int> data) {
    final record = <int>[
      data.length,
      (address >> 8) & 0xFF,
      address & 0xFF,
      type,
      ...data,
    ];
    var sum = 0;
    for (final b in record) {
      sum = (sum + b) & 0xFF;
    }
    final checksum = (-sum) & 0xFF;
    final hex = StringBuffer(':');
    for (final b in record) {
      hex.write(b.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    hex.write(checksum.toRadixString(16).padLeft(2, '0').toUpperCase());
    return hex.toString();
  }
}
