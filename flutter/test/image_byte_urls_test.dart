import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openapi/api.dart';

import 'support/image_url_server.dart';

void main() {
  late ImageUrlServer server;
  late ProviderContainer container;
  late List<String> downloads;
  late Map<String, int> statuses;

  setUp(() {
    server = ImageUrlServer();
    container = imageUrlContainer(server);
    downloads = [];
    statuses = {};
  });

  Future<void> online(Future<void> Function() body) => http.runWithClient(
    body,
    () => MockClient((request) async {
      final url = '${request.url}';
      downloads.add(url);
      return http.Response.bytes(url.codeUnits, statuses[url] ?? 200);
    }),
  );

  for (final (kind, provider, image, attempt) in [
    (
      BatchReadKind.pinImage,
      pinImageRepositoryProvider,
      RemoteImageKind.pin,
      1,
    ),
    (BatchReadKind.userImage, userImageRepoProvider, RemoteImageKind.user, 1),
    (
      BatchReadKind.groupImage,
      groupProfileRepoProvider,
      RemoteImageKind.group,
      1,
    ),
    (
      BatchReadKind.groupImageSmall,
      groupProfileSmallRepoProvider,
      RemoteImageKind.group,
      0,
    ),
  ]) {
    group('${kind.name} bytes', () {
      const supplied = 'https://images.test/supplied';
      const fresh = 'https://images.test/fresh';
      late IImageRepository repository;
      late SuppliedImageUrlRegistry registry;

      setUp(() {
        repository = container.read(provider);
        registry = container.read(suppliedImageUrlRegistryProvider);
      });

      test(
        'a supplied URL needs no URL request',
        () => online(() async {
          registry.register(kind, 'id', supplied);
          expect(await repository.fetchImage('id', false), supplied.codeUnits);
          expect(await repository.fetchImage('id', false), supplied.codeUnits);
          expect(downloads, [supplied]);
          expect(server.requests, 0);
        }),
      );

      test(
        'a rejected supplied URL is dropped and asked for once',
        () => online(() async {
          registry.register(kind, 'id', supplied);
          statuses[supplied] = 403;
          server.batchUrls['${kind.name}:id'] = fresh;
          expect(await repository.fetchImage('id', false), fresh.codeUnits);
          expect(downloads, [supplied, fresh]);
          expect(server.batched, [
            ['${kind.name}:id'],
          ]);
          expect(registry.lookup(kind, 'id'), fresh);
          final shown = await container
              .read(remoteImageSourcesProvider)
              .resolve(
                RemoteImageReference(kind: image, id: 'id'),
                attempt: attempt,
              );
          expect(shown?.url, fresh);
          expect(server.requests, 1);
        }),
      );

      test(
        'a missing image is remembered until a URL is supplied',
        () => online(() async {
          expect(await repository.fetchImage('id', false), isEmptyOrNull);
          expect(await repository.fetchImage('id', false), isEmptyOrNull);
          expect(server.requests, 1);
          registry.register(kind, 'id', supplied);
          expect(await repository.fetchImage('id', false), supplied.codeUnits);
          expect(downloads, [supplied]);
          expect(server.requests, 1);
        }),
      );

      test(
        'an image without a URL is remembered as missing',
        () => online(() async {
          server.batchUrls['${kind.name}:id'] = null;
          expect(await repository.fetchImage('id', false), isEmptyOrNull);
          expect(await repository.fetchImage('id', false), isEmptyOrNull);
          expect(server.requests, 1);
          expect(downloads, isEmpty);
        }),
      );

      test(
        'a failed URL request is not remembered',
        () => online(() async {
          server.batchError = ApiException(503, 'offline');
          expect(await repository.fetchImage('id', false), isNull);
          server
            ..batchError = null
            ..batchUrls['${kind.name}:id'] = fresh;
          expect(await repository.fetchImage('id', false), fresh.codeUnits);
          expect(server.requests, 2);
        }),
      );
    });
  }
}

final isEmptyOrNull = anyOf(isNull, isEmpty);
