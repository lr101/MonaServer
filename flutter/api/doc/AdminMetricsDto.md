# openapi.model.AdminMetricsDto

## Load the model package
```dart
import 'package:openapi/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**dailyActiveUsers** | **int** |  |
**emailsFailed** | **int** |  |
**emailsPending** | **int** |  |
**emailsSent** | **int** |  |
**monthlyActiveUsers** | **int** |  |
**newGroups** | **int** |  |
**newGroupsPrevious** | **int** |  |
**newLikes** | **int** |  |
**newLikesPrevious** | **int** |  |
**newPhotos** | **int** |  |
**newPhotosPrevious** | **int** |  |
**newPins** | **int** |  |
**newPinsPrevious** | **int** |  |
**newUsers** | **int** |  |
**newUsersPrevious** | **int** |  |
**openReports** | **int** |  |
**totalGroups** | **int** |  |
**totalLikes** | **int** |  |
**totalPhotos** | **int** |  |
**totalPins** | **int** |  |
**totalUsers** | **int** |  |
**verifiedUsers** | **int** |  |
**weeklyActiveUsers** | **int** |  |
**daily** | [**List<AdminMetricsDayDto>**](AdminMetricsDayDto.md) | One entry per UTC day, oldest first, including days without activity. | [default to const []]
**generatedAt** | [**DateTime**](DateTime.md) |  |

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)
