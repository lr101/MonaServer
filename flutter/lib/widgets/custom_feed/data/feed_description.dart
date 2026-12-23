import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'feed_description.g.dart';

@riverpod
class FeedDescription extends _$FeedDescription {
  @override
  bool build(String pinId) {
    return false;
  }

  void toggle() {
    state = !state;
  }
}
