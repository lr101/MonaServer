# openapi.api.AdminCampaignsApi

## Load the API package
```dart
import 'package:openapi/api.dart';
```

All URIs are relative to *https://stick-it.lr-projects.de*

Method | HTTP request | Description
------------- | ------------- | -------------
[**archiveAdminCampaign**](AdminCampaignsApi.md#archiveadmincampaign) | **POST** /api/v3/admin/campaigns/{campaignId}/archive | Archive a campaign
[**createAdminCampaign**](AdminCampaignsApi.md#createadmincampaign) | **POST** /api/v3/admin/campaigns | Create a content-only campaign
[**deleteAdminCampaign**](AdminCampaignsApi.md#deleteadmincampaign) | **DELETE** /api/v3/admin/campaigns/{campaignId} | Delete a draft campaign
[**getAdminCampaign**](AdminCampaignsApi.md#getadmincampaign) | **GET** /api/v3/admin/campaigns/{campaignId} | Get a content-only campaign
[**listAdminCampaigns**](AdminCampaignsApi.md#listadmincampaigns) | **GET** /api/v3/admin/campaigns | List content-only campaigns
[**updateAdminCampaign**](AdminCampaignsApi.md#updateadmincampaign) | **PATCH** /api/v3/admin/campaigns/{campaignId} | Update a content-only campaign


# **archiveAdminCampaign**
> AdminCampaignDto archiveAdminCampaign(campaignId, adminCampaignRevisionRequestDto)

Archive a campaign

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final campaignId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Stable campaign identifier.
final adminCampaignRevisionRequestDto = AdminCampaignRevisionRequestDto(); // AdminCampaignRevisionRequestDto |

try {
    final result = api_instance.archiveAdminCampaign(campaignId, adminCampaignRevisionRequestDto);
    print(result);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->archiveAdminCampaign: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **campaignId** | **String**| Stable campaign identifier. |
 **adminCampaignRevisionRequestDto** | [**AdminCampaignRevisionRequestDto**](AdminCampaignRevisionRequestDto.md)|  |

### Return type

[**AdminCampaignDto**](AdminCampaignDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **createAdminCampaign**
> AdminCampaignDto createAdminCampaign(adminCampaignCreateRequestDto)

Create a content-only campaign

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final adminCampaignCreateRequestDto = AdminCampaignCreateRequestDto(); // AdminCampaignCreateRequestDto |

try {
    final result = api_instance.createAdminCampaign(adminCampaignCreateRequestDto);
    print(result);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->createAdminCampaign: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **adminCampaignCreateRequestDto** | [**AdminCampaignCreateRequestDto**](AdminCampaignCreateRequestDto.md)|  |

### Return type

[**AdminCampaignDto**](AdminCampaignDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **deleteAdminCampaign**
> deleteAdminCampaign(campaignId, adminCampaignRevisionRequestDto)

Delete a draft campaign

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final campaignId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Stable campaign identifier.
final adminCampaignRevisionRequestDto = AdminCampaignRevisionRequestDto(); // AdminCampaignRevisionRequestDto |

try {
    api_instance.deleteAdminCampaign(campaignId, adminCampaignRevisionRequestDto);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->deleteAdminCampaign: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **campaignId** | **String**| Stable campaign identifier. |
 **adminCampaignRevisionRequestDto** | [**AdminCampaignRevisionRequestDto**](AdminCampaignRevisionRequestDto.md)|  |

### Return type

void (empty response body)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **getAdminCampaign**
> AdminCampaignDto getAdminCampaign(campaignId)

Get a content-only campaign

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final campaignId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Stable campaign identifier.

try {
    final result = api_instance.getAdminCampaign(campaignId);
    print(result);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->getAdminCampaign: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **campaignId** | **String**| Stable campaign identifier. |

### Return type

[**AdminCampaignDto**](AdminCampaignDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **listAdminCampaigns**
> AdminCampaignPageDto listAdminCampaigns(cursor, limit)

List content-only campaigns

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final cursor = cursor_example; // String | Opaque cursor returned by the preceding page.
final limit = 56; // int | Maximum number of records in the page; defaults to 25 and is capped at 100.

try {
    final result = api_instance.listAdminCampaigns(cursor, limit);
    print(result);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->listAdminCampaigns: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **cursor** | **String**| Opaque cursor returned by the preceding page. | [optional]
 **limit** | **int**| Maximum number of records in the page; defaults to 25 and is capped at 100. | [optional] [default to 25]

### Return type

[**AdminCampaignPageDto**](AdminCampaignPageDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: Not defined
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

# **updateAdminCampaign**
> AdminCampaignDto updateAdminCampaign(campaignId, adminCampaignUpdateRequestDto)

Update a content-only campaign

### Example
```dart
import 'package:openapi/api.dart';

final api_instance = AdminCampaignsApi();
final campaignId = 38400000-8cf0-11bd-b23e-10b96e4ef00d; // String | Stable campaign identifier.
final adminCampaignUpdateRequestDto = AdminCampaignUpdateRequestDto(); // AdminCampaignUpdateRequestDto |

try {
    final result = api_instance.updateAdminCampaign(campaignId, adminCampaignUpdateRequestDto);
    print(result);
} catch (e) {
    print('Exception when calling AdminCampaignsApi->updateAdminCampaign: $e\n');
}
```

### Parameters

Name | Type | Description  | Notes
------------- | ------------- | ------------- | -------------
 **campaignId** | **String**| Stable campaign identifier. |
 **adminCampaignUpdateRequestDto** | [**AdminCampaignUpdateRequestDto**](AdminCampaignUpdateRequestDto.md)|  |

### Return type

[**AdminCampaignDto**](AdminCampaignDto.md)

### Authorization

No authorization required

### HTTP request headers

 - **Content-Type**: application/json
 - **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)
