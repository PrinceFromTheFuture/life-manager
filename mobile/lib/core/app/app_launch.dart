import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the phone asked the app to open — a home-screen widget tap.
///
/// The ask can arrive before anything is listening (a cold start), so it is
/// held in [pending] until the shell takes it.
abstract final class AppLaunch {
  static const MethodChannel _channel = MethodChannel('spindle/android');

  static const String calendar = 'calendar';

  /// Bumped on every ask, so the same app asked twice still notifies.
  static final ValueNotifier<int> asks = ValueNotifier(0);

  static String? _pending;

  /// The app last asked for, cleared by reading it.
  static String? take() {
    final app = _pending;
    _pending = null;
    return app;
  }

  static void listen() {
    if (kIsWeb || !Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _ask(call.arguments as String?);
    });
    unawaited(
      _channel.invokeMethod<String>('launchTarget').then(_ask, onError: (Object _) {}),
    );
  }

  static void _ask(String? app) {
    if (app == null) return;
    _pending = app;
    asks.value++;
  }
}
