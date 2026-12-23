class JavaScriptRuntimeException implements Exception {
  final String message;

  JavaScriptRuntimeException(this.message);

  @override
  String toString() {
    return "JSException: $message";
  }
}

/// Expected termination when the owner releases a JavaScript operation.
class JsDisposedError extends StateError {
  JsDisposedError(super.message);
}

class JsResourceReleaseFailure implements Exception {
  JsResourceReleaseFailure(
    Iterable<({String resource, Object error, StackTrace stack})> failures,
  ) : failures = List.unmodifiable(failures);
  final List<({String resource, Object error, StackTrace stack})> failures;

  @override
  String toString() =>
      'JS resource release failed: ${failures.map((e) => '${e.resource}: ${e.error}').join('; ')}';
}

class JsEngineInitializationFailure implements Exception {
  JsEngineInitializationFailure(this.cause, this.cleanupError);
  final Object cause;
  final Object cleanupError;

  @override
  String toString() =>
      'JS initialization failed: $cause; cleanup: $cleanupError';
}
