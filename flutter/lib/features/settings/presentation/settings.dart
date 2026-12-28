import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/features/settings/presentation/settings_widgets.dart';
import 'package:buff_lisa/features/settings/presentation/state/notification_state.dart';
import 'package:buff_lisa/features/web_install/presentation/web_install_ui.dart';
import 'package:buff_lisa/util/routing/routing.dart';
import 'package:buff_lisa/util/theme/service/theme_state.dart';
import 'package:buff_lisa/widgets/custom_interaction/presentation/custom_dialog.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:material_ui/material_ui.dart';

class Settings extends ConsumerWidget {
  const Settings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeStateProvider);
    final notificationState = ref.watch(notificationStateProvider);
    final notificationsEnabled = notificationState.value ?? false;
    final notificationSubtitle = notificationState.when(
      data: (_) => 'Choose whether Stick-It can send notifications.',
      loading: () => 'Checking notification permission…',
      error: (_, _) => 'Notification permission is unavailable.',
    );

    return SettingsPageScaffold(
      title: 'Settings',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSectionCard(
            title: 'Appearance',
            icon: Icons.palette_outlined,
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.dark_mode_outlined),
                title: const Text('Dark appearance'),
                subtitle: const Text('Use a dark color scheme'),
                value: themeMode == ThemeMode.dark,
                onChanged: (isDark) =>
                    ref.read(themeStateProvider.notifier).setTheme(!isDark),
              ),
              ListTile(
                leading: const Icon(Icons.language_outlined),
                title: const Text('Language'),
                trailing: Text(
                  'English',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const WebInstallSettingsSection(),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'Notifications',
            icon: Icons.notifications_outlined,
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('All notifications'),
                subtitle: Text(notificationSubtitle),
                value: notificationsEnabled,
                onChanged: notificationState.isLoading
                    ? null
                    : (enabled) => ref
                          .read(notificationStateProvider.notifier)
                          .updatePermission(enabled),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'Account',
            icon: Icons.person_outline,
            children: [
              _navigationTile(
                context,
                icon: Icons.person_outline,
                title: 'Edit profile',
                routeName: 'profileSettings',
              ),
              _navigationTile(
                context,
                icon: Icons.lock_outline,
                title: 'Change password',
                routeName: 'pswSettings',
              ),
              _navigationTile(
                context,
                icon: Icons.mail_outline,
                title: 'Change email',
                routeName: 'emailSettings',
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'Privacy & data',
            icon: Icons.shield_outlined,
            children: [
              _navigationTile(
                context,
                icon: Icons.hide_image_outlined,
                title: 'Hidden posts',
                routeName: 'hiddenPostSettings',
              ),
              _navigationTile(
                context,
                icon: Icons.person_off_outlined,
                title: 'Hidden users',
                routeName: 'hiddenUserSettings',
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('Clear cached data'),
                subtitle: const Text(
                  'Removes cached photos and data on this device',
                ),
                trailing: OutlinedButton(
                  onPressed: () => _confirmDeleteCache(context),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                    side: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Clear'),
                ),
                onTap: () => _confirmDeleteCache(context),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'About',
            icon: Icons.info_outline,
            children: [
              ListTile(
                leading: const Icon(Icons.support_agent_outlined),
                title: const Text('Contact developer'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.pushNamed(
                  'report',
                  extra: ['Bug', 'Feature Request', 'Other'],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.star_border_rounded),
                title: const Text('Rate Stick-It'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => InAppReview.instance.openStoreListing(
                  appStoreId: dotenv.env['APPSTORE_ID'],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy policy'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => _openPolicy(
                  context,
                  ref,
                  'Privacy Policy',
                  '/public/privacy-policy',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Terms of service'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => _openPolicy(
                  context,
                  ref,
                  'Terms of Service',
                  '/public/agb',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: const Text('OpenStreetMap attribution'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => context.pushNamed(
                  'web',
                  queryParameters: {
                    'url': 'https://www.openstreetmap.org/copyright',
                    'title': 'OpenStreetMap attribution',
                  },
                ),
              ),
              ListTile(
                titleAlignment: ListTileTitleAlignment.top,
                leading: const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.share_outlined),
                ),
                title: const Text('Follow Stick-It'),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _socialButton(
                        tooltip: 'Discord',
                        icon: const _SocialBrandIcon(_SocialBrand.discord),
                        onPressed: () =>
                            clickedOnLink(dotenv.env['DISCORD_INVITE']),
                      ),
                      _socialButton(
                        tooltip: 'Instagram',
                        icon: const _SocialBrandIcon(_SocialBrand.instagram),
                        onPressed: () =>
                            clickedOnLink(dotenv.env['INSTAGRAM_URL']),
                      ),
                      _socialButton(
                        tooltip: 'GitHub',
                        icon: const _SocialBrandIcon(_SocialBrand.github),
                        onPressed: () =>
                            clickedOnLink(dotenv.env['URL_GITHUB_REPO']),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'Session',
            icon: Icons.manage_accounts_outlined,
            children: [
              ListTile(
                leading: const Icon(Icons.logout_outlined),
                title: const Text('Log out'),
                subtitle: const Text('Sign out on this device'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => CustomDialog(
                    title: 'Log out?',
                    text2: 'Log out',
                    text1: 'Cancel',
                    onPressed: () => context.goNamed('logout'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsSectionCard(
            title: 'Danger zone',
            icon: Icons.warning_amber_rounded,
            danger: true,
            children: [
              ListTile(
                leading: Icon(
                  Icons.delete_forever_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  'Delete account',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  'Permanently remove your account and data',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.pushNamed('deleteSettings'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _navigationTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String routeName,
  }) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => context.pushNamed(routeName),
  );

  Widget _socialButton({
    required String tooltip,
    required Widget icon,
    required VoidCallback onPressed,
  }) => Tooltip(
    message: tooltip,
    child: IconButton.filledTonal(
      onPressed: onPressed,
      icon: icon,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    ),
  );

  void _openPolicy(
    BuildContext context,
    WidgetRef ref,
    String title,
    String path,
  ) {
    final host = ref.read(globalDataServiceProvider).host;
    context.pushNamed(
      'web',
      queryParameters: {'url': '$host$path', 'title': title},
    );
  }

  Future<void> _confirmDeleteCache(BuildContext context) async {
    final delete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(dialogContext).colorScheme.error,
        ),
        title: const Text('Delete cached app data?'),
        content: const Text(
          'This removes downloaded data from this device and loads it again. '
          'You stay signed in. Any posts that have not synced to the server '
          'will be lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete cache'),
          ),
        ],
      ),
    );
    if (delete == true && context.mounted) {
      context.goNamed('logout', queryParameters: {'cacheOnly': 'true'});
    }
  }
}

enum _SocialBrand { discord, instagram, github }

class _SocialBrandIcon extends StatelessWidget {
  const _SocialBrandIcon(this.brand);

  final _SocialBrand brand;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSecondaryContainer;
    return SizedBox(
      width: 22,
      height: 22,
      child: CustomPaint(painter: _SocialBrandPainter(brand, color)),
    );
  }
}

class _SocialBrandPainter extends CustomPainter {
  const _SocialBrandPainter(this.brand, this.color);

  final _SocialBrand brand;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    canvas.scale(scale, scale);
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (brand) {
      case _SocialBrand.instagram:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(3, 3, 18, 18),
            const Radius.circular(5),
          ),
          stroke,
        );
        canvas.drawCircle(const Offset(12, 12), 4.2, stroke);
        canvas.drawCircle(const Offset(17.3, 6.7), 1.2, fill);
      case _SocialBrand.discord:
        final body = Path()
          ..moveTo(19.2, 5.4)
          ..cubicTo(17.8, 4.7, 16.3, 4.3, 14.8, 4.0)
          ..lineTo(14.3, 5.1)
          ..cubicTo(12.8, 4.9, 11.2, 4.9, 9.7, 5.1)
          ..lineTo(9.2, 4.0)
          ..cubicTo(7.7, 4.3, 6.2, 4.7, 4.8, 5.4)
          ..cubicTo(2.1, 9.4, 1.3, 13.4, 1.7, 17.3)
          ..cubicTo(3.5, 18.6, 5.3, 19.4, 7.1, 20.0)
          ..lineTo(8.3, 18.1)
          ..cubicTo(7.5, 17.8, 6.8, 17.4, 6.1, 17.0)
          ..lineTo(6.5, 16.6)
          ..cubicTo(10.0, 18.3, 14.0, 18.3, 17.5, 16.6)
          ..lineTo(17.9, 17.0)
          ..cubicTo(17.2, 17.4, 16.5, 17.8, 15.7, 18.1)
          ..lineTo(16.9, 20.0)
          ..cubicTo(18.7, 19.4, 20.5, 18.6, 22.3, 17.3)
          ..cubicTo(22.8, 12.8, 21.5, 8.9, 19.2, 5.4)
          ..close();
        body.fillType = PathFillType.evenOdd;
        body.addOval(Rect.fromCircle(center: const Offset(8.8, 13.2), radius: 1.7));
        body.addOval(Rect.fromCircle(center: const Offset(15.2, 13.2), radius: 1.7));
        canvas.drawPath(body, fill);
      case _SocialBrand.github:
        final path = Path()
          ..moveTo(12, 2.2)
          ..cubicTo(6.5, 2.2, 2, 6.7, 2, 12.2)
          ..cubicTo(2, 16.6, 4.9, 20.4, 8.8, 21.7)
          ..cubicTo(9.3, 21.8, 9.5, 21.5, 9.5, 21.2)
          ..lineTo(9.5, 19.5)
          ..cubicTo(6.7, 20.1, 6.1, 18.2, 6.1, 18.2)
          ..cubicTo(5.7, 17.1, 5.0, 16.8, 5.0, 16.8)
          ..cubicTo(4.1, 16.2, 5.1, 16.2, 5.1, 16.2)
          ..cubicTo(6.1, 16.3, 6.6, 17.2, 6.6, 17.2)
          ..cubicTo(7.5, 18.7, 8.9, 18.3, 9.5, 18.0)
          ..cubicTo(9.6, 17.4, 9.9, 16.9, 10.1, 16.7)
          ..cubicTo(7.9, 16.4, 5.6, 15.6, 5.6, 11.7)
          ..cubicTo(5.6, 10.6, 6.0, 9.7, 6.6, 9.0)
          ..cubicTo(6.5, 8.8, 6.2, 7.7, 6.7, 6.4)
          ..cubicTo(6.7, 6.4, 7.6, 6.1, 9.5, 7.4)
          ..cubicTo(10.3, 7.2, 11.1, 7.1, 12.0, 7.1)
          ..cubicTo(12.9, 7.1, 13.7, 7.2, 14.5, 7.4)
          ..cubicTo(16.4, 6.1, 17.3, 6.4, 17.3, 6.4)
          ..cubicTo(17.8, 7.7, 17.5, 8.8, 17.4, 9.0)
          ..cubicTo(18.0, 9.7, 18.4, 10.6, 18.4, 11.7)
          ..cubicTo(18.4, 15.6, 16.1, 16.4, 13.9, 16.7)
          ..cubicTo(14.2, 17.0, 14.5, 17.6, 14.5, 18.5)
          ..lineTo(14.5, 21.2)
          ..cubicTo(14.5, 21.5, 14.7, 21.8, 15.2, 21.7)
          ..cubicTo(19.1, 20.4, 22.0, 16.6, 22.0, 12.2)
          ..cubicTo(22.0, 6.7, 17.5, 2.2, 12.0, 2.2)
          ..close();
        canvas.drawPath(path, fill);
    }
  }

  @override
  bool shouldRepaint(_SocialBrandPainter oldDelegate) =>
      oldDelegate.brand != brand || oldDelegate.color != color;
}
