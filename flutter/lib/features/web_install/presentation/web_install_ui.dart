import 'dart:async';

import 'package:buff_lisa/features/settings/presentation/settings_widgets.dart';
import 'package:buff_lisa/features/web_install/data/web_install_provider.dart';
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';
import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class _StickItAppBadge extends StatelessWidget {
  const _StickItAppBadge();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: isLight ? colors.surfaceContainerLowest : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icon/logo-rounded-corners.png',
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        errorBuilder: (_, _, _) => Icon(
          Icons.install_mobile_outlined,
          color: colors.primaryOnSurface,
          size: 22,
        ),
      ),
    );
  }
}

class _InstallStepsList extends StatelessWidget {
  const _InstallStepsList({required this.steps});

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < steps.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(
                    alpha: theme.brightness == Brightness.light ? 0.28 : 0.22,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.primaryOnSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(steps[index], style: theme.textTheme.bodyMedium),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

Future<void> showWebInstallInstructionsDialog(
  BuildContext context, {
  required WebInstallPlatform platform,
}) {
  final instructions = webInstallInstructionsFor(platform);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final colors = theme.colorScheme;
      return AlertDialog(
        icon: Icon(
          Icons.install_mobile_outlined,
          color: colors.primaryOnSurface,
          size: 28,
        ),
        title: Text(instructions.headline),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: SingleChildScrollView(
            child: _InstallStepsList(steps: instructions.steps),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Got it'),
          ),
        ],
      );
    },
  );
}

class WebInstallPopupCard extends StatefulWidget {
  const WebInstallPopupCard({
    super.key,
    required this.state,
    required this.onInstall,
    required this.onDismiss,
  });

  final WebInstallState state;
  final Future<WebInstallOutcome> Function() onInstall;
  final VoidCallback onDismiss;

  @override
  State<WebInstallPopupCard> createState() => _WebInstallPopupCardState();
}

class _WebInstallPopupCardState extends State<WebInstallPopupCard> {
  bool _showManualSteps = false;

  Future<void> _handlePrimaryAction() async {
    if (widget.state.canPromptNativeInstall) {
      final outcome = await widget.onInstall();
      if (!mounted) return;
      if (outcome == WebInstallOutcome.unavailable) {
        setState(() => _showManualSteps = true);
      }
      return;
    }
    setState(() => _showManualSteps = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;
    final state = widget.state;
    final subtitle = state.canPromptNativeInstall
        ? 'Add Stick-It to your home screen or desktop for faster access.'
        : state.instructions.popupSubtitle;

    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        elevation: isLight ? 6 : 8,
        shadowColor: Colors.black.withValues(alpha: isLight ? 0.16 : 0.48),
        color: colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: colors.outlineVariant.withValues(
              alpha: isLight ? 0.85 : 0.9,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: _StickItAppBadge(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Install Stick-It',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Also available anytime in Profile → Settings → Browser app.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Semantics(
                    label: 'Dismiss install prompt',
                    button: true,
                    child: IconButton(
                      onPressed: state.isPrompting ? null : widget.onDismiss,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                    ),
                  ),
                ],
              ),
              if (_showManualSteps) ...[
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _InstallStepsList(steps: state.instructions.steps),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!_showManualSteps)
                      TextButton(
                        onPressed: state.isPrompting ? null : widget.onDismiss,
                        child: const Text('Not now'),
                      ),
                    if (_showManualSteps)
                      FilledButton(
                        onPressed: widget.onDismiss,
                        child: const Text('Got it'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: state.isPrompting
                            ? null
                            : _handlePrimaryAction,
                        icon: state.isPrompting
                            ? SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colors.onPrimaryContainer,
                                ),
                              )
                            : Icon(
                                state.canPromptNativeInstall
                                    ? Icons.download_rounded
                                    : Icons.add_to_home_screen_rounded,
                                size: 18,
                              ),
                        label: Text(
                          state.canPromptNativeInstall
                              ? 'Install'
                              : 'How to install',
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WebInstallSettingsSection extends ConsumerWidget {
  const WebInstallSettingsSection({super.key});

  Future<void> _handleSettingsInstall(
    BuildContext context,
    WidgetRef ref,
    WebInstallState state,
  ) async {
    if (!state.canPromptNativeInstall) {
      await showWebInstallInstructionsDialog(context, platform: state.platform);
      return;
    }
    final outcome = await ref
        .read(webInstallControllerProvider.notifier)
        .requestInstall();
    if (!context.mounted) return;
    if (outcome == WebInstallOutcome.accepted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Stick-It is being installed as a browser app.'),
        ),
      );
    } else if (outcome == WebInstallOutcome.unavailable) {
      await showWebInstallInstructionsDialog(context, platform: state.platform);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(webInstallControllerProvider);
    if (!state.isVisibleInSettings) {
      return const SizedBox.shrink();
    }

    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SettingsSectionCard(
        title: 'Browser app',
        icon: Icons.install_mobile_outlined,
        children: [
          if (state.isInstalled)
            ListTile(
              leading: Icon(
                Icons.check_circle_outline,
                color: colors.primaryOnSurface,
              ),
              title: const Text('Installed as browser app'),
              subtitle: const Text(
                'Stick-It is running as an installed app on this device.',
              ),
            )
          else if (state.canPromptNativeInstall)
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Install Stick-It'),
              subtitle: const Text(
                'Add Stick-It to your home screen or desktop for faster access.',
              ),
              trailing: FilledButton(
                onPressed: state.isPrompting
                    ? null
                    : () => unawaited(
                        _handleSettingsInstall(context, ref, state),
                      ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: const StadiumBorder(),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: state.isPrompting
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onPrimaryContainer,
                        ),
                      )
                    : const Text('Install'),
              ),
              onTap: state.isPrompting
                  ? null
                  : () => unawaited(
                      _handleSettingsInstall(context, ref, state),
                    ),
            )
          else
            ListTile(
              leading: const Icon(Icons.add_to_home_screen_rounded),
              title: const Text('Install Stick-It'),
              subtitle: Text(state.instructions.settingsSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => unawaited(
                showWebInstallInstructionsDialog(
                  context,
                  platform: state.platform,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
