import 'package:buff_lisa/app/bootstrap.dart';
import 'package:buff_lisa/app/production_bootstrap.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installFailureReporting();
  runApp(
    await bootstrapApplication(
      loadConfiguration: loadAppEnvironment,
      initialize: initializeApplication,
      captureLaunchData: captureProductionAppLaunch,
      initializeWithLaunchData: (configuration, launchData) =>
          initializeApplication(configuration, launchData: launchData),
      apiHostOverride: const String.fromEnvironment('API_HOST'),
    ),
  );
}
