import 'package:venera/init.dart' as legacy_initialization;

/// Coordinates application startup for the MVC presentation layer.
///
/// Repeated calls during one process must not initialize plugins and storage
/// twice.
class AppController {
  AppController._();

  static final AppController instance = AppController._();

  Future<void>? _initialization;

  Future<void> initialize() {
    return _initialization ??= legacy_initialization.init();
  }
}
