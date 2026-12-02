import 'dart:typed_data';

import 'package:buff_lisa/data/repository/pending_pin_repository.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/util/image/memory_image_provider.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Pin-specific convenience adapter; all display and caching policy is shared.
///
/// A post saved on this device has no server URL until its upload finishes.
/// Until then its original photo is shown from the durable upload outbox.
class RemotePinImage extends ConsumerWidget {
  const RemotePinImage({
    super.key,
    required this.pinId,
    this.photoId,
    this.thumbnailUrl,
    this.imageUrl,
    this.blurhash,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.topCenter,
    this.policy = RemoteImagePolicy.thumbnail,
  });
  final String pinId;
  final String? photoId;
  final String? thumbnailUrl;
  final String? imageUrl;
  final String? blurhash;
  final BoxFit fit;
  final Alignment alignment;
  final RemoteImagePolicy policy;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localBytes = _mayBeLocalDraft ? _pendingImage(ref) : null;
    if (localBytes != null) {
      return LayoutBuilder(
        builder: (context, constraints) => Image(
          image: memoryImageForDisplay(
            localBytes,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            logicalWidth: constraints.maxWidth,
            maximumCacheWidth: policy == RemoteImagePolicy.thumbnail
                ? 720
                : 2160,
          ),
          fit: fit,
          alignment: alignment,
          gaplessPlayback: true,
        ),
      );
    }
    return RemoteImage(
      image: RemoteImageReference(
        kind: RemoteImageKind.pin,
        id: pinId,
        photoId: photoId,
        thumbnailUrl: thumbnailUrl,
        imageUrl: imageUrl,
      ),
      blurhash: blurhash,
      fit: fit,
      alignment: alignment,
      policy: policy,
    );
  }

  // Server URLs or photo updates belong to an uploaded pin.
  bool get _mayBeLocalDraft =>
      (photoId == null || photoId == pinId) &&
      (thumbnailUrl?.isEmpty ?? true) &&
      (imageUrl?.isEmpty ?? true);

  Uint8List? _pendingImage(WidgetRef ref) {
    final isPending = ref.watch(
      pendingPinIdsProvider.select(
        (ids) => ids.value?.contains(pinId) ?? false,
      ),
    );
    if (!isPending) return null;
    final bytes = ref.watch(pendingPinImageProvider(pinId)).value;
    return bytes == null || bytes.isEmpty ? null : bytes;
  }
}
