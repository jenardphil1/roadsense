import 'package:flutter/material.dart';

import 'report_status.dart';

/// Full images load only on request. This also works for older reports with
/// one missing photo or an unavailable storage link.
class RepairPhotosButton extends StatelessWidget {
  const RepairPhotosButton({
    super.key,
    required this.photos,
    this.original = '',
  });
  final RepairPhotos photos;
  final String original;

  @override
  Widget build(BuildContext context) {
    if (!photos.hasEvidence) return const SizedBox.shrink();
    return TextButton.icon(
      icon: const Icon(Icons.compare_outlined, size: 18),
      label: const Text('View repair photos'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Repair photos'),
          scrollable: true,
          content: SizedBox(
            width: 540,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (title, url) in [
                  ('Before', photos.before.isEmpty ? original : photos.before),
                  ('After', photos.after),
                ]) ...[
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  if (url.startsWith('https://'))
                    SizedBox(
                      height: 230,
                      width: double.infinity,
                      child: InteractiveViewer(
                        maxScale: 5,
                        child: Image.network(
                          url,
                          fit: BoxFit.contain,
                          webHtmlElementStrategy:
                              WebHtmlElementStrategy.fallback,
                          semanticLabel: '$title repair',
                          errorBuilder: (_, _, _) =>
                              const Center(child: Text('Photo unavailable')),
                        ),
                      ),
                    )
                  else
                    const Text('No photo attached'),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }
}
