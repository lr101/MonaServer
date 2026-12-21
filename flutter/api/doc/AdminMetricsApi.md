# openapi.api.AdminMetricsApi

## Load the API package
```dart
import 'package:openapi/api.dart';
```

All URIs are relative to *https://stick-it.lr-projects.de*

Method | HTTP request | Description
------------- | ------------- | -------------
[**getAdminMetrics**](AdminMetricsApi.md#getadminmetrics) | **GET** /api/v3/admin/metrics | Read aggregate dashboard metrics


# **getAdminMetrics**
> AdminMetricsDto getAdminMetrics()

Read aggregate dashboard metrics

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminMetricsApi();

try {
    final result = api_instance.getAdminMetrics();
    print(result);
} catch (e) {
    print('Exception when calling AdminMetricsApi->getAdminMetrics: $e\n');
}
```

### Parameters
This endpoint does not need any parameter.

### Return type

[**AdminMetricsDto**](AdminMetricsDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)
