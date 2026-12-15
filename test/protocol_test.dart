import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/protocol.dart';

void main() {
  test('encodes and decodes a jog request in the specified format', () {
    const wire = '{"id":7,"cmd":"jog","args":{"axis":"x","delta":5}}';
    final request = decodeMessage(wire) as MachineRequest;
    expect(request.id, 7);
    expect(request.command, MachineCommand.jog);
    expect(request.args, {'axis': 'x', 'delta': 5});
    expect(encodeMessage(request), wire);
  });

  test('distinguishes replies, errors and unsolicited events', () {
    final success =
        decodeMessage('{"id":7,"ok":true,"data":{}}') as MachineReply;
    expect(success.error, isNull);
    final failure = decodeMessage(
      '{"id":7,"ok":false,"error":"LIMIT_REACHED"}',
    ) as MachineReply;
    expect(failure.error, MachineError.limitReached);
    expect(
      encodeMessage(failure),
      '{"id":7,"ok":false,"error":"LIMIT_REACHED"}',
    );
    final event = decodeMessage(
      '{"event":"position","data":{"x":220,"y":250}}',
    ) as MachineEvent;
    expect(event.type, MachineEventType.position);
    expect(event.data, {'x': 220, 'y': 250});
  });

  test('rejects nonmessages and safely classifies new event/error codes', () {
    expect(() => decodeMessage('[]'), throwsFormatException);
    expect(() => decodeMessage('{"ok":false}'), throwsFormatException);
    expect(() => decodeMessage('starting up'), throwsFormatException);
    expect(
      (decodeMessage('{"event":"new_event","data":{}}') as MachineEvent).type,
      MachineEventType.unknown,
    );
    expect(MachineError.parse('NEW_ERROR'), MachineError.unknown);
  });
}
