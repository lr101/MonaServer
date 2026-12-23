import 'package:openapi/api.dart';

/// The result kind the server answers a batch-read item with.
BatchReadResultKindEnum batchResultKind(BatchReadItemKindEnum kind) =>
    BatchReadResultKindEnum.fromJson(kind.value)!;
