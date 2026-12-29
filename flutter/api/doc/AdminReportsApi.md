# openapi.api.AdminReportsApi

## Load the API package
```dart
import 'package:openapi/api.dart';
```

All URIs are relative to *https://stick-it.lr-projects.de*

Method | HTTP request | Description
------------- | ------------- | -------------
[**addAdminReportNote**](AdminReportsApi.md#addadminreportnote) | **POST** /api/v3/admin/reports/{reportId}/notes | Add an administrative report note
[**getAdminReport**](AdminReportsApi.md#getadminreport) | **GET** /api/v3/admin/reports/{reportId} | Read one report and its notes
[**listAdminReportNotes**](AdminReportsApi.md#listadminreportnotes) | **GET** /api/v3/admin/reports/{reportId}/notes | List all administrative report notes
[**listAdminReports**](AdminReportsApi.md#listadminreports) | **GET** /api/v3/admin/reports | List reports for administrative review
[**updateAdminReport**](AdminReportsApi.md#updateadminreport) | **PATCH** /api/v3/admin/reports/{reportId} | Apply a revision-checked report transition


# **addAdminReportNote**
> AdminReportNoteDto addAdminReportNote(reportId, adminReportNoteRequestDto)

Add an administrative report note

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminReportsApi();
final reportId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Report identifier.
final adminReportNoteRequestDto = AdminReportNoteRequestDto(); // AdminReportNoteRequestDto |

try {
    final result = api_instance.addAdminReportNote(reportId, adminReportNoteRequestDto);
    print(result);
} catch (e) {
    print('Exception when calling AdminReportsApi->addAdminReportNote: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **reportId** | **String**| Report identifier. |
 **adminReportNoteRequestDto** | [**AdminReportNoteRequestDto**](AdminReportNoteRequestDto.md)|  |

### Return type

[**AdminReportNoteDto**](AdminReportNoteDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **getAdminReport**
> AdminReportDto getAdminReport(reportId, revision)

Read one report and its notes

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminReportsApi();
final reportId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Report identifier.
final revision = 789; // int | Optional revision requested by the client.

try {
    final result = api_instance.getAdminReport(reportId, revision);
    print(result);
} catch (e) {
    print('Exception when calling AdminReportsApi->getAdminReport: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **reportId** | **String**| Report identifier. |
 **revision** | **int**| Optional revision requested by the client. | [optional]

### Return type

[**AdminReportDto**](AdminReportDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **listAdminReportNotes**
> AdminReportNotePageDto listAdminReportNotes(reportId, cursor, limit)

List all administrative report notes

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminReportsApi();
final reportId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Report identifier.
final cursor = cursor_example; // String | Opaque cursor returned by the preceding page.
final limit = 56; // int | Maximum number of records in the page; defaults to 25 and is capped at 100.

try {
    final result = api_instance.listAdminReportNotes(reportId, cursor, limit);
    print(result);
} catch (e) {
    print('Exception when calling AdminReportsApi->listAdminReportNotes: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **reportId** | **String**| Report identifier. |
 **cursor** | **String**| Opaque cursor returned by the preceding page. | [optional]
 **limit** | **int**| Maximum number of records in the page; defaults to 25 and is capped at 100. | [optional] [default to 25]

### Return type

[**AdminReportNotePageDto**](AdminReportNotePageDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **listAdminReports**
> AdminReportPageDto listAdminReports(cursor, limit, status, search)

List reports for administrative review

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminReportsApi();
final cursor = cursor_example; // String | Opaque cursor returned by the preceding page.
final limit = 56; // int | Maximum number of records in the page; defaults to 25 and is capped at 100.
final status = ; // AdminReportStatus | Restrict reports to one review state.
final search = search_example; // String | Search bounded report text or target identity.

try {
    final result = api_instance.listAdminReports(cursor, limit, status, search);
    print(result);
} catch (e) {
    print('Exception when calling AdminReportsApi->listAdminReports: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **cursor** | **String**| Opaque cursor returned by the preceding page. | [optional]
 **limit** | **int**| Maximum number of records in the page; defaults to 25 and is capped at 100. | [optional] [default to 25]
 **status** | [**AdminReportStatus**](.md)| Restrict reports to one review state. | [optional]
 **search** | **String**| Search bounded report text or target identity. | [optional]

### Return type

[**AdminReportPageDto**](AdminReportPageDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **updateAdminReport**
> AdminReportDto updateAdminReport(reportId, adminReportUpdateRequestDto)

Apply a revision-checked report transition

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminReportsApi();
final reportId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Report identifier.
final adminReportUpdateRequestDto = AdminReportUpdateRequestDto(); // AdminReportUpdateRequestDto |

try {
    final result = api_instance.updateAdminReport(reportId, adminReportUpdateRequestDto);
    print(result);
} catch (e) {
    print('Exception when calling AdminReportsApi->updateAdminReport: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **reportId** | **String**| Report identifier. |
 **adminReportUpdateRequestDto** | [**AdminReportUpdateRequestDto**](AdminReportUpdateRequestDto.md)|  |

### Return type

[**AdminReportDto**](AdminReportDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)
