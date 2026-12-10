/// Failures of the file server, whatever software it runs.
class CloudException implements Exception {
  const CloudException(this.message, {this.statusCode});

  final String message;

  /// HTTP status, when the server answered.
  final int? statusCode;

  bool get isNotFound => statusCode == 404;
  bool get isForbidden => statusCode == 403;
  bool get isConflict => statusCode == 409;

  @override
  String toString() => message;
}

/// Wrong or missing credentials, or a session that could not be renewed.
class CloudAuthException extends CloudException {
  const CloudAuthException(super.message, {super.statusCode});
}

/// The server did not answer: powered off, Tailscale down, connection lost.
class CloudUnreachableException extends CloudException {
  const CloudUnreachableException(super.message);
}
