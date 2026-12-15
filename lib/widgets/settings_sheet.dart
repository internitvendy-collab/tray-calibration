// Edits only tray count and pickup padding, as confirmed by the machine.

import 'package:flutter/services.dart';

import '../data/models.dart';
import '../state/session.dart';
import 'material.dart';
import 'notice.dart';

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.session, required this.config});

  final Session session;
  final MachineConfig config;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final _form = GlobalKey<FormState>();
  late final _count = TextEditingController(text: '${widget.config.trayCount}');
  late final _padding = TextEditingController(text: '${widget.config.padding}');
  var _submitted = false;

  void _stepCount(int delta) {
    final current = int.tryParse(_count.text.trim(), radix: 10) ?? 1;
    final next = (current + delta).clamp(1, 9999);
    HapticFeedback.selectionClick();
    _count.text = '$next';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _submitted = true);
    final saved = await widget.session.saveSettings(
      int.parse(_count.text.trim(), radix: 10),
      num.parse(_padding.text.trim()),
    );
    if (mounted && saved) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _count.dispose();
    _padding.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final editable = session.canOperate;
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: colors.outlineVariant,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.tune_rounded,
                        color: colors.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Tray settings',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _count,
                        enabled: editable,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Number of trays',
                        ),
                        validator: (value) {
                          final count = int.tryParse(
                            value?.trim() ?? '',
                            radix: 10,
                          );
                          return count != null && count > 0
                              ? null
                              : 'Enter at least one tray.';
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Decrease tray count',
                      onPressed: editable ? () => _stepCount(-1) : null,
                      icon: const Icon(Icons.remove),
                    ),
                    const SizedBox(width: 4),
                    IconButton.outlined(
                      tooltip: 'Increase tray count',
                      onPressed: editable ? () => _stepCount(1) : null,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _padding,
                  enabled: editable,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: InputDecoration(
                    labelText: 'Pickup padding',
                    suffixText: widget.config.unit,
                    helperText: 'Extra buffer space at pickup.',
                  ),
                  validator: (value) {
                    final padding = num.tryParse(value?.trim() ?? '');
                    return padding != null && padding.isFinite && padding >= 0
                        ? null
                        : 'Enter a distance of zero or more.';
                  },
                ),
                if (_submitted && session.error != null) ...[
                  const SizedBox(height: 12),
                  Notice(message: session.error!, isError: true),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: editable ? _save : null,
                  child: const Text('Save settings'),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
