/// Typed outcome for repository calls; ViewModels switch on it exhaustively.
sealed class Result<T> {
  const Result();
}

final class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

final class Err<T> extends Result<T> {
  const Err(this.failure);
  final Failure failure;
}

sealed class Failure {
  const Failure(this.message);
  final String message;
}

/// Offline or the server is unreachable: the write may have been queued.
final class NetworkFailure extends Failure {
  const NetworkFailure([super.message = 'No connection. Your work is saved and will sync.']);
}

/// Not an error for the user: the write is saved on the device and will sync.
final class QueuedOffline extends Failure {
  const QueuedOffline([super.message = 'Saved on this device. It will sync when the connection is back.']);
}

final class ValidationFailure extends Failure {
  const ValidationFailure(super.message);
}

final class AuthFailure extends Failure {
  const AuthFailure([super.message = 'Your session has expired. Sign in again.']);
}

final class ServerFailure extends Failure {
  const ServerFailure([super.message = 'Something went wrong. Try again.']);
}
