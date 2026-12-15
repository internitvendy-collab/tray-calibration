// Pairs plain status text with an icon, optional progress, and recovery action.

import 'material.dart';

class Notice extends StatelessWidget {
  const Notice({
    super.key,
    required this.message,
    this.isError = false,
    this.action,
    this.progress,
  });

  final String message;
  final bool isError;
  final Widget? action;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background = isError
        ? colors.errorContainer
        : colors.surfaceContainerLowest;
    final foreground = isError ? colors.onErrorContainer : colors.onSurface;
    final accent = isError ? colors.error : colors.primary;
    final border = isError
        ? colors.error.withValues(alpha: 0.35)
        : colors.outlineVariant;

    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      isError ? Icons.error_outline : Icons.info_outline,
                      size: 20,
                      color: accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: foreground,
                          fontWeight: isError
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (action case final Widget button) ...[
                      const SizedBox(width: 8),
                      button,
                    ],
                  ],
                ),
              ),
              if (progress case final double value)
                LinearProgressIndicator(
                  value: value < 0 ? null : value.clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: colors.surfaceContainerLow,
                  color: accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
