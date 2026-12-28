import 'package:buff_lisa/app/app_configuration.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:material_ui/material_ui.dart';

Future<Widget> bootstrapApplication<T>({
  required Future<Map<String, String>> Function() loadConfiguration,
  required Future<Widget> Function(AppConfiguration) initialize,
  Future<Widget> Function(AppConfiguration, T?)? initializeWithLaunchData,
  Future<T?> Function()? captureLaunchData,
  required String apiHostOverride,
}) async {
  Future<T?> captureLaunch() async {
    if (captureLaunchData == null) return null;
    try {
      return await captureLaunchData();
    } catch (error, stack) {
      reportFailure(FailureSite.launchLink, error, stack);
      return null;
    }
  }

  final launchFuture = captureLaunch();
  try {
    final configFuture = loadConfiguration();
    final env = await configFuture;
    final launchData = await launchFuture;
    final configuration = AppConfiguration.fromEnvironment(
      env,
      apiHostOverride: apiHostOverride,
    );
    if (initializeWithLaunchData != null) {
      return await initializeWithLaunchData(configuration, launchData);
    }
    return await initialize(configuration);
  } catch (error, stack) {
    reportFailure(FailureSite.startup, error, stack);
    return const MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Unable to start Stick-It'),
                  SizedBox(height: 12),
                  Text(
                    'Please close and reopen the app. If this continues, contact support.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
