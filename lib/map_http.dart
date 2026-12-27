import 'dart:async';

import 'package:http/http.dart' as http;

/// Cancel the underlying download as well as the caller's wait for a response.
Future<http.Response> getMapResponse(
  http.Client client,
  Uri url, {
  required Future<void> cancel,
  required Duration timeout,
  Map<String, String> headers = const {},
}) {
  final expired = Completer<void>();
  final abort = Future.any([cancel, expired.future]);
  final request = http.AbortableRequest('GET', url, abortTrigger: abort)
    ..headers.addAll(headers);

  // Some clients ignore abortTrigger. Still release their caller promptly.
  return Future.any<http.Response>([
    client.send(request).then(http.Response.fromStream),
    abort.then((_) => throw http.RequestAbortedException(url)),
  ]).timeout(
    timeout,
    onTimeout: () {
      expired.complete();
      throw TimeoutException('Map download timed out', timeout);
    },
  );
}
