import 'package:buff_lisa/features/progression/domain/xp_level_progress.dart';
import 'package:openapi/api.dart';

extension UserXpLevel on UserXpDto {
  XpLevelProgress toLevelProgress() => XpLevelProgress.fromValues(
    level: currentLevel,
    totalXp: totalXp,
    currentLevelXp: currentLevelXp,
    nextLevelXp: nextLevelXp,
  );
}

extension GroupXpLevel on GroupProgressionDto {
  XpLevelProgress toLevelProgress() => XpLevelProgress.fromValues(
    level: currentLevel,
    totalXp: totalXp,
    currentLevelXp: currentLevelXp,
    nextLevelXp: nextLevelXp,
  );
}
