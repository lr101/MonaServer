# openapi.model.PinWithOptionalImageDto

## Load the model package
```dart
import 'package:openapi/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **String** |  |
**creationDate** | [**DateTime**](DateTime.md) |  |
**latitude** | **num** |  |
**longitude** | **num** |  |
**creationUser** | **String** |  |
**image** | **String** |  | [optional]
**imageThumbnail** | **String** | Signed URL for the small server-generated pin preview. | [optional]
**imageBlurhash** | **String** | Compact BlurHash placeholder for the pin image. | [optional]
**groupId** | **String** |  |
**title** | **String** |  | [optional]
**description** | **String** |  | [optional]
**isGone** | **bool** |  | [optional] [default to false]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)
