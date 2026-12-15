// Defines the JSON messages shared by all three connection types.

import 'dart:convert';

import 'models.dart';

enum MachineCommand {
  pair('pair'),
  auth('auth'),
  getConfig('get_config'),
  saveSettings('save_settings'),
  jog('jog'),
  goTo('goto'),
  stop('stop'),
  savePoint('save_point'),
  test('test'),
  ping('ping'),
  home('home'),
  rfid('rfid');

  const MachineCommand(this.wire);
  final String wire;
}

enum MachineEventType {
  position('position'),
  busy('busy'),
  testProgress('test_progress'),
  testDone('test_done'),
  unknown('');

  const MachineEventType(this.wire);
  final String wire;
}

enum MachineError implements Exception {
  badPin('BAD_PIN'),
  badToken('BAD_TOKEN'),
  busy('BUSY'),
  limitReached('LIMIT_REACHED'),
  notSet('NOT_SET'),
  hardware('HARDWARE'),
  notHomed('NOT_HOMED'),
  accessDenied('ACCESS_DENIED'),
  unknownCommand('UNKNOWN_COMMAND'),
  unknown('');

  const MachineError(this.wire);
  final String wire;

  static MachineError parse(String wire) =>
      values.firstWhere((error) => error.wire == wire, orElse: () => unknown);
}

sealed class MachineMessage {
  const MachineMessage();
}

class MachineRequest extends MachineMessage {
  const MachineRequest(this.id, this.command, [this.args = const {}]);

  final int id;
  final MachineCommand command;
  final JsonMap args;
}

class MachineReply extends MachineMessage {
  const MachineReply.success(this.id, [this.data = const {}]) : error = null;
  const MachineReply.failure(this.id, MachineError this.error)
    : data = const {};

  final int id;
  final JsonMap data;
  final MachineError? error;
}

class MachineEvent extends MachineMessage {
  const MachineEvent(this.type, this.data);

  final MachineEventType type;
  final JsonMap data;
}

String encodeMessage(MachineMessage message) => jsonEncode(switch (message) {
  MachineRequest(:final id, :final command, :final args) => {
    'id': id,
    'cmd': command.wire,
    'args': args,
  },
  MachineReply(:final id, :final data, :final error) => {
    'id': id,
    'ok': error == null,
    if (error == null) 'data': data else 'error': error.wire,
  },
  MachineEvent(:final type, :final data) => {'event': type.wire, 'data': data},
});

MachineMessage decodeMessage(String text) {
  final Object? json = jsonDecode(text);
  switch (json) {
    case {
      'id': final int id,
      'cmd': final String name,
      'args': final JsonMap args,
    }:
      final command = MachineCommand.values.where((item) => item.wire == name);
      if (command.isNotEmpty) return MachineRequest(id, command.first, args);
    case {'id': final int id, 'ok': true, 'data': final JsonMap data}:
      return MachineReply.success(id, data);
    case {'id': final int id, 'ok': false, 'error': final String error}:
      return MachineReply.failure(id, MachineError.parse(error));
    case {'event': final String name, 'data': final JsonMap data}:
      final type = MachineEventType.values.firstWhere(
        (item) => item.wire == name,
        orElse: () => MachineEventType.unknown,
      );
      return MachineEvent(type, data);
  }
  throw const FormatException('Invalid machine message');
}
