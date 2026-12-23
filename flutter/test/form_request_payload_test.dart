import 'dart:convert';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/member_entity.dart';
import 'package:buff_lisa/data/repository/group_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/data/service/member_service.dart';
import 'package:buff_lisa/features/group_create/presentation/group_create.dart';
import 'package:buff_lisa/features/group_edit/presentation/group_edit.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/group_edit_template/service/group_create_service.dart';
import 'package:buff_lisa/widgets/report_issue/presentation/report_issue_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:transparent_image/transparent_image.dart';

void main() {
  testWidgets('creating a group sends every form value', (tester) async {
    final requests = <http.Request>[];
    final container = await _pump(tester, requests, const GroupCreate());
    container.read(groupCreateServiceProvider.notifier)
      ..updateProfileImage(kTransparentImage)
      ..updateVisibility(1);
    await tester.pumpAndSettle();
    await _enterGroup(tester, link: ' https://example.com ');
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/v2/groups');
    expect(jsonDecode(requests.single.body), {
      'description': 'About us',
      'name': 'New name',
      'profileImage': base64Encode(kTransparentImage),
      'visibility': 1,
      'groupAdmin': 'alice',
      'link': 'https://example.com',
      'userId': null,
    });
  });

  testWidgets('editing a group sends every form value and no pin style', (
    tester,
  ) async {
    final requests = <http.Request>[];
    await _pump(
      tester,
      requests,
      GroupEdit(groupid: 'group-id', group: _group),
    );
    await _enterGroup(tester, link: '');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(requests.single.method, 'PUT');
    expect(requests.single.url.path, '/api/v2/groups/group-id');
    expect(jsonDecode(requests.single.body), {
      'description': 'About us',
      'name': 'New name',
      'profileImage': base64Encode(kTransparentImage),
      'visibility': 1,
      'groupAdmin': 'bob',
      'link': null,
      'pinStyle': null,
    });
  });

  for (final (name, page, report, targetId, targetKind) in [
    (
      'a user before a pin',
      const ReportIssuePage(userId: ' u ', pinId: 'p', issueTypes: ['Spam']),
      'userId:  u , groupId: null, pinId: p, issueType: Spam',
      'u',
      null,
    ),
    (
      'a pin when the user is blank',
      const ReportIssuePage(userId: ' ', pinId: 'p', issueTypes: ['Spam']),
      'userId:  , groupId: null, pinId: p, issueType: Spam',
      'p',
      'pin',
    ),
    (
      'no target for a group',
      const ReportIssuePage(groupId: 'g', issueTypes: ['Spam']),
      'userId: null, groupId: g, pinId: null, issueType: Spam',
      null,
      null,
    ),
  ]) {
    testWidgets('a report targets $name', (tester) async {
      final requests = <http.Request>[];
      await _pump(tester, requests, page);
      await tester.enterText(find.byType(TextFormField), 'Please look');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      expect(requests.single.method, 'POST');
      expect(requests.single.url.path, '/api/v2/report');
      expect(jsonDecode(requests.single.body), {
        'userId': 'alice',
        'report': report,
        'message': 'Please look',
        'targetId': targetId,
        'targetKind': targetKind,
      });
    });
  }
}

Future<void> _enterGroup(WidgetTester tester, {required String link}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), ' New name ');
  await tester.enterText(fields.at(1), 'About us');
  await tester.enterText(fields.at(2), link);
  await tester.pumpAndSettle();
}

final _group = GroupEntity(
  groupId: 'group-id',
  name: 'Group',
  description: 'Description',
  visibility: 1,
  userIsMember: true,
  groupAdmin: 'bob',
  pinStyle: 'moss',
  ttl: DateTime(2027),
  onlySession: false,
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  List<http.Request> requests,
  Widget page,
) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final client = ApiClient(basePath: 'https://api.test')
    ..client = MockClient((request) async {
      requests.add(request);
      return http.Response('rejected', 400);
    });
  final container = ProviderContainer(
    overrides: [
      openApiConfigProvider.overrideWithValue(client),
      accountSessionProvider.overrideWithValue(AccountSession(true)),
      globalDataServiceProvider.overrideWithValue(
        const GlobalDataDto(userId: 'alice', refreshToken: null, cameras: []),
      ),
      groupRepositoryProvider.overrideWithValue(_Groups()),
      pinRepositoryProvider.overrideWithValue(_Pins()),
      memberServiceProvider('group-id').overrideWith(_Members.new),
      groupProfilePictureByIdProvider('group-id')
          .overrideWith((ref) => Stream.value(kTransparentImage)),
      defaultErrorImageProvider.overrideWithValue(kTransparentImage),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(container.listen(userGroupServiceProvider, (_, _) {}).close);
  addTearDown(container.listen(authServiceProvider, (_, _) {}).close);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: page),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

class _Members extends MemberService {
  @override
  Stream<List<MemberEntity>> build(String groupId) => Stream.value(const []);
}

class _Groups implements IGroupRepository {
  @override
  Stream<List<GroupEntity>> watchUserGroups() => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Pins implements IPinRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
