import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/machine_client.dart';
import 'package:vendroid_calibration/data/protocol.dart';

import 'support/fakes.dart';

void main() {
  test('correlates out-of-order replies while delivering events', () async {
    final link = ScriptedLink();
    final client = MachineClient(link);
    addTearDown(client.close);
    await client.connect();

    final first = client.request(MachineCommand.getConfig);
    final second = client.request(MachineCommand.ping);
    final event = client.events.first;
    link.reply(link.sent.last, {'reply': 'second'});
    link.emit(const MachineEvent(MachineEventType.position, {'x': 2, 'y': 7}));
    link.reply(link.sent.first, {'reply': 'first'});

    expect(await second, {'reply': 'second'});
    expect(await first, {'reply': 'first'});
    expect((await event).data, {'x': 2, 'y': 7});
  });

  test('fails pending requests promptly when the transport closes', () async {
    final link = ScriptedLink();
    final client = MachineClient(link);
    addTearDown(client.close);
    await client.connect();

    final lost = client.losses.first;
    final pending = expectLater(
      client.request(MachineCommand.getConfig),
      throwsA(LinkIssue.disconnected),
    );
    await link.disconnect();
    await lost;
    await pending;
    expect(client.isOpen, isFalse);
  });
}
