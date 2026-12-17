import 'package:flutter/foundation.dart';

import '../data/api_client.dart';
import '../domain/form_schema.dart';

abstract class ViewModel extends ChangeNotifier {
  bool _disposed = false;
  bool _busy = false;
  ApiFailure? _failure;

  bool get busy => _busy;
  ApiFailure? get failure => _failure;

  Future<T?> run<T>(Future<T> Function() action) async {
    if (_busy || _disposed) return null;
    _busy = true;
    _failure = null;
    notifyListeners();
    try {
      return await action();
    } on ApiFailure catch (error) {
      _failure = error;
    } on UnsupportedSchema {
      _failure = const ApiFailure('unsupported_schema');
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  void clearFailure() => _failure = null;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
