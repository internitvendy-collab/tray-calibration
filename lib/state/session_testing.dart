// Tracks only the test progress and outcomes reported by the controller.

part of 'session.dart';

class TrayResult {
  const TrayResult({required this.passed, this.failure});

  final bool passed;
  final String? failure;
}

class _TrayRun {
  _TrayRun(this.tray, this.total);

  final int? tray;
  final int total;
  final earlyEvents = <MachineEvent>[];
  final reported = <int>{};
  var accepted = false;

  bool includes(int number) =>
      tray == number || (tray == null && number > 0 && number <= total);
}

extension TrayTesting on Session {
  bool get canTestSelected =>
      canOperate &&
      _selectedPoint?.tray != null &&
      (_config?.points.containsKey(_selectedPoint) == true || !caps.canSave);

  String? get testSelectedDisabledReason {
    if (!canOperate || canTestSelected) return null;
    if (_selectedPoint?.tray == null) return 'Select a tray first';
    if (caps.canSave && _config?.points.containsKey(_selectedPoint) != true) {
      return 'Save this tray position first';
    }
    return null;
  }

  TrayResult? trayResult(PointId? point) => _trayResults[point?.tray];

  ({String message, bool failed})? get testNotice {
    final run = _testRun;
    if (run == null) return _testSummary;
    final tray = run.tray;
    return (
      message: tray != null
          ? 'Testing tray $tray...'
          : 'Testing trays: ${run.reported.length} of ${run.total} finished.',
      failed: false,
    );
  }

  Future<bool> testSelectedTray() async =>
      canTestSelected && await _startTest(_selectedPoint!.tray);

  Future<bool> testAllTrays() => _startTest(null);

  Future<bool> _startTest(int? tray) async {
    final config = _config;
    if (!canOperate || config == null) return false;
    if (!caps.canTest) return false;
    final run = _TrayRun(tray, tray == null ? config.trayCount : 1);
    final started = await _operate(
      MachineCommand.test,
      {'tray': tray ?? 'all'},
      timeout: _timeoutFor(MachineCommand.test, tray: tray),
      beforeSend: () {
        _testRun = run;
        _testSummary = null;
      },
      onReply: (_) {
        if (!identical(_testRun, run)) return;
        _trayResults.removeWhere((number, _) => run.includes(number));
        run.accepted = true;
        for (final event in run.earlyEvents) {
          _onTestEvent(event);
        }
        run.earlyEvents.clear();
      },
    );
    if (!started && identical(_testRun, run)) {
      _testRun = null;
      _notify();
    }
    return started;
  }

  void _onTestEvent(MachineEvent event) {
    final run = _testRun;
    if (run == null) return;
    if (!run.accepted) {
      // Some devices can report progress before acknowledging the command.
      run.earlyEvents.add(event);
      return;
    }
    switch (event) {
      case MachineEvent(
            type: MachineEventType.testProgress,
            data: {'tray': final int number, 'ok': final bool passed},
          )
          when run.includes(number):
        final code = event.data['error'];
        final result = TrayResult(
          passed: passed,
          failure: passed
              ? null
              : machineMessage(
                  code is String
                      ? MachineError.parse(code)
                      : MachineError.unknown,
                ),
        );
        _trayResults[number] = result;
        run.reported.add(number);
        if (_bridge case final StoreBackedBridge bridge) {
          bridge.recordTest(
            number,
            TrayRecord(passed: result.passed, failure: result.failure),
          );
        }
      case MachineEvent(
            type: MachineEventType.testDone,
            data: {'passed': final int passed, 'failed': final int failed},
          )
          when passed >= 0 && failed >= 0:
        _testRun = null;
        _testSummary = (
          message: 'Test complete: $passed passed, $failed failed.',
          failed: failed > 0,
        );
        if (_bridge case final StoreBackedBridge bridge) {
          bridge.recordSummary(_testSummary!);
        }
      default:
        return;
    }
    _notify();
  }

  void _clearTests() {
    _testRun = null;
    _testSummary = null;
    _trayResults.clear();
  }
}
