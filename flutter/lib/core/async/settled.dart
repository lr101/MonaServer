Future<void> settled(Future<Object?> sharedOperation) =>
    sharedOperation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        // ignore: silent_catch, only for operations whose failure another listener already receives
      },
    );
