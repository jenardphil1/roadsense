import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_flutter_app/app_design.dart';
import 'package:my_flutter_app/mobile_components.dart';
import 'package:my_flutter_app/mobile_scanner.dart';
import 'package:my_flutter_app/scanner_camera.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  test(
    'Opening while discovery runs reuses one lookup and selects the rear camera',
    () async {
      int lookups = 0;
      final ready = Completer<List<CameraDescription>>();
      final lens = ScannerStartup(
        discover: () {
          lookups++;
          return ready.future;
        },
      );
      final warm = lens.find();
      final opened = lens.find();
      expect(opened, same(warm));
      ready.complete(const [
        CameraDescription(
          name: 'front',
          lensDirection: CameraLensDirection.front,
          sensorOrientation: 0,
        ),
        CameraDescription(
          name: 'back',
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
        ),
      ]);
      expect((await opened)?.name, 'back');
      expect((await lens.find())?.name, 'back');
      expect(lookups, 1);
    },
  );

  test(
    'Unavailable lenses can be discovered again after a transient error',
    () async {
      int attempts = 0;
      final lens = ScannerStartup(
        discover: () async {
          if (++attempts == 1) throw CameraException('busy', 'not ready');
          return const [
            CameraDescription(
              name: 'external',
              lensDirection: CameraLensDirection.external,
              sensorOrientation: 0,
            ),
          ];
        },
      );
      expect(await lens.find(), isNull);
      expect((await lens.find())?.name, 'external');
    },
  );

  for (final deny in [false, true]) {
    test(
      'Permission decision waits for focus even if denied ($deny)',
      () async {
        var queries = 0;
        final scanner = ScannerStartup(
          discover: () async {
            queries++;
            return const [
              CameraDescription(
                name: 'rear',
                lensDirection: CameraLensDirection.back,
                sensorOrientation: 90,
              ),
            ];
          },
        );
        await scanner.find();
        bool finished = false;
        final permission = Completer<void>();
        final result = scanner
            .initialize(() => permission.future)
            .whenComplete(() => finished = true);
        scanner.onInactive();
        if (deny) {
          permission.completeError(
            CameraException('CameraAccessDenied', 'denied'),
          );
        } else {
          permission.complete();
        }
        await Future<void>.delayed(Duration.zero);
        expect(finished, isFalse);
        scanner.resumeOrCancel();
        if (deny) {
          await expectLater(result, throwsA(isA<CameraException>()));
        } else {
          await result;
        }
        expect(finished, isTrue);
        await scanner.find();
        expect(queries, deny ? 2 : 1);
      },
    );
  }

  test('A cancelled permission prompt never blocks another attempt', () async {
    final scanner = ScannerStartup();
    scanner.onInactive();
    scanner.onInactive();
    final waiting = scanner.foreground;
    expect(waiting, isNotNull);
    scanner.resumeOrCancel();
    scanner.resumeOrCancel();
    await waiting;
    expect(scanner.foreground, isNull);
    await scanner.initialize(() async {});
  });

  test(
    'The first shutter tap claims the in-flight exposure without duplicating it',
    () async {
      final shot = Completer<String>();
      int shots = 0;
      final frames = ScannerFrames<String>(() {
        shots++;
        return shot.future;
      });
      final analyzed = <String>[];
      final work = frames.scan((file) async => analyzed.add(file));
      final capture = frames.capture();
      shot.complete('file.jpg');
      expect(await capture, 'file.jpg');
      await work;
      expect(shots, 1);
      expect(analyzed, isEmpty);
      expect(frames.busy, isFalse);
    },
  );

  test(
    'Busy analysis skips new ticks but never blocks a manual capture',
    () async {
      final processing = Completer<void>();
      final started = Completer<void>();
      int shots = 0;
      final frames = ScannerFrames<int>(() async => ++shots);
      final work = frames.scan((photo) async {
        expect(photo, 1);
        started.complete();
        await processing.future;
      });
      await started.future;
      final idle = frames.idle;
      for (int n = 0; n < 8; n++) {
        await frames.scan((_) async => fail('queued old frame'));
      }
      expect(await frames.capture(), 2);
      expect(frames.busy, isTrue);
      processing.complete();
      await idle;
      await work;
      expect(shots, 2);
      expect(frames.busy, isFalse);
      await expectLater(
        frames.scan((_) async => throw StateError('error')),
        throwsStateError,
      );
      expect(frames.busy, isFalse);
    },
  );

  Widget shell(
    Widget child, {
    bool nav = false,
    bool dark = false,
    double scale = 1,
  }) {
    return MaterialApp(
      theme: AppDesign.buildTheme(isDark: dark),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: Scaffold(
            extendBody: true,
            body: child,
            bottomNavigationBar: nav
                ? MobileFloatingNavBar(
                    currentIndex: 1,
                    onTabSelected: (_) {},
                    isDark: dark,
                  )
                : null,
          ),
        ),
      ),
    );
  }

  void screen(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final (size, dark, scale) in [
    (const Size(375, 812), false, 1.0),
    (const Size(812, 375), true, 1.0),
    (const Size(320, 568), true, 2.0),
    (const Size(640, 320), false, 1.5),
  ]) {
    testWidgets('Scanner controls stay usable at $size and text scale $scale', (
      tester,
    ) async {
      screen(tester, size);
      var opens = 0, shots = 0, close = 0, submit = 0, retakes = 0, zooms = 0;
      await tester.pumpWidget(
        shell(
          ScannerStartView(onStart: () => opens++, onClose: () => close++),
          nav: true,
          dark: dark,
          scale: scale,
        ),
      );
      expect(opens, 0);
      expect(tester.takeException(), isNull);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump();
      }

      await tap(find.text('Open camera'));
      expect(opens, 1);
      await tester.pumpWidget(
        shell(
          ScannerLiveView(
            viewfinder: const ColoredBox(color: Colors.black),
            onCapture: () => shots++,
            onClose: () => close++,
            preparing: true,
          ),
          dark: dark,
          scale: scale,
        ),
      );
      final shutter = find.byTooltip('Take photo');
      expect(tester.getSize(shutter).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(shutter);
      expect(shots, 1);
      await tester.tap(find.byTooltip('Close camera and return to map'));
      expect(close, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        shell(
          ScannerReviewView(
            location: const Text('MacArthur Highway'),
            photo: const ColoredBox(color: Colors.black),
            detections: const [
              {
                'tag': 'Pothole',
                'box': [0, 1, 2, 3, .91],
              },
              {
                'tag': 'Pothole',
                'box': [4, 5, 6, 7, .77],
              },
            ],
            onZoom: () => zooms++,
            onRetake: () => retakes++,
            onSubmit: () => submit++,
            onClose: () => close++,
            offline: true,
          ),
          dark: dark,
          scale: scale,
        ),
      );
      await tap(find.bySemanticsLabel('Zoom photo'));
      expect(find.text('Pothole × 2'), findsOneWidget);
      expect(find.textContaining('91% confidence'), findsOneWidget);
      await tap(find.text('Save offline'));
      await tap(find.text('Retake'));
      expect((zooms, submit, retakes), (1, 1, 1));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'Busy shutter, loading, error and no result prevent duplicate actions',
    (tester) async {
      screen(tester, const Size(375, 650));
      void unexpected() => fail('disabled action');
      await tester.pumpWidget(
        shell(
          ScannerStartView(onStart: unexpected, onClose: () {}, starting: true),
        ),
      );
      await tester.tap(find.text('Opening camera…'));
      await tester.pumpWidget(
        shell(
          ScannerStartView(
            onStart: () {},
            onClose: () {},
            error: 'Allow camera access',
          ),
        ),
      );
      expect(find.text('Try again'), findsOneWidget);
      await tester.pumpWidget(
        shell(
          ScannerLiveView(
            viewfinder: const SizedBox(),
            onCapture: unexpected,
            onClose: unexpected,
            busy: true,
          ),
        ),
      );
      await tester.tap(find.byTooltip('Take photo'));
      await tester.pumpWidget(
        shell(
          ScannerReviewView(
            location: const Text('Road'),
            photo: const SizedBox(),
            detections: const [],
            onZoom: () {},
            onRetake: () {},
            onSubmit: unexpected,
            onClose: () {},
          ),
        ),
      );
      expect(find.text('Submit report'), findsNothing);
      expect(find.text('Retake'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
