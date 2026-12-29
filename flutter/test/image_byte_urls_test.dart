import 'dart:async';

import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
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
  late Set<String> empty;
  late Set<String> unreachable;
  Completer<void>? gate;

  setUp(() {
    server = ImageUrlServer();
    container = imageUrlContainer(server);
    downloads = [];
    statuses = {};
    empty = {};
    unreachable = {};
    gate = null;
  });

  Future<void> online(Future<void> Function() body) => http.runWithClient(
    body,
    () => MockClient((request) async {
      final url = '${request.url}';
      downloads.add(url);
      await gate?.future;
      if (unreachable.contains(url)) throw http.ClientException('offline');
      return http.Response.bytes(
        empty.contains(url) ? [] : url.codeUnits,
        statuses[url] ?? 200,
      );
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
      const bad = 'https://images.test/bad';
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
          expect(container.read(photoLibraryProvider.exists), isFalse);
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

      for (final (failure, fail, remembered)
          in <(String, void Function(), bool)>[
            ('403', () => statuses[bad] = 403, false),
            ('500', () => statuses[bad] = 500, false),
            ('404', () => statuses[bad] = 404, true),
            ('empty', () => empty.add(bad), true),
            ('unreachable', () => unreachable.add(bad), false),
          ]) {
        Future<void> failOnce() async {
          server.batchUrls['${kind.name}:id'] = bad;
          fail();
          expect(await repository.fetchImage('id', false), isEmptyOrNull);
          expect(downloads, [bad]);
          server.batchUrls['${kind.name}:id'] = fresh;
          server.photos['id'] = servedPhoto('id', pinId: 'id');
        }

        test(
          'a second fetch never repeats a batch URL that was $failure',
          () => online(() async {
            await failOnce();
            final second = await repository.fetchImage('id', false);
            expect(second, remembered ? isEmptyOrNull : fresh.codeUnits);
            expect(downloads, [bad, if (!remembered) fresh]);
          }),
        );

        test(
          'a display renews a batch URL that was $failure for bytes',
          () => online(() async {
            await failOnce();
            final requests = server.requests;
            final shown = await container
                .read(remoteImageSourcesProvider)
                .resolve(
                  RemoteImageReference(kind: image, id: 'id'),
                  attempt: attempt + 2,
                );
            expect(
              shown?.url,
              image == RemoteImageKind.pin
                  ? 'https://images.test/id.png?signature=fresh'
                  : fresh,
            );
            expect(server.requests, requests + 1);
          }),
        );
      }

      test(
        'a cancelled download keeps its batch URL',
        () => online(() async {
          server.batchUrls['${kind.name}:id'] = bad;
          statuses[bad] = 403;
          gate = Completer();
          final cancellation = ImageRequestCancellation();
          final download = repository.fetchImage(
            'id',
            false,
            cancellation: cancellation,
          );
          while (downloads.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          cancellation.cancel();
          gate!.complete();
          expect(await download, isNull);
          expect(registry.lookup(kind, 'id'), bad);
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
