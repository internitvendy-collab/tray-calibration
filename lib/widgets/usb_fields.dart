// Presents detected USB devices and the controller's serial baud rate.

import '../state/session.dart';
import 'material.dart';
import 'notice.dart';

class UsbFields extends StatelessWidget {
  const UsbFields({
    super.key,
    required this.session,
    required this.selected,
    required this.baud,
    required this.enabled,
    required this.onSelect,
  });

  final Session session;
  final String? selected;
  final TextEditingController baud;
  final bool enabled;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final scanning = session.scanningUsb;
    final devices = session.usbDevices;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'USB device',
            prefixIcon: Icon(Icons.usb_rounded),
            contentPadding: EdgeInsets.symmetric(horizontal: 14),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: selected,
              isExpanded: true,
              itemHeight: 56,
              hint: const Text('Select a USB device'),
              onChanged: enabled && !scanning && devices.isNotEmpty
                  ? onSelect
                  : null,
              items: [
                for (final device in devices)
                  DropdownMenuItem(
                    value: device.id,
                    child: Text(device.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
            ),
          ),
        ),
        if (scanning) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: const LinearProgressIndicator(minHeight: 3),
          ),
        ],
        if (session.usbScanError case final String error) ...[
          const SizedBox(height: 10),
          Notice(message: error, isError: true),
        ] else if (!scanning && devices.isEmpty) ...[
          const SizedBox(height: 10),
          const Notice(
            message: 'No USB serial device found. Plug in a USB OTG cable.',
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: enabled && !scanning ? session.refreshUsbDevices : null,
            icon: const Icon(Icons.refresh),
            label: Text(
              scanning ? 'Looking for devices...' : 'Refresh devices',
            ),
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: baud,
          enabled: enabled,
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
          decoration: const InputDecoration(
            labelText: 'Baud rate',
            prefixIcon: Icon(Icons.speed_rounded),
            helperText: '8N1 serial speed matching your controller firmware.',
          ),
          keyboardType: TextInputType.number,
          validator: (value) {
            final number = int.tryParse(value?.trim() ?? '', radix: 10);
            return number != null && number > 0 && number <= 0x7fffffff
                ? null
                : 'Enter a valid baud rate.';
          },
        ),
      ],
    );
  }
}
