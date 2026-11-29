import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/features/progression/presentation/small_profile_picture.dart';
import 'package:buff_lisa/widgets/clickable_names/presentation/clickable_group.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class FeedTimelineHeader extends ConsumerWidget {
  const FeedTimelineHeader({
    super.key,
    required this.groupId,
    required this.creationDate,
    required this.height,
    this.isRotated = false,
  });
  final String groupId;
  final DateTime creationDate;
  final double height;
  final bool isRotated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    return RotatedBox(
      quarterTurns: isRotated ? 3 : 0,
      child: Stack(
        children: [
          Column(
            children: [
              Container(width: 2, height: 100, color: colorScheme.outline),
              RotatedBox(
                quarterTurns: isRotated ? 1 : 0,
                child: ClickableGroup(
                  groupId: groupId,
                  child: SmallProfilePicture.group(
                    groupId: groupId,
                    radius: 12,
                  ),
                ),
              ),
              Container(
                width: 2,
                height: height - 130,
                color: colorScheme.outline,
              ),
            ],
          ),
          Row(
            children: [
              const SizedBox(width: 15),
              Column(
                children: [
                  SizedBox(
                    height: 95,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: RotatedBox(
                        quarterTurns: 1,
                        child: Text(
                          formatTime(),
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),
                  Align(
                    alignment: Alignment.topLeft,
                    child: ClickableGroup(
                      groupId: groupId,
                      child: RotatedBox(
                        quarterTurns: 1,
                        child: Text(
                          ref.watch(
                                groupMetadataProvider(groupId)
                                    .select((e) => e.value?.name),
                              ) ??
                              "",
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  String formatTime() {
    final DateTime now = DateTime.now().toUtc();
    final DateTime time = creationDate.toUtc();
    final difference = now.difference(time);
    if (difference.inDays >= 365) {
      return "${difference.inDays ~/ 365} years ago";
    } else if (difference.inDays >= 7) {
      return "${difference.inDays ~/ 7} weeks ago";
    } else if (difference.inDays >= 1) {
      return "${difference.inDays} days ago";
    } else if (difference.inHours >= 1) {
      return "${difference.inHours} hours ago";
    } else {
      return "${difference.inMinutes} min. ago";
    }
  }
}
