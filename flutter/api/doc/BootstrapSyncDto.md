# openapi.model.BootstrapSyncDto

## Load the model package
```dart
import 'package:openapi/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**achievements** | [**List<UserAchievementsDtoInner>**](UserAchievementsDtoInner.md) |  | [default to const []]
**achievementsUnchanged** | **bool** |  | [optional]
**deletedPins** | **List<String>** |  | [default to const []]
**fullSync** | **bool** |  |
**groupPinDesigns** | [**Map<String, GroupPinDesignCatalogDto>**](GroupPinDesignCatalogDto.md) |  | [default to const {}]
**groups** | [**List<GroupDto>**](GroupDto.md) |  | [default to const []]
**pins** | [**List<PinWithOptionalImageDto>**](PinWithOptionalImageDto.md) |  | [default to const []]
**profilePinIds** | **List<String>** |  | [default to const []]
**syncCursor** | [**DateTime**](DateTime.md) |  |
**user** | [**UserInfoDto**](UserInfoDto.md) |  |
**userLikeCount** | **int** |  |
**userProfileImage** | **String** |  | [optional]
**userProfileImageSmall** | **String** |  | [optional]
**userXp** | [**UserXpDto**](UserXpDto.md) |  |

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)
