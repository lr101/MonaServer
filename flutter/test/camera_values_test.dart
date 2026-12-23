import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/features/camera/data/camera_state.dart';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/failure_reports.dart';

class _CameraWithoutZoom extends CameraController {
  _CameraWithoutZoom(this.code)
    : super(
        const CameraDescription(
          name: 'browser camera',
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 0,
        ),
        ResolutionPreset.high,
        enableAudio: false,
      ) {
    value = value.copyWith(previewSize: const Size(1280, 720));
  }

  final String code;

  @override
  Future<double> getMinZoomLevel() async => throw PlatformException(code: code);
}

void main() {
  for (final (code, sites) in [
    ('zoomLevelNotSupported', <FailureSite>[]),
    ('zoomLevelInvalid', [FailureSite.cameraZoom]),
  ]) {
    test('the preview becomes ready when zoom fails with $code', () async {
      final reports = captureFailureReports();
      final controller = _CameraWithoutZoom(code);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          cameraControllerProvider.overrideWith(
            (ref) => Future.value(controller),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(controller.dispose);
      final subscription = container.listen(cameraValuesProvider, (_, _) {});
      addTearDown(subscription.close);
      final values = await container.read(cameraValuesProvider.future);
      expect(values.minZoom, 1);
      expect(values.maxZoom, 1);
      expect([for (final report in reports) report.site], sites);
    });
  }
}
