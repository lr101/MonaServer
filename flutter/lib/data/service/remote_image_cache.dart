import 'package:buff_lisa/data/service/remote_image_cache_io.dart'
    if (dart.library.js_interop) 'package:buff_lisa/data/service/remote_image_cache_web.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

BaseCacheManager createRemoteImageCacheManager() =>
    createPlatformRemoteImageCacheManager();
