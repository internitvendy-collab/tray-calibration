// Offers a single-tray test and asks before the machine tests every tray.

import '../state/session.dart';
import 'material.dart';

class TestMenu extends StatelessWidget {
  const TestMenu({
    super.key,
    required this.session,
    this.dimWhenDisabled = true,
  });

  final Session session;
  final bool dimWhenDisabled;

  Future<void> _confirmAll(BuildContext context) async {
    final colors = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: AnimationStyle.noAnimation,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: colors.primary,
          size: 30,
        ),
        title: const Text('Test all trays?'),
        content: const Text('The machine will move. Keep the area clear.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Test all trays'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await session.testAllTrays();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final disabledReason = session.testSelectedDisabledReason;
    final itemStyle = MenuItemButton.styleFrom(minimumSize: const Size(56, 56));
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          style: itemStyle,
          leadingIcon: const Icon(Icons.crop_free_rounded),
          onPressed: session.canTestSelected ? session.testSelectedTray : null,
          child: disabledReason == null
              ? const Text('This tray')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('This tray'),
                    Text(
                      disabledReason,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
        ),
        MenuItemButton(
          style: itemStyle,
          leadingIcon: const Icon(Icons.grid_view_rounded),
          onPressed: session.canOperate ? () => _confirmAll(context) : null,
          child: const Text('All trays'),
        ),
      ],
      builder: (context, controller, _) => SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          style: dimWhenDisabled
              ? null
              : OutlinedButton.styleFrom(
                  disabledForegroundColor: colors.primary,
                  side: BorderSide(color: colors.outlineVariant),
                ),
          onPressed: session.canOperate
              ? () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                }
              : null,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.play_arrow_outlined, size: 20),
              SizedBox(width: 4),
              Flexible(child: Text('Test', overflow: TextOverflow.ellipsis)),
              Icon(Icons.arrow_drop_down, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
