import 'dart:math' as math;

import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/profile/data/profile_tab_provider.dart';
import 'package:buff_lisa/features/profile/presentation/open_profile.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/features/progression/domain/xp_level_progress.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:buff_lisa/widgets/group_selector/presentation/group_filter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';

/// Split-corner game HUD overlaid at the top of the map:
/// - Top-left: compact player progression pill (radial XP ring, level badge,
///   username, XP telemetry, and mini progress bar) linking to Profile.
/// - Top-right: floating circular Achievements button (with claimable reward
///   count badge) and circular Map Filter trigger.
/// The center horizon remains open so the map canvas stays unobstructed.
class MapTopBar extends ConsumerWidget {
  const MapTopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    final isSessionActive = ref.watch(accountSessionProvider).isActive;
    final userId = ref.watch(userIdProvider);
    final user = ref.watch(currentUserProvider).value;
    final xpDto = isSessionActive
        ? ref.watch(userXpProvider(userId)).value
        : null;
    final xpProgress = xpDto == null ? null : XpLevelProgress.fromDto(xpDto);
    final achievements = isSessionActive
        ? ref.watch(achievementsProvider).value
        : null;
    final claimableCount = _countClaimableAchievements(achievements);

    return Row(
      key: const ValueKey('map-top-bar'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isWide ? 260 : 232),
            child: _PlayerProgressionPill(
              userId: userId,
              username: user?.username,
              xpProgress: xpProgress,
              onTap: () => openOwnProfile(context, ref),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _AchievementsHudButton(
                claimableCount: claimableCount,
                onTap: () =>
                    openOwnProfile(context, ref, tab: ProfileTab.achievements),
              ),
              const SizedBox(width: 8),
              const GroupFilterWidget(iconOnly: true, showScopeToggle: true),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlayerProgressionPill extends StatelessWidget {
  const _PlayerProgressionPill({
    required this.userId,
    required this.username,
    required this.xpProgress,
    required this.onTap,
  });

  final String userId;
  final String? username;
  final XpLevelProgress? xpProgress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final surface = isLight
        ? colors.surfaceContainerLowest
        : colors.surfaceContainerHigh;

    final displayName = (username != null && username!.trim().isNotEmpty)
        ? username!.trim()
        : 'Profile';
    final progress = xpProgress;
    final semanticsLabel = progress == null
        ? 'Profile ($displayName)'
        : progress.xpToNextLevel == 0
        ? '$displayName, Level ${progress.level}, ${progress.totalXp} XP, maximum level. Open profile'
        : '$displayName, Level ${progress.level}, ${progress.totalXp} XP, ${progress.xpToNextLevel} XP to Level ${progress.level + 1}. Open profile';

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: Tooltip(
        message: 'Open profile',
        child: Container(
          key: const ValueKey('map-player-hud-pill'),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: colors.outlineVariant.withValues(
                alpha: isLight ? 0.65 : 0.80,
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isLight ? 0.11 : 0.38),
                blurRadius: 14,
                offset: const Offset(0, 3),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: isLight ? 0.04 : 0.16),
                blurRadius: 3,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 5, 14, 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HudAvatarWithXpRing(
                      userId: userId,
                      xpProgress: progress,
                      surfaceColor: surface,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                              height: 1.15,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 1),
                          if (progress != null) ...[
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${progress.totalXp} XP',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: colors.primaryOnSurface,
                                    ),
                                  ),
                                  TextSpan(
                                    text: progress.xpToNextLevel == 0
                                        ? ' · Max level'
                                        : ' · ${progress.xpToNextLevel} to Lv ${progress.level + 1}',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 96,
                                maxWidth: 128,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: SizedBox(
                                  height: 3.5,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ColoredBox(
                                        color: colors.onSurface.withValues(
                                          alpha: isLight ? 0.10 : 0.14,
                                        ),
                                      ),
                                      TweenAnimationBuilder<double>(
                                        tween: Tween<double>(
                                          end: progress.fraction
                                              .clamp(0.0, 1.0)
                                              .toDouble(),
                                        ),
                                        duration: reduceMotion
                                            ? Duration.zero
                                            : const Duration(milliseconds: 450),
                                        curve: Curves.easeOutCubic,
                                        builder: (context, value, _) {
                                          return FractionallySizedBox(
                                            alignment: Alignment.centerLeft,
                                            widthFactor: value,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(99),
                                                gradient: const LinearGradient(
                                                  colors: [
                                                    Color(0xFFE88F1D),
                                                    Color(0xFFFFB77C),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ] else
                            Text(
                              'View profile',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HudAvatarWithXpRing extends StatelessWidget {
  const _HudAvatarWithXpRing({
    required this.userId,
    required this.xpProgress,
    required this.surfaceColor,
  });

  final String userId;
  final XpLevelProgress? xpProgress;
  final Color surfaceColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    const size = 42.0;

    final trackColor = colors.onSurface.withValues(
      alpha: isLight ? 0.12 : 0.16,
    );
    final ringColor = isLight ? colors.primaryContainer : colors.primary;
    final badgeBg = isLight ? colors.primaryOnSurface : colors.primaryContainer;
    final badgeFg = isLight ? Colors.white : colors.onPrimaryContainer;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (xpProgress != null)
            TweenAnimationBuilder<double>(
              tween: Tween<double>(
                end: xpProgress!.fraction.clamp(0.0, 1.0).toDouble(),
              ),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => CustomPaint(
                size: const Size.square(size),
                painter: _XpRingPainter(
                  progress: value,
                  trackColor: trackColor,
                  ringColor: ringColor,
                  strokeWidth: 3.0,
                ),
              ),
            )
          else
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: colors.outlineVariant.withValues(
                    alpha: isLight ? 0.75 : 0.85,
                  ),
                  width: 1.5,
                ),
              ),
            ),
          SizedBox.square(
            dimension: 32,
            child: SmallProfilePicture.user(userId: userId, radius: 13),
          ),
          if (xpProgress != null)
            Positioned(
              bottom: -4,
              child: Container(
                key: const ValueKey('map-hud-level-badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: surfaceColor, width: 1.5),
                ),
                child: Text(
                  'Lv ${xpProgress!.level}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: badgeFg,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    height: 1.0,
                    letterSpacing: 0.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _XpRingPainter extends CustomPainter {
  const _XpRingPainter({
    required this.progress,
    required this.trackColor,
    required this.ringColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color ringColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final arcPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _XpRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.ringColor != ringColor ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _AchievementsHudButton extends StatelessWidget {
  const _AchievementsHudButton({
    required this.claimableCount,
    required this.onTap,
  });

  final int claimableCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isLight = colors.brightness == Brightness.light;
    final surface = isLight
        ? colors.surfaceContainerLowest
        : colors.surfaceContainerHigh;
    final hasRewards = claimableCount > 0;
    final badgeLabel = claimableCount > 99 ? '99+' : '$claimableCount';
    final label = hasRewards
        ? 'Achievements · $claimableCount ready to collect'
        : 'Achievements';

    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              key: const ValueKey('map-achievements-button'),
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: surface,
                border: Border.all(
                  color: hasRewards
                      ? colors.primaryContainer.withValues(
                          alpha: isLight ? 0.55 : 0.65,
                        )
                      : colors.outlineVariant.withValues(
                          alpha: isLight ? 0.65 : 0.80,
                        ),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isLight ? 0.11 : 0.38,
                    ),
                    blurRadius: 14,
                    offset: const Offset(0, 3),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isLight ? 0.04 : 0.16,
                    ),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onTap,
                  child: Center(
                    child: Icon(
                      hasRewards
                          ? Icons.emoji_events_rounded
                          : Icons.emoji_events_outlined,
                      size: 20,
                      color: hasRewards
                          ? colors.primaryOnSurface
                          : colors.onSurface,
                    ),
                  ),
                ),
              ),
            ),
            if (hasRewards)
              Positioned(
                top: -3,
                right: -3,
                child: IgnorePointer(
                  child: Container(
                    key: const ValueKey('map-achievements-badge'),
                    constraints: const BoxConstraints(
                      minWidth: 19,
                      minHeight: 19,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: surface, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      badgeLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onPrimaryContainer,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

int _countClaimableAchievements(List<UserAchievementsDtoInner>? achievements) {
  if (achievements == null || achievements.isEmpty) return 0;
  var count = 0;
  for (final tier in achievements) {
    if (tier.claimed) continue;
    final ready = tier.claimable ?? _achievementProgress(tier) >= 1.0;
    if (ready) count++;
  }
  return count;
}

double _achievementProgress(UserAchievementsDtoInner achievement) {
  if (achievement.thresholdValue <= 0) return 0;
  if (!achievement.thresholdUp) {
    return achievement.currentValue <= achievement.thresholdValue ? 1 : 0;
  }
  return math.min(1, achievement.currentValue / achievement.thresholdValue);
}
