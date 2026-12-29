import 'dart:math' as math;

import 'package:buff_lisa/widgets/custom_interaction/presentation/custom_error_snack_bar.dart';
import 'package:buff_lisa/widgets/round_image/presentation/pin_image_normalizer_io.dart'
    if (dart.library.js_interop) 'package:buff_lisa/widgets/round_image/presentation/pin_image_normalizer_web.dart';
import 'package:flutter/foundation.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

class CustomImagePicker {
  static Future<XFile?> pick({required BuildContext context}) async {
    try {
      final picker = ImagePicker();
      XFile? pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 25,
      );
      // External: image_picker recovers lost data only on native Android.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final LostDataResponse response = await picker.retrieveLostData();
        if (response.file != null) {
          pickedFile = response.file;
        }
      }
      return pickedFile;
    } catch (e) {
      CustomErrorSnackBar.message(message: e.toString());
    }
    return null;
  }

  static Future<Uint8List?> pickAndCrop({
    required int minHeight,
    required int minWidth,
    required BuildContext context,
    CropAspectRatio? initAspectRatio,
  }) async {
    try {
      final XFile? res = await CustomImagePicker.pick(context: context);
      if (!context.mounted) return null;
      return await crop(
        res: res,
        minHeight: minHeight,
        minWidth: minWidth,
        context: context,
        initAspectRatio: initAspectRatio,
      );
    } catch (e) {
      CustomErrorSnackBar.message(message: e.toString());
    }
    return null;
  }

  static Future<Uint8List?> autoCrop({required XFile? res}) async {
    if (res == null) return null;
    final Uint8List bytes = await res.readAsBytes();
    return await normalizePinImageBytes(bytes);
  }

  static Future<Uint8List?> crop({
    required XFile? res,
    required int minHeight,
    required int minWidth,
    required BuildContext context,
    CropAspectRatio? initAspectRatio,
  }) async {
    if (res != null && context.mounted) {
      final viewport = MediaQuery.sizeOf(context);
      final appWidth = math.min(viewport.width, 450.0);
      const minDialogViewportWidth = 600.0;
      const minDialogViewportHeight = 840.0;
      final usePage =
          viewport.width < minDialogViewportWidth ||
          viewport.height < minDialogViewportHeight;
      final cropperHeightLimit = usePage
          ? math.min(viewport.height - 180, appWidth - 32)
          : viewport.height - 280;
      final cropperWidth = (appWidth - (usePage ? 32 : 128))
          .clamp(120.0, 500.0)
          .round();
      final cropperHeight = cropperHeightLimit
          .clamp(usePage ? 80.0 : 100.0, 500.0)
          .round();
      final CroppedFile? croppedFile = await ImageCropper().cropImage(
        sourcePath: res.path,
        aspectRatio:
            initAspectRatio ?? const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Cropper',
            toolbarWidgetColor: Colors.white,
            toolbarColor: Theme.of(context).primaryColor,
            lockAspectRatio: true,
          ),
          IOSUiSettings(
            title: 'Cropper',
            aspectRatioPickerButtonHidden: true,
            resetAspectRatioEnabled: false,
          ),
          WebUiSettings(
            context: context,
            size: CropperSize(width: cropperWidth, height: cropperHeight),
            presentStyle: usePage
                ? WebPresentStyle.page
                : WebPresentStyle.dialog,
            dragMode: WebDragMode.move,
            scalable: false,
            viewMode: WebViewMode.mode_1,
            minContainerWidth: 100,
            minContainerHeight: usePage ? 80 : 100,
          ),
        ],
      );
      if (croppedFile == null) return null;
      final Uint8List image = await croppedFile.readAsBytes();
      final dimensions = await decodeImageFromList(image);
      try {
        if (dimensions.width < minHeight && dimensions.height < minHeight) {
          return null;
        }
      } finally {
        dimensions.dispose();
      }
      return image;
    }
    return null;
  }
}
