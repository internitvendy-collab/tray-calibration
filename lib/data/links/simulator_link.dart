// Connects the shared protocol to the in-app simulator.

import 'dart:async';

import '../protocol.dart';
import '../simulator.dart';
import 'machine_link.dart';

class SimulatorLink implements MachineLink {
  SimulatorLink(this._simulator);

  final Simulator _simulator;
  final _incoming = StreamController<String>.broadcast();
  SimulatorConnection? _connection;
  StreamSubscription<MachineMessage>? _messages;

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {
    final connection = _connection = _simulator.open();
    _messages = connection.messages.listen((message) {
      _incoming.add(encodeMessage(message));
    });
  }

  @override
  Future<void> send(String message) async {
    final connection = _connection;
    if (connection == null) throw LinkIssue.disconnected;
    final request = decodeMessage(message);
    if (request is MachineRequest) connection.send(request);
  }

  @override
  Future<void> disconnect() async {
    final connection = _connection;
    _connection = null;
    await _messages?.cancel();
    await connection?.close();
    await _incoming.close();
  }
}
