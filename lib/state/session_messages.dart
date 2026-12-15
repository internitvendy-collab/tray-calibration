// Translates controller errors into instructions for the user.

import '../data/links/machine_link.dart';
import '../data/protocol.dart';

String machineMessage(Object error) => switch (error) {
  MachineError.badPin => 'That PIN did not match. Check it and try again.',
  MachineError.badToken => 'Reconnect and enter the machine PIN.',
  MachineError.busy =>
    'The machine is busy. Wait for it to finish or press STOP.',
  MachineError.limitReached => 'That position is outside the allowed range.',
  MachineError.notSet => 'Save a position for this point first.',
  MachineError.hardware => 'The machine reported a problem. Check the machine.',
  MachineError.notHomed =>
    'The machine is not homed. Press Home first, then continue.',
  MachineError.accessDenied =>
    'The machine rejected the password. Check the auth password and try again.',
  MachineError.unknownCommand =>
    'This hardware cannot run that action on its firmware.',
  LinkIssue.timeout =>
    'The machine did not confirm the action. Check the connection.',
  FormatException() => 'The machine sent information this app could not read.',
  _ => 'The machine could not complete the action. Try again.',
};
