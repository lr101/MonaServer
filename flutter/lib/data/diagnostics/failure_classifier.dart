import 'dart:async';
import 'dart:io';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/repository/image_repository.dart'
    show ImageDownloadException;
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/photo_library.dart'
    show PhotoRevokedException;
import 'package:drift/drift.dart' show DriftWrappedException;
import 'package:flutter/painting.dart' show NetworkImageLoadException;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:geolocator/geolocator.dart'
    show
        LocationServiceDisabledException,
        PermissionDeniedException,
        PositionUpdateException;
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';

FailureCategory? classifyFailure(Object error) => switch (error) {
  ProviderException(:final exception) => classifyFailure(exception),
  ApiException(:final innerException?) => classifyFailure(innerException),
  ApiException(:final code) => _classifyStatus(code),
  BatchReadFailure(status: 404) => null,
  BatchReadFailure(:final status) => _classifyStatus(status),
  ImageDownloadException(statusCode: 404) => null,
  ImageDownloadException(:final statusCode) => _classifyStatus(statusCode),
  BatchReadDisposedException() ||
  PhotoRevokedException() ||
  InvalidRefreshCredentialsException() ||
  NetworkImageLoadException() ||
  TimeoutException() ||
  PermissionDeniedException() ||
  LocationServiceDisabledException() ||
  PositionUpdateException() ||
  http.ClientException() => null,
  FileSystemException() || DriftWrappedException() => FailureCategory.storage,
  IOException() => null,
  FormatException() => FailureCategory.malformedData,
  PlatformException() || MissingPluginException() => FailureCategory.platform,
  Error() => FailureCategory.programming,
  _ => FailureCategory.unexpected,
};

FailureCategory? _classifyStatus(int status) => switch (status) {
  408 || 429 || 502 || 503 || 504 => null,
  >= 500 => FailureCategory.server,
  _ => FailureCategory.rejected,
};
