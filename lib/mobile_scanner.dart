import 'package:flutter/material.dart';

import 'app_design.dart';
import 'app_settings.dart';
import 'dpwh_standards.dart';
import 'scanner_illustration.dart';

/// The camera stays off until the user opens it.
class ScannerStartView extends StatelessWidget {
  const ScannerStartView({
    super.key,
    required this.onStart,
    required this.onClose,
    this.startKey,
    this.closeKey,
    this.starting = false,
    this.error,
  });

  final VoidCallback onStart;
  final VoidCallback onClose;
  final Key? startKey;
  final Key? closeKey;
  final bool starting;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SafeArea(
      child: Column(
        children: [
          _ScannerHeader(title: 'Camera', closeKey: closeKey, onClose: onClose),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide =
                    box.maxWidth >= 560 && box.maxWidth > box.maxHeight;
                final compact = box.maxHeight < 500;
                final art = ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (box.maxHeight * (wide ? 1.32 : .64)).clamp(
                      150.0,
                      400.0,
                    ),
                  ),
                  child: AspectRatio(
                    aspectRatio: 320 / 224,
                    child: ScannerIllustration(
                      dark: dark,
                      monochrome: AppSettings.instance.isBlackAndWhite,
                    ),
                  ),
                );
                final actions = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      error == null ? 'Scan the road' : 'Camera unavailable',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.55,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      error ??
                          'Frame a pothole or crack. You can review the photo before sending it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.45,
                        color: AppDesign.textSecondary(dark),
                      ),
                    ),
                    SizedBox(height: compact ? 20 : 28),
                    FilledButton.icon(
                      key: startKey,
                      onPressed: starting ? null : onStart,
                      style: _primaryStyle(dark),
                      icon: starting
                          ? const _BusyIndicator()
                          : Icon(
                              error == null
                                  ? Icons.photo_camera_outlined
                                  : Icons.refresh_rounded,
                            ),
                      label: Text(
                        starting
                            ? 'Opening camera…'
                            : error == null
                            ? 'Open camera'
                            : 'Try again',
                      ),
                    ),
                  ],
                );
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Center(
                      child: Container(
                        constraints: BoxConstraints(maxWidth: wide ? 880 : 448),
                        padding: EdgeInsets.fromLTRB(
                          24,
                          12,
                          24,
                          compact ? 16 : 36,
                        ),
                        child: wide
                            ? Row(
                                children: [
                                  Expanded(child: Center(child: art)),
                                  const SizedBox(width: 32),
                                  Expanded(child: actions),
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  art,
                                  SizedBox(height: compact ? 20 : 36),
                                  actions,
                                ],
                              ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ScannerLiveView extends StatelessWidget {
  const ScannerLiveView({
    super.key,
    required this.viewfinder,
    required this.onCapture,
    required this.onClose,
    this.captureKey,
    this.closeKey,
    this.busy = false,
    this.preparing = false,
    this.held = false,
    this.count = 0,
  });

  final Widget viewfinder;
  final VoidCallback onCapture;
  final VoidCallback onClose;
  final Key? captureKey;
  final Key? closeKey;
  final bool busy;
  final bool preparing;
  final bool held;
  final int count;

  @override
  Widget build(BuildContext context) {
    final status = switch (count) {
      _ when busy => 'Saving photo…',
      _ when preparing => 'Preparing detection…',
      _ when held => 'Recent frame ready',
      0 => 'Frame the damage',
      1 => '1 defect in view',
      _ => '$count defects in view',
    };
    return ColoredBox(
      color: const Color(0xff0b0c0e),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 9,
                    color: count > 0 && !held
                        ? const Color(0xff65e8ad)
                        : Colors.white70,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    key: closeKey,
                    tooltip: 'Close camera and return to map',
                    color: Colors.white,
                    onPressed: busy ? null : onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final landscape = bounds.maxWidth > bounds.maxHeight;
                  final label = held ? 'Save recent detection' : 'Take photo';
                  return Flex(
                    direction: landscape ? Axis.horizontal : Axis.vertical,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            viewfinder,
                            if (!busy && (count == 0 || held))
                              const IgnorePointer(
                                child: CustomPaint(painter: _CornerGuides()),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(
                          bounds.biggest.shortestSide < 330 ? 12 : 22,
                        ),
                        child: Center(
                          child: SizedBox.square(
                            dimension: 76,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  width: 3,
                                  color: Colors.white,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(7),
                                child: IconButton(
                                  key: captureKey,
                                  tooltip: label,
                                  onPressed: busy ? null : onCapture,
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    disabledBackgroundColor: Colors.white70,
                                    foregroundColor: Colors.black,
                                  ),
                                  icon: busy
                                      ? const _BusyIndicator()
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CornerGuides extends CustomPainter {
  const _CornerGuides();

  @override
  void paint(Canvas canvas, Size size) {
    final inset = size.shortestSide * .065;
    final length = size.shortestSide * .075;
    final path = Path();
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        final left = x == 1 ? inset : size.width - inset;
        final top = y == 1 ? inset : size.height - inset;
        path
          ..moveTo(left + length * x, top)
          ..lineTo(left, top)
          ..lineTo(left, top + length * y);
      }
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = 4
        ..color = Colors.black26,
    );
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_CornerGuides oldDelegate) => false;
}

class ScannerReviewView extends StatelessWidget {
  const ScannerReviewView({
    super.key,
    required this.photo,
    required this.location,
    required this.detections,
    required this.onZoom,
    required this.onClose,
    required this.onSubmit,
    required this.onRetake,
    this.summaryKey,
    this.retakeKey,
    this.submitKey,
    this.analyzing = false,
    this.sending = false,
    this.offline = false,
    this.error,
  });

  final Widget photo;
  final Widget location;
  final List<Map<String, dynamic>> detections;
  final VoidCallback onZoom;
  final VoidCallback onClose;
  final VoidCallback onSubmit;
  final VoidCallback onRetake;
  final Key? summaryKey;
  final Key? retakeKey;
  final Key? submitKey;
  final bool analyzing;
  final bool sending;
  final bool offline;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = AppDesign.textSecondary(dark);
    final canSubmit = !analyzing && error == null && detections.isNotEmpty;
    final retake = OutlinedButton(
      key: retakeKey,
      onPressed: sending || analyzing ? null : onRetake,
      child: const Text('Retake'),
    );
    final send = FilledButton(
      key: submitKey,
      style: _primaryStyle(dark),
      onPressed: sending || !canSubmit ? null : onSubmit,
      child: sending
          ? const _BusyIndicator()
          : Text(
              offline ? 'Save offline' : 'Submit report',
              textAlign: TextAlign.center,
            ),
    );

    return SafeArea(
      child: Column(
        children: [
          _ScannerHeader(
            title: 'Review photo',
            onClose: sending ? null : onClose,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final wide =
                    bounds.maxWidth >= 650 &&
                    bounds.maxWidth > bounds.maxHeight;
                final preview = Semantics(
                  button: true,
                  label: 'Zoom photo',
                  child: GestureDetector(
                    onTap: onZoom,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColoredBox(
                        color: const Color(0xff111318),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            photo,
                            const Positioned(
                              bottom: 10,
                              right: 10,
                              child: CircleAvatar(
                                radius: 18,
                                backgroundColor: Colors.black54,
                                child: Icon(
                                  Icons.zoom_in_rounded,
                                  size: 22,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
                final details = SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!wide) ...[
                        SizedBox(
                          height: (bounds.maxHeight * .45).clamp(180.0, 430.0),
                          child: preview,
                        ),
                        const SizedBox(height: 20),
                      ],
                      _DetectionSummary(
                        key: summaryKey,
                        detections: detections,
                        analyzing: analyzing,
                        error: error,
                      ),
                      const SizedBox(height: 18),
                      location,
                      if (canSubmit) ...[
                        const SizedBox(height: 10),
                        Text(
                          offline
                              ? 'Your photo and GPS location will be sent for review when you reconnect.'
                              : 'Your photo and GPS location will be sent for review.',
                          style: TextStyle(color: muted, height: 1.4),
                        ),
                      ],
                      const SizedBox(height: 22),
                      LayoutBuilder(
                        builder: (context, box) {
                          if (!canSubmit && !analyzing) return retake;
                          if (box.maxWidth < 300 ||
                              MediaQuery.textScalerOf(context).scale(16) > 19) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                send,
                                const SizedBox(height: 10),
                                retake,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(flex: 2, child: retake),
                              const SizedBox(width: 12),
                              Expanded(flex: 3, child: send),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                );
                if (!wide) {
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 580),
                      child: SizedBox.expand(child: details),
                    ),
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 6, 0, 20),
                        child: preview,
                      ),
                    ),
                    Expanded(child: details),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DetectionSummary extends StatelessWidget {
  const _DetectionSummary({
    super.key,
    required this.detections,
    required this.analyzing,
    this.error,
  });
  final List<Map<String, dynamic>> detections;
  final bool analyzing;
  final String? error;

  @override
  Widget build(BuildContext context) {
    if (analyzing) {
      return const Row(
        children: [
          _BusyIndicator(),
          SizedBox(width: 12),
          Expanded(child: Text('Checking the photo…')),
        ],
      );
    }
    if (error != null || detections.isEmpty) {
      return Text(
        error ??
            'No defect found. Try again with the damage closer and in good light.',
      );
    }
    final grouped = <DpwhDefectClass, ({int count, double best})>{};
    for (final detection in detections) {
      final type = DpwhStandards.classify(detection['tag'] as String?);
      final box = detection['box'] as List?;
      final score = box != null && box.length > 4
          ? (box[4] as num).toDouble()
          : 0.0;
      final current = grouped[type] ?? (count: 0, best: 0.0);
      grouped[type] = (
        count: current.count + 1,
        best: score > current.best ? score : current.best,
      );
    }
    final types = grouped.keys.toList()
      ..sort((a, b) => grouped[b]!.best.compareTo(grouped[a]!.best));
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final type in types)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 4, bottom: 12),
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              type.name +
                  (grouped[type]!.count > 1
                      ? ' × ${grouped[type]!.count}'
                      : ''),
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              '${type.code}  ·  ${(grouped[type]!.best.clamp(0, 1) * 100).round()}% confidence',
              style: TextStyle(
                color: AppDesign.textSecondary(dark),
                fontSize: 14,
              ),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(type.correctiveMeasure),
              ),
            ],
          ),
      ],
    );
  }
}

class _ScannerHeader extends StatelessWidget {
  const _ScannerHeader({
    required this.title,
    required this.onClose,
    this.closeKey,
  });
  final String title;
  final VoidCallback? onClose;
  final Key? closeKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 10, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: -.45,
              ),
            ),
          ),
          IconButton(
            key: closeKey,
            tooltip: 'Close scanner and return to map',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

ButtonStyle _primaryStyle(bool dark) =>
    AppDesign.primaryButtonStyle(isDark: dark, borderRadius: 14).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(64, 54)),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -.15,
          fontFamily: 'Roboto',
        ),
      ),
    );

class _BusyIndicator extends StatelessWidget {
  const _BusyIndicator();

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(
        color: IconTheme.of(context).color,
        strokeWidth: 2.2,
      ),
    );
  }
}
