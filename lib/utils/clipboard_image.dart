import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';

Future<void> writeImageToClipboard(Uint8List imageBytes) async {
  const channel = MethodChannel("venera/clipboard");
  if (Platform.isWindows || Platform.isLinux) {
    final codec = await instantiateImageCodec(imageBytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final imageData = await frame.image.toByteData(
          format: ImageByteFormat.rawRgba,
        );
        if (imageData == null) {
          throw StateError("Could not read decoded image pixels");
        }
        await channel.invokeMethod("writeImageToClipboard", {
          "width": frame.image.width,
          "height": frame.image.height,
          "data": imageData.buffer.asUint8List(
            imageData.offsetInBytes,
            imageData.lengthInBytes,
          ),
        });
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } else if (Platform.isMacOS) {
    await channel.invokeMethod("writeImageToClipboard", {"data": imageBytes});
  } else {
    throw UnsupportedError("Clipboard image is not supported on this platform");
  }
}
