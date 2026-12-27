import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Some Android pickers return to Flutter without completing the plugin call.
Future<T?> pickGoogleAccount<T>(Future<T?> Function() open) async {
  final returned = Completer<T?>();
  Timer? timer;
  var leftApp = false;
  final lifecycle = AppLifecycleListener(onStateChange: (state) {
    timer?.cancel();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      leftApp = true;
    } else if (leftApp && state == AppLifecycleState.resumed) {
      timer = Timer(const Duration(seconds: 5), () {
        if (!returned.isCompleted) returned.complete(null);
      });
    }
  });
  try {
    return await Future.any([open(), returned.future]);
  } on PlatformException catch (error) {
    if (error.code == 'sign_in_canceled' ||
        RegExp(r'\b(12501|RESULT_CANCELED)\b').hasMatch(error.message ?? '')) {
      return null;
    }
    rethrow;
  } finally {
    timer?.cancel();
    lifecycle.dispose();
  }
}
