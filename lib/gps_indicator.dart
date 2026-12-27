import 'package:flutter/material.dart';

import 'gps_accuracy.dart';

class GpsIndicator extends StatelessWidget {
  const GpsIndicator({
    super.key,
    required this.monitor,
    this.warningsOnly = false,
  });
  final GpsAccuracyMonitor monitor;
  final bool warningsOnly;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GpsReading?>(
      valueListenable: monitor,
      builder: (context, reading, _) {
        if (reading == null || (warningsOnly && !reading.warning)) {
          return const SizedBox.shrink();
        }
        final dark = Theme.of(context).brightness == Brightness.dark;
        final color = reading.warning
            ? (dark ? const Color(0xffffdc94) : const Color(0xff873600))
            : Theme.of(context).colorScheme.onSurface;
        return Semantics(
          liveRegion: reading.warning,
          child: Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: reading.warning
                  ? (dark ? const Color(0xff482b11) : const Color(0xfffff0cc))
                  : Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: .18)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  reading.warning
                      ? Icons.gps_not_fixed_rounded
                      : Icons.gps_fixed_rounded,
                  size: 15,
                  color: color,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    reading.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
