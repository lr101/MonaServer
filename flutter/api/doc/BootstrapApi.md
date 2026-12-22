# openapi.api.BootstrapApi

## Load the API package
```dart
import 'package:openapi/api.dart';
```

All URIs are relative to *https://stick-it.lr-projects.de*

Method | HTTP request | Description
------------- | ------------- | -------------
[**syncBootstrap**](BootstrapApi.md#syncbootstrap) | **GET** /api/v3/sync/bootstrap | Fetch consolidated initial application state or incremental delta


# **syncBootstrap**
> BootstrapSyncDto syncBootstrap(since)

Fetch consolidated initial application state or incremental delta

Returns the authenticated user's profile, XP, like count, achievements, joined groups, custom group pin design catalogs, and deduplicated pin updates in a single response. Pass the previous syncCursor as since for incremental updates.

### Example
```dart
import 'package:openapi/api.dart';
// TODO Configure HTTP Bearer authorization: token
// Case 1. Use String Token
//defaultApiClient.getAuthentication<HttpBearerAuth>('token').setAccessToken('YOUR_ACCESS_TOKEN');
// Case 2. Use Function which generate token.
// String yourTokenGeneratorFunction() { ... }
//defaultApiClient.getAuthentication<HttpBearerAuth>('token').setAccessToken(yourTokenGeneratorFunction);

final api_instance = BootstrapApi();
final since = 2013-10-20T19:20:30+01:00; // DateTime | Optional server syncCursor timestamp from a previous bootstrap response

try {
    final result = api_instance.syncBootstrap(since);
    print(result);
} catch (e) {
    print('Exception when calling BootstrapApi->syncBootstrap: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **since** | **DateTime**| Optional server syncCursor timestamp from a previous bootstrap response | [optional]

### Return type

[**BootstrapSyncDto**](BootstrapSyncDto.md)

### Authorization

[token](../README.md#token)

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)
