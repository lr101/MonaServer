import 'package:buff_lisa/core/session/session_status.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/widgets/custom_interaction/presentation/custom_error_snack_bar.dart';
import 'package:buff_lisa/widgets/group_edit_template/presentation/group_edit_template.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class GroupCreate extends ConsumerWidget {
  const GroupCreate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GroupEditTemplate(
      title: "Create a group",
      onSubmit: (name, description, link, profileImage, visibility) async {
        final result = await ref
            .read(userGroupServiceProvider.notifier)
            .createGroup(
              name: name,
              description: description,
              link: link,
              profileImage: profileImage,
              visibility: visibility,
              groupAdmin: ref.watch(globalDataServiceProvider).userId!,
            );
        if (result == null && context.mounted) {
          Navigator.of(context).pop();
        } else if (result != null &&
            context.mounted &&
            ref.read(globalDataServiceProvider).sessionStatus ==
                SessionStatus.signedIn) {
          CustomErrorSnackBar.message(message: result);
        }
      },
    );
  }
}
