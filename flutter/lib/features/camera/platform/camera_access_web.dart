import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:camera_web/camera_web.dart';
// ignore: implementation_imports, camera_web has no public way to list cameras without opening each one
import 'package:camera_web/src/types/camera_metadata.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

const _cameraPermissionTimeout = Duration(seconds: 30);

String? _setting(web.MediaStreamTrack track, String name) =>
    (track.getSettings().getProperty<JSAny?>(name.toJS) as JSString?)?.toDart;

void _stopStream(web.MediaStream stream) {
  for (final track in stream.getTracks().toDart) {
    track.stop();
  }
}

Future<List<CameraDescription>> discoverCameras() async {
  final plugin = CameraPlatform.instance;
  if (plugin is! CameraPlugin) return await availableCameras();
  if (!web.window.isSecureContext) {
    throw CameraException('cameraType', 'Camera access requires HTTPS.');
  }

  web.MediaStream? stream;
  try {
    final devices = web.window.navigator.mediaDevices;
    // External: Safari and Firefox do not reliably support camera queries in the Permissions API.
    final cameraRequest = devices
        .getUserMedia(
          web.MediaStreamConstraints(
            audio: false.toJS,
            video: {
              'facingMode': {'ideal': 'environment'},
            }.jsify()!,
          ),
        )
        .toDart;
    try {
      stream = await cameraRequest.timeout(_cameraPermissionTimeout);
    } on TimeoutException {
      // External: getUserMedia cannot be cancelled, so stop a stream that arrives after the timeout.
      unawaited(
        cameraRequest.then<void>(
          _stopStream,
          onError: (Object _, StackTrace _) {
            // ignore: silent_catch, the caller already received the timeout for this request
          },
        ),
      );
      throw CameraException(
        'CameraAccessTimeout',
        'Camera permission request timed out.',
      );
    }
    final tracks = stream.getVideoTracks().toDart;
    final selectedId = tracks.isEmpty
        ? null
        : _setting(tracks.first, 'deviceId');
    final selectedFacing = tracks.isEmpty
        ? null
        : _setting(tracks.first, 'facingMode');
    // External: browsers hide camera labels and device IDs once the permission stream stops.
    final inputs = (await devices.enumerateDevices().toDart).toDart
        .where(
          (device) => device.kind == 'videoinput' && device.deviceId.isNotEmpty,
        )
        .toList();
    final descriptions = <CameraDescription>[];
    final metadata = <CameraDescription, CameraMetadata>{};
    for (var index = 0; index < inputs.length; index++) {
      final device = inputs[index];
      final label = device.label;
      final facing = device.deviceId == selectedId
          ? selectedFacing
          : RegExp(
              'back|rear|environment',
              caseSensitive: false,
            ).hasMatch(label)
          ? 'environment'
          : RegExp('front|user|facetime', caseSensitive: false).hasMatch(label)
          ? 'user'
          : null;
      final description = CameraDescription(
        name: '${label.isEmpty ? 'Camera' : label} (${index + 1})',
        lensDirection: facing == 'environment'
            ? CameraLensDirection.back
            : facing == 'user'
            ? CameraLensDirection.front
            : CameraLensDirection.external,
        sensorOrientation: 0,
      );
      if (device.deviceId == selectedId) {
        descriptions.insert(0, description);
      } else {
        descriptions.add(description);
      }
      metadata[description] = CameraMetadata(
        deviceId: device.deviceId,
        facingMode: facing,
      );
    }
    // External: camera_web looks up device IDs in this map.
    // ignore: invalid_use_of_visible_for_testing_member
    plugin.camerasMetadata
      ..clear()
      ..addAll(metadata);
    return descriptions;
  } on CameraException {
    rethrow;
  } catch (error) {
    if (error.isA<web.DOMException>()) {
      final exception = error as web.DOMException;
      throw CameraException(exception.name, exception.message);
    }
    rethrow;
  } finally {
    if (stream != null) _stopStream(stream);
  }
}

void Function() configureCameraPreview(CameraController controller) {
  final plugin = CameraPlatform.instance;
  if (plugin is! CameraPlugin) return () {};
  // ignore: invalid_use_of_visible_for_testing_member
  final video = plugin.getCamera(controller.cameraId).videoElement;
  // External: browsers renegotiate the stream size on rotation, but camera_web reports only the first size.
  video.style.objectFit = 'cover';
  void updateSize(web.Event? _) {
    if (video.videoWidth > 0 && video.videoHeight > 0) {
      controller.value = controller.value.copyWith(
        previewSize: Size(
          video.videoWidth.toDouble(),
          video.videoHeight.toDouble(),
        ),
      );
    }
  }

  final listener = ((web.Event event) => updateSize(event)).toJS;
  video.addEventListener('resize', listener);
  updateSize(null);
  return () => video.removeEventListener('resize', listener);
}
