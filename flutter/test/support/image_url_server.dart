import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';

class ImageUrlServer extends ApiClient {
  final photos = <String, PinPhotoDto>{};
  final batchUrls = <String, String?>{};
  final resolved = <List<String>>[];
  final batched = <List<String>>[];
  final histories = <String>[];
  Object? resolveError;
  Object? batchError;
  Object? historyError;
  int missingBatchStatus = 404;
  Completer<void>? resolveGate;
  Completer<void>? historyGate;
  Completer<void>? batchGate;

  int get requests => resolved.length + batched.length + histories.length;

  @override
  Future<http.Response> invokeAPI(
    String path,
    String method,
    List<QueryParam> queryParams,
    Object? body,
    Map<String, String> headerParams,
    Map<String, String> formParams,
    String? contentType,
  ) async {
    if (path == '/api/v2/photos/resolve') {
      final ids = ((body! as Map<String, Object?>)['photoIds']! as List)
          .cast<String>();
      resolved.add(ids);
      await resolveGate?.future;
      if (resolveError case final error?) throw error;
      return _json({
        'items': [
          for (final id in ids)
            if (photos[id] case final photo?)
              {'photoId': id, 'status': 200, 'photo': photo.toJson()}
            else
              {'photoId': id, 'status': 404},
        ],
      });
    }
    if (path == '/api/v3/batch') {
      final items = (body! as BatchReadRequest).requests;
      batched.add([for (final i in items) '${i.kind.value}:${i.id}']);
      await batchGate?.future;
      if (batchError case final error?) throw error;
      return _json({
        'results': [
          for (final i in items)
            {
              'kind': i.kind.value,
              'id': i.id,
              'status': batchUrls.containsKey('${i.kind.value}:${i.id}')
                  ? 200
                  : missingBatchStatus,
              'imageUrl': batchUrls['${i.kind.value}:${i.id}'],
            },
        ],
      });
    }
    if (path.endsWith('/photos')) {
      final pinId = path.split('/').reversed.elementAt(1);
      histories.add(pinId);
      await historyGate?.future;
      if (historyError case final error?) throw error;
      return _json([
        for (final photo in photos.values)
          if (photo.pinId == pinId) photo.toJson(),
      ]);
    }
    throw StateError('Unexpected request to $path');
  }

  http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );
}

ProviderContainer imageUrlContainer(
  ImageUrlServer server, {
  List<Override> overrides = const [],
}) {
  final database = AppDatabase(NativeDatabase.memory());
  addTearDown(database.close);
  final container = ProviderContainer(
    overrides: [
      ...imageUrlOverrides(server, database, refreshToken: 'one'),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

List<Override> imageUrlOverrides(
  ImageUrlServer server,
  AppDatabase database, {
  required String refreshToken,
}) => [
  accountDatabaseProvider.overrideWithValue(database),
  openApiConfigProvider.overrideWithValue(server),
  globalDataServiceProvider.overrideWithValue(
    GlobalDataDto(
      userId: 'alice',
      refreshToken: refreshToken,
      cameras: const [],
    ),
  ),
];

PinPhotoDto servedPhoto(
  String id, {
  String pinId = 'pin',
  String signature = 'fresh',
}) => PinPhotoDto(
  id: id,
  pinId: pinId,
  contributorId: 'alice',
  contributorUsername: 'Alice',
  observedAt: DateTime.utc(2026),
  isOriginal: id == pinId,
  image: 'https://images.test/$id.png?signature=$signature',
  imageThumbnail: 'https://images.test/$id.thumb.png?signature=$signature',
);

PinEntity servedPin(String id) => PinEntity(
  pinId: id,
  latitude: 0,
  longitude: 0,
  creator: 'alice',
  groupId: 'group',
  creationDate: DateTime.utc(2026),
  ttl: DateTime.utc(2026),
  lastSynced: DateTime.utc(2026),
  onlySession: false,
);
