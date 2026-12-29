import 'package:flutter_cache_manager/flutter_cache_manager.dart';

BaseCacheManager createPlatformRemoteImageCacheManager() =>
    AppRemoteImageCacheManager();

class AppRemoteImageCacheManager extends CacheManager with ImageCacheManager {
  AppRemoteImageCacheManager()
    : super(
        Config(
          DefaultCacheManager.key,
          stalePeriod: const Duration(days: 30),
          maxNrOfCacheObjects: 1000,
        ),
      );
}
