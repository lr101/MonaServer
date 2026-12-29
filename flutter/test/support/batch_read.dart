import 'package:openapi/api.dart';

BatchReadResultKindEnum batchResultKind(BatchReadItemKindEnum kind) =>
    BatchReadResultKindEnum.fromJson(kind.value)!;
