import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

/// The system chooser that offers the camera and the photo library together.
///
/// Android shows the system intent chooser, with the camera listed beside the
/// gallery. iOS has no single controller for both, so it uses the system
/// action sheet and then the camera or the library.
Future<String?> pickPhoto(BuildContext context) async {
  if (Platform.isAndroid) {
    return const MethodChannel('spindle/android')
        .invokeMethod<String>('pickReceiptPhoto');
  }

  final source = await showCupertinoModalPopup<ImageSource>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      actions: [
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, ImageSource.camera),
          child: const Text('Take Photo'),
        ),
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, ImageSource.gallery),
          child: const Text('Photo Library'),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (source == null) return null;
  final picked = await ImagePicker().pickImage(
    source: source,
    maxWidth: 2000,
    imageQuality: 85,
  );
  return picked?.path;
}
