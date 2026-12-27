import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_flutter_app/google_account_picker.dart';

void main() {
  testWidgets('dismissed Android picker recovers and ignores late results',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final plugin = Completer<String?>();
    final result = pickGoogleAccount(() => plugin.future);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 10));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(await result, isNull);
    plugin.complete('late');
    expect(await pickGoogleAccount(() async => 'next account'), 'next account');
  });

  testWidgets('cancellation wrapped as a sign-in failure returns quietly',
      (tester) async {
    expect(await pickGoogleAccount<String>(() async {
      throw PlatformException(code: 'sign_in_failed', message: '12501:');
    }), isNull);
  });
}
