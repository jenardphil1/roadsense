import 'package:flutter_test/flutter_test.dart';
import 'package:my_flutter_app/auth_screen.dart';

void main() {
  test('existing email registration explains how to use either method', () {
    final notice = authMethodNotice(
      'email-already-in-use',
      attemptedGoogle: false,
    )!;

    expect(notice.title, 'Email already registered');
    expect(notice.message, contains('Continue with Google'));
    expect(notice.message, contains('go to Sign In'));
  });

  test('email sign-in failures give conditional Google and reset guidance', () {
    for (final code in [
      'invalid-credential',
      'wrong-password',
      'user-not-found',
    ]) {
      final notice = authMethodNotice(code, attemptedGoogle: false)!;

      expect(notice.message, contains('If you registered with Google'));
      expect(notice.message, contains('Forgot Password?'));
    }
  });

  test('confirmed Google conflict directs users to their original method', () {
    final notice = authMethodNotice(
      'account-exists-with-different-credential',
      attemptedGoogle: true,
    )!;

    expect(notice.title, 'Use your original sign-in method');
    expect(
      notice.message,
      contains('If you registered with email and password'),
    );
  });

  test('other Google errors keep their existing handling', () {
    for (final code in [
      'invalid-credential',
      'popup-blocked',
      'network-request-failed',
    ]) {
      expect(authMethodNotice(code, attemptedGoogle: true), isNull);
    }
  });
}
