import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:my_flutter_app/resilient_tile_provider.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
  '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tile = TileCoordinates(1, 1, 3);
  const urls = ['https://example.com/tile'];
  late Directory cache;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('map_download_');
  });
  tearDown(() => cache.delete(recursive: true));

  ResilientTileProvider provider(
    http.Client client, {
    Duration timeout = const Duration(seconds: 6),
    bool Function()? isOffline,
  }) {
    final tiles = ResilientTileProvider(
      httpClient: client,
      cacheDirectoryPath: cache.path,
      requestTimeout: timeout,
      enableBackgroundPrewarm: true,
      isOfflineCheck: isOffline,
    );
    addTearDown(() async {
      await tiles.flushPendingDiskWrites();
      await tiles.dispose();
    });
    return tiles;
  }

  test(
    'overlapping readers share a download until its last reader leaves',
    () async {
      final started = Completer<void>();
      final secondLookup = Completer<void>();
      final reply = Completer<http.Response>();
      final cancel = Completer<void>();
      var hits = 0;
      final tiles = provider(
        MockClient((request) {
          if (++hits == 1) started.complete();
          return reply.future;
        }),
        isOffline: () {
          if (started.isCompleted && !secondLookup.isCompleted) {
            secondLookup.complete();
          }
          return false;
        },
      );
      final first = tiles.loadTileBytes(coordinates: tile, candidateUrls: urls);
      await started.future;
      final second = tiles.loadTileBytes(
        coordinates: tile,
        candidateUrls: urls,
        abortTrigger: cancel.future,
      );
      await secondLookup.future;
      cancel.complete();
      expect((await second).aborted, isTrue);
      reply.complete(http.Response.bytes(_png, 200));
      expect((await first).bytes, _png);
      expect(hits, 1);
    },
  );

  test('an expired disk tile read offline refreshes on reconnect', () async {
    final file = File('${cache.path}/v1/3/1_1.tile');
    await file.create(recursive: true);
    await file.writeAsBytes(_png);
    await file.setLastModified(
      DateTime.now().subtract(const Duration(days: 30)),
    );
    var offline = true;
    var hits = 0;
    final tiles = provider(
      MockClient((_) async {
        hits++;
        return http.Response.bytes(_png, 200);
      }),
      isOffline: () => offline,
    );
    expect(
      (await tiles.loadTileBytes(coordinates: tile, candidateUrls: urls)).bytes,
      _png,
    );
    expect(hits, 0);
    offline = false;
    await tiles.loadTileBytes(coordinates: tile, candidateUrls: urls);
    await tiles.loadTileBytes(coordinates: tile, candidateUrls: urls);
    expect(hits, 1);
  });

  test(
    'failed prewarming respects the tile budget even during an outage',
    () async {
      var hits = 0;
      final tiles = provider(
        MockClient((_) async {
          hits++;
          return http.Response('', 503);
        }),
      );
      await tiles.prewarmArea(
        center: const LatLng(14.8, 120.9),
        maxNewTiles: 1,
      );
      expect(hits, 4); // One tile, all four fallback hosts.
    },
  );

  test(
    'route prewarming skips cached tiles and counts new tiles only',
    () async {
      final urls = <Uri>[];
      final tiles = provider(
        MockClient((request) async {
          urls.add(request.url);
          return http.Response.bytes(_png, 200);
        }),
      );
      const point = LatLng(14.8, 120.9);
      const route = [point, point, LatLng(14.82, 120.99)];
      await tiles.prewarmRoute(route, maxNewTiles: 1);
      expect(urls, hasLength(1));
      await tiles.prewarmRoute(route, maxNewTiles: 2);
      expect(urls, hasLength(3));
      expect(urls.toSet(), hasLength(3));
    },
  );

  test(
    'disposing a map stops active downloads without trying another host',
    () async {
      final client = _HangingClient();
      final tiles = provider(client);
      final request = tiles.loadTileBytes(
        coordinates: tile,
        candidateUrls: [...urls, 'https://example.com/backup'],
      );
      await client.started.future;
      await tiles.dispose();
      expect((await request).aborted, isTrue);
      expect(client.aborted.isCompleted, isTrue);
    },
  );

  test('cancelling the last map reader aborts the HTTP transport', () async {
    final cancel = Completer<void>();
    final client = _HangingClient();
    final tiles = provider(client);
    final request = tiles.loadTileBytes(
      coordinates: tile,
      candidateUrls: urls,
      abortTrigger: cancel.future,
    );
    await client.started.future;
    cancel.complete();
    expect((await request).aborted, isTrue);
    await client.aborted.future.timeout(const Duration(seconds: 1));
  });

  test('timeout stops streaming before switching to another host', () async {
    final client = _HangingClient();
    final tiles = provider(client, timeout: const Duration(milliseconds: 50));
    final result = await tiles.loadTileBytes(
      coordinates: tile,
      candidateUrls: [...urls, 'https://example.com/backup'],
    );
    expect(result.bytes, _png);
    expect(client.aborted.isCompleted, isTrue);
  });
}

class _HangingClient extends http.BaseClient {
  final started = Completer<void>();
  final aborted = Completer<void>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/backup') {
      return http.StreamedResponse(Stream.value(_png), 200);
    }
    started.complete();
    final body = StreamController<List<int>>();
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger.then((_) {
          aborted.complete();
          unawaited(body.close());
        }),
      );
    }
    return http.StreamedResponse(body.stream, 200);
  }
}
