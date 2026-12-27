import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:my_flutter_app/functions_client.dart';

void main() {
  const uploadBase = String.fromEnvironment('UPLOAD_FUNCTIONS_BASE_URL');
  test('Android uploads use the hosted service without a build flag', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final base = uploadBase.isEmpty
        ? 'https://roadsense-upload-2026.azurewebsites.net'
        : uploadBase;
    final callable = Uri.parse(
      '${base.replaceFirst(RegExp(r'/+$'), '')}/issueReportUploadUrl',
    );
    final client = FirebaseFunctionsClient(
      idTokenProvider: () async => 'test-id-token',
      httpClient: MockClient((request) async {
        expect(request.url, callable);
        expect(request.headers['Authorization'], 'Bearer test-id-token');
        return http.Response('{"result":{"ok":true}}', 200);
      }),
    );
    expect(client.candidateEndpointUris('issueReportUploadUrl'), [callable]);
    expect(await client.call('issueReportUploadUrl'), {'ok': true});
    expect(
      client.candidateEndpointUris('getVerificationStatus').single.host,
      endsWith('.cloudfunctions.net'),
    );
  });
}
