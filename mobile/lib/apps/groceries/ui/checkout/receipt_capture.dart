import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutty_solar_icons/solar_icons_flutter.dart';
import 'package:flutter/services.dart';

import 'package:shopping_list/apps/home/ui/home_palette.dart';
import 'package:shopping_list/core/media/pick_photo.dart';
import 'package:shopping_list/core/design/paper_snack.dart';
import 'package:shopping_list/core/design/theme.dart';
import 'package:shopping_list/core/design/tokens.dart';
import 'package:shopping_list/apps/groceries/state/providers.dart';

/// Photographs or picks the receipt for a trip.
///
/// The image is downscaled at capture time rather than stored at full sensor
/// resolution: a receipt only has to be legible, and a year of 12-megapixel
/// photos is a lot of storage to spend on that.
class ReceiptCapture extends ConsumerStatefulWidget {
  const ReceiptCapture({super.key, required this.receiptPath});

  /// Path relative to the documents directory, or null if none attached yet.
  final String? receiptPath;

  @override
  ConsumerState<ReceiptCapture> createState() => _ReceiptCaptureState();
}

class _ReceiptCaptureState extends ConsumerState<ReceiptCapture> {
  bool _busy = false;

  Future<void> _pick() async {
    setState(() => _busy = true);

    try {
      final path = await pickPhoto(context);
      if (path == null) return;
      await ref.read(activeListProvider.notifier).attachReceipt(path);
    } on PlatformException catch (e) {
      if (!mounted) return;
      showPaperSnack(context, message: "Couldn't open the photo chooser. ($e)");
    } on Exception catch (e) {
      if (!mounted) return;
      showPaperSnack(
        context,
        message: "Couldn't load that photo. Try another one. ($e)",
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.receiptPath;

    if (path != null) {
      return _AttachedReceipt(
        relativePath: path,
        onReplace: _busy ? null : _pick,
        onRemove: _busy
            ? null
            : () => ref.read(activeListProvider.notifier).removeReceipt(),
      );
    }

    return FilledButton.icon(
      onPressed: _busy ? null : _pick,
      icon: const SolarIcon(
        SolarIcons.CameraMinimalistic,
        weight: SolarIconWeight.linear,
        color: HomePalette.ink,
        size: 18,
      ),
      label: const Text('Add receipt'),
    );
  }
}

class _AttachedReceipt extends ConsumerWidget {
  const _AttachedReceipt({
    required this.relativePath,
    required this.onReplace,
    required this.onRemove,
  });

  final String relativePath;
  final VoidCallback? onReplace;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.thermal;
    final store = ref.read(repositoryProvider).images;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: Radii.media,
          child: FutureBuilder<File>(
            future: store.resolve(relativePath),
            builder: (context, snapshot) {
              final file = snapshot.data;
              if (file == null) {
                return Container(height: 180, color: palette.paperShade);
              }
              return Image.file(
                file,
                height: 180,
                width: double.infinity,
                fit: BoxFit.cover,
                // The file can genuinely be gone — cleared cache, restored
                // backup — so say so plainly instead of rendering a broken box.
                errorBuilder: (context, _, __) => Container(
                  height: 180,
                  color: palette.paperShade,
                  alignment: Alignment.center,
                  child: Text(
                    'Receipt image is missing',
                    style: Type.caption.copyWith(color: palette.faded),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: Space.sm),
        Row(
          children: [
            TextButton(onPressed: onReplace, child: const Text('Change photo')),
            const SizedBox(width: Space.sm),
            TextButton(onPressed: onRemove, child: const Text('Remove')),
          ],
        ),
      ],
    );
  }
}
