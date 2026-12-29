import 'package:openapi/api.dart';
import 'package:test/test.dart';

void main() {
  test('moderator updates preserve omitted versus explicit false', () {
    final unchanged = AdminUserUpdateDto(expectedAuthGeneration: 1);
    expect(unchanged.isAdmin, isNull);
    expect(unchanged.toJson()['isAdmin'], isNull);

    final revoked = AdminUserUpdateDto(
      expectedAuthGeneration: 1,
      isAdmin: false,
    );
    expect(revoked.toJson()['isAdmin'], isFalse);

    final decoded = AdminUserUpdateDto.fromJson(<String, dynamic>{
      'expectedAuthGeneration': 1,
    });
    expect(decoded!.isAdmin, isNull);
  });
}
