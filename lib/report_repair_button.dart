import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'cloud_service.dart';
import 'data_saver.dart';
import 'web_design.dart';

typedef SaveRepair =
    Future<void> Function(
      String id, {
      required bool fixed,
      Uint8List? beforePhoto,
      Uint8List? afterPhoto,
    });

/// Admin control shared by the review queue, inspector and web map.
class ReportRepairButton extends StatefulWidget {
  const ReportRepairButton({
    super.key,
    required this.reportId,
    required this.fixed,
    this.originalPhoto = '',
    this.enabled = true,
    this.onSaved,
    this.save,
    this.pickPhoto,
  });

  final String reportId;
  final bool fixed;
  final String originalPhoto;
  final bool enabled;
  final VoidCallback? onSaved;
  final SaveRepair? save;
  final Future<Uint8List?> Function()? pickPhoto;

  @override
  State<ReportRepairButton> createState() => _ReportRepairButtonState();
}

class _ReportRepairButtonState extends State<ReportRepairButton> {
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy) return;
    final id = widget.reportId;
    final fixing = !widget.fixed;
    final uploads = RepairUploads();
    final shortId = id.length <= 8 ? id : id.substring(0, 8);
    final messenger = ScaffoldMessenger.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    setState(() => _busy = true);
    try {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _RepairDialog(
          shortId: shortId,
          fixing: fixing,
          original: widget.originalPhoto,
          pickPhoto: widget.pickPhoto,
          save: (before, after) async {
            if (!mounted ||
                widget.reportId != id ||
                widget.fixed == fixing ||
                !widget.enabled) {
              throw StateError('Report changed');
            }
            final save = widget.save;
            if (save != null) {
              return save(
                id,
                fixed: fixing,
                beforePhoto: before,
                afterPhoto: after,
              );
            }
            await CloudService.instance.setPotholeFixed(
              id,
              fixed: fixing,
              beforePhoto: before,
              afterPhoto: after,
              uploads: uploads,
            );
          },
        ),
      );
      if (saved != true) return;
      if (messenger.mounted) {
        messenger.showSnackBar(
          WebDesign.snack(
            fixing
                ? 'Report #$shortId marked as fixed.'
                : 'Report #$shortId reopened.',
            isDark: dark,
            tone: StatusTone.approved,
          ),
        );
      }
      if (mounted && widget.reportId == id) widget.onSaved?.call();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
    onPressed: _busy || !widget.enabled || widget.reportId.isEmpty
        ? null
        : _confirm,
    icon: Icon(
      widget.fixed ? Icons.undo_rounded : Icons.task_alt_rounded,
      size: 18,
    ),
    label: Text(widget.fixed ? 'Reopen' : 'Mark as fixed'),
  );
}

class _RepairDialog extends StatefulWidget {
  const _RepairDialog({
    required this.shortId,
    required this.fixing,
    required this.original,
    required this.save,
    required this.pickPhoto,
  });
  final String shortId;
  final bool fixing;
  final String original;
  final Future<void> Function(Uint8List?, Uint8List?) save;
  final Future<Uint8List?> Function()? pickPhoto;

  @override
  State<_RepairDialog> createState() => _RepairDialogState();
}

class _RepairDialogState extends State<_RepairDialog> {
  Uint8List? _before;
  Uint8List? _after;
  String? _error;
  bool _picking = false;
  bool _saving = false;
  bool get _busy => _saving || _picking;

  Future<Uint8List?> _pickFile() async {
    final limit = DataSaver.instance.value ? 800.0 : 1440.0;
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: limit,
      maxHeight: limit,
      imageQuality: DataSaver.instance.value ? 75 : 86,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    if (await file.length() > 10 * 1024 * 1024) throw const FormatException();
    final bytes = await file.readAsBytes();
    if (bytes.length < 12 ||
        (detectImageMimeType(bytes) == 'image/jpeg' &&
            !(bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff))) {
      throw const FormatException();
    }
    return bytes;
  }

  Future<void> _select(bool before) async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final photo = await (widget.pickPhoto ?? _pickFile)();
      if (!mounted || photo == null) return;
      setState(() {
        if (before) {
          _before = photo;
        } else {
          _after = photo;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Choose a JPEG, PNG or WebP photo up to 10 MB.',
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_before, _after);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'Could not save the repair. Check your connection and report status, then try again.';
      });
    }
  }

  Widget _slot({required bool before}) {
    final label = before ? 'Before' : 'After';
    final photo = before ? _before : _after;
    final original = before && widget.original.startsWith('https://');
    Widget unavailable(BuildContext context, Object error, StackTrace? stack) =>
        const Center(child: Text('Preview unavailable'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: SizedBox(
              height: 116,
              child: photo != null
                  ? Image.memory(
                      photo,
                      fit: BoxFit.contain,
                      semanticLabel: '$label repair preview',
                      errorBuilder: unavailable,
                    )
                  : original
                  ? Image.network(
                      widget.original,
                      fit: BoxFit.contain,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      semanticLabel: 'Report photo',
                      errorBuilder: unavailable,
                    )
                  : const Center(child: Icon(Icons.image_outlined, size: 30)),
            ),
          ),
        ),
        TextButton.icon(
          onPressed: _busy ? null : () => _select(before),
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
          label: Text(
            '${photo != null || original ? 'Change' : 'Add'} ${label.toLowerCase()} photo',
          ),
        ),
        if (photo != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    if (before) {
                      _before = null;
                    } else {
                      _after = null;
                    }
                  }),
            child: Text(original ? 'Use report photo' : 'Remove photo'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        widget.fixing
            ? 'Mark report #${widget.shortId} as fixed?'
            : 'Reopen report #${widget.shortId}?',
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.fixing
                  ? 'Fixed reports stop triggering road alerts. Attach photos to document the repair.'
                  : 'The report will appear as a live hazard again. Its repair photos will be kept.',
            ),
            if (widget.fixing) ...[
              const SizedBox(height: 16),
              Builder(
                builder: (context) {
                  if (MediaQuery.sizeOf(context).width < 500) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _slot(before: true),
                        const SizedBox(height: 12),
                        _slot(before: false),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _slot(before: true)),
                      const SizedBox(width: 12),
                      Expanded(child: _slot(before: false)),
                    ],
                  );
                },
              ),
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(
            _saving
                ? 'Saving…'
                : widget.fixing
                ? 'Confirm repair'
                : 'Reopen report',
          ),
        ),
      ],
    ),
  );
}
