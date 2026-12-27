import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_vision/flutter_vision.dart';
import 'package:camera/camera.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'map_screen.dart';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_setup.dart';
import 'cloud_service.dart';
import 'road_report_cache.dart';
import 'verified_auth_gate.dart';
import 'admin_dashboard_screen.dart';
import 'profile_screen.dart';
import 'app_settings.dart';
import 'data_saver.dart';
import 'gps_accuracy.dart';
import 'image_dhash.dart';
import 'app_design.dart';
import 'dpwh_standards.dart';
import 'mobile_components.dart';
import 'mobile_scanner.dart';
import 'scanner_camera.dart';
import 'report_image_compression.dart';
import 'report_status.dart';
import 'report_approval_notifications.dart';
import 'pothole_notifier.dart';
import 'mobile_tour.dart';
import 'model_detections.dart';
import 'live_detection_snapshot.dart';
import 'scan_frame_crop.dart';
import 'onboarding_screen.dart';
import 'pending_report_queue.dart';
import 'upload_error.dart';
import 'email_verification_view.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(DataSaver.instance.restore());
  try {
    await initializeFirebase();
  } catch (e) {
    if (kDebugMode) debugPrint('Firebase initialization error: $e');
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppSettings.instance.themeModeNotifier,
      builder: (context, themeMode, _) {
        return MaterialApp(
          title: 'RoadSense AI',
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          theme: AppDesign.buildTheme(isDark: false),
          darkTheme: AppDesign.buildTheme(isDark: true),
          home: const AppRoot(),
        );
      },
    );
  }
}

class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  bool? _hasSeenOnboarding;

  @override
  void initState() {
    super.initState();
    _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    if (kIsWeb) {
      if (mounted) setState(() => _hasSeenOnboarding = true);
      return;
    }
    final seen = await checkHasSeenOnboarding();
    if (mounted) {
      setState(() => _hasSeenOnboarding = seen);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasSeenOnboarding == null) {
      return Scaffold(
        backgroundColor: AppDesign.bg(AppSettings.instance.isDarkMode),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (!_hasSeenOnboarding!) {
      return OnboardingScreen(
        onComplete: () {
          if (mounted) setState(() => _hasSeenOnboarding = true);
        },
      );
    }

    return VerifiedAuthGate(
      authenticatedBuilder: (uid) {
        return FutureBuilder<String>(
          future: CloudService.instance.getUserRole(uid),
          builder: (context, roleSnapshot) {
            if (roleSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            final role = roleSnapshot.data ?? 'user';
            if (kIsWeb && (role == 'admin' || role == 'super_admin')) {
              return const AdminDashboardScreen();
            }
            return const MyHomePage(title: 'RoadSense AI');
          },
        );
      },
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});
  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> with WidgetsBindingObserver {

  bool _isModelLoaded = false;
  FlutterVision? vision;

  CameraController? _cameraController;
  Size? _liveCameraViewSize;
  double? _livePreviewAspectRatio;
  final _scannerStartup = ScannerStartup();
  ScannerFrames<XFile>? _cameraFrames;
  Future<void>? _previousAnalysis;
  bool _isCapturingScan = false;
  final _liveBuffer = LiveDetectionBuffer();
  Timer? _liveExpiry;
  bool _cameraForeground = true;
  String? _approvalUid;
  final Set<String> _deferredApprovals = {};
  bool _cameraRecoveryAttempted = false;
  Future<void>? _cameraDisposal;
  Future<void>? _modelLoading;
  int _scanEpoch = 0;
  Timer? _detectionTimer;

  // State Management
  final GlobalKey<MapScreenState> _mapScreenKey = GlobalKey<MapScreenState>();
  bool _isRealtimeMode = false;
  int _currentIndex = 0;
  // Keep each tab's state after the first visit, without constructing both
  // Firestore-backed profile pages during map or camera startup.
  final _openedTabs = <int>{};

  // Guided spotlight tour controller and real widget anchors
  final Map<String, GlobalKey> _reportGuideTargets = {
    'search': GlobalKey(),
    'status': GlobalKey(),
    'active': GlobalKey(),
    'trash': GlobalKey(),
  };
  final Map<String, GlobalKey> _profileGuideTargets = {
    'details': GlobalKey(),
    'settings': GlobalKey(),
    'help': GlobalKey(),
    'signout': GlobalKey(),
  };
  final MobileTourController _tourController = MobileTourController();
  final GlobalKey _tourMapSearchKey = GlobalKey();
  final GlobalKey _tourMapFiltersKey = GlobalKey();
  final GlobalKey _tourNavScanKey = GlobalKey();
  final GlobalKey _tourNavReportsKey = GlobalKey();
  final GlobalKey _tourNavProfileKey = GlobalKey();
  final GlobalKey _tourScannerStartKey = GlobalKey();
  final GlobalKey _tourScannerCloseKey = GlobalKey();
  final GlobalKey _tourScannerCaptureKey = GlobalKey();
  final GlobalKey _tourReviewSummaryKey = GlobalKey();
  final GlobalKey _tourReviewRetakeKey = GlobalKey();
  final GlobalKey _tourReviewSubmitKey = GlobalKey();
  bool _isStartingCamera = false;
  String? _cameraError;
  bool _isOffline = false;
  StreamSubscription<dynamic>? _connectivitySubscription;
  List<PotholeMarker> _detectedPotholes = [];
  bool _isSending = false;
  bool _isAnalyzingPhoto = false;
  String? _photoDetectionError;
  final FlutterTts _flutterTts = FlutterTts();

  // Realtime state
  final _livePreview =
      ValueNotifier<({LiveDetectionSnapshot frame, bool held})?>(null);

  // Static image state
  File? _staticImage;
  Future<(Position?, LguLocationInfo?)>? _photoLocation;
  String _enteredStreet = '';
  List<Map<String, dynamic>>? _staticRecognitions;
  final TextEditingController _reportNoteController = TextEditingController();
  int _staticImageHeight = 0;
  int _staticImageWidth = 0;
  late final Future<PendingReportQueue> _pendingReports;
  PendingReportQueue? _resolvedPendingQueue;
  Timer? _pendingUploadTimer;
  bool _syncDue = true;
  bool _connectivityKnown = false;
  StreamSubscription<QuerySnapshot>? _potholeSubscription;
  StreamSubscription<QuerySnapshot>? _userPotholeSubscription;
  final _approvalAlerts = ReportApprovalNotifications();
  DateTime? _reportsLastUpdatedAt;
  bool _isUsingCachedData = false;
  int _loadPotholesSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pendingReports = getApplicationDocumentsDirectory().then((directory) {
      final queue = PendingReportQueue(
        Directory(p.join(directory.path, 'pending_reports')),
      );
      if (mounted) {
        setState(() => _resolvedPendingQueue = queue);
      }
      return queue;
    });
    DataSaver.instance.addListener(_schedulePendingUploads);
    _schedulePendingUploads();
    if (!kIsWeb) {
      vision = FlutterVision();
      unawaited(PotholeNotifier.instance.restoreApprovalPreference());
      _initTTS();
      _connectivitySubscription = watchSafeOfflineState((offline) {
        if (!mounted) return;
        _connectivityKnown = true;
        if (_isOffline != offline) {
          setState(() => _isOffline = offline);
          if (offline) _syncDue = true;
        }
        _syncPendingIfDue();
      });
      _tourController.load().then((_) {
        if (mounted) _maybeStartCurrentPageTour();
      });
    }
    _loadPotholesFromDB();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _cameraForeground = true;
      _scannerStartup.resumeOrCancel();
      if (_deferredApprovals.isNotEmpty) {
        final ids = _deferredApprovals.toList();
        _deferredApprovals.clear();
        unawaited(_notifyApproval(_approvalUid!, ids));
      }
      _syncPendingIfDue();
      _prepareScanner();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _cameraForeground = false;
      if (state == AppLifecycleState.inactive && _isStartingCamera) {
        _scannerStartup.onInactive();
        return;
      }
      if (_isRealtimeMode || _isStartingCamera || _cameraController != null) {
        unawaited(_stopRealtime());
      }
      _releaseBackgroundModel();
    }
  }

  Future<void> _initTTS() async {
    await _flutterTts.setLanguage("en-US");
    await _flutterTts.setPitch(1.0);
    await _flutterTts.setSpeechRate(0.5);
  }

  PotholeMarker? _parseFirestoreReportDoc(
    QueryDocumentSnapshot doc, {
    required bool approvedOnly,
    String? currentUid,
    String? currentEmail,
  }) {
    try {
      final data = doc.data() as Map<String, dynamic>?;
      if (data == null) return null;
      final latNum = data['latitude'];
      final lngNum = data['longitude'];
      if (latNum == null || lngNum == null) return null;
      final lat = (latNum is num)
          ? latNum.toDouble()
          : double.tryParse(latNum.toString());
      final lng = (lngNum is num)
          ? lngNum.toDouble()
          : double.tryParse(lngNum.toString());
      if (lat == null || lng == null) return null;

      final imageUrl = data['imageUrl'] as String? ?? '';
      final status = reportStatus(data);
      final isResolved = status == 'fixed';
      final bool isAccessible =
          data['isAccessible'] != false && data['accessible'] != false;
      if (status == 'deleted' ||
          status == 'merged' ||
          status == 'rejected' ||
          isResolved ||
          !isAccessible) {
        return null;
      }

      final reporterEmail = (data['reporterEmail'] as String? ?? '').trim();
      final reporterUid = (data['reporterUid'] as String? ?? '').trim();
      if (approvedOnly) {
        if (status != 'approved') return null;
      } else if (status != 'approved') {
        final isMyUid =
            currentUid != null &&
            currentUid.isNotEmpty &&
            reporterUid == currentUid;
        final isMyEmail =
            currentEmail != null &&
            currentEmail.isNotEmpty &&
            reporterEmail.toLowerCase() == currentEmail.toLowerCase().trim();
        if (!isMyUid && !isMyEmail) return null;
      }

      final overallSeverity = (data['overallSeverity'] as String? ?? 'medium')
          .toLowerCase()
          .trim();
      final potholeCount = (data['potholeCount'] as num?)?.toInt() ?? 1;

      DateTime timestamp = DateTime.now();
      final rawTimestamp = data['timestamp'];
      if (rawTimestamp is Timestamp) {
        timestamp = rawTimestamp.toDate();
      } else if (rawTimestamp is int) {
        timestamp = DateTime.fromMillisecondsSinceEpoch(rawTimestamp);
      }

      final dpwhCode = data['primaryDpwhCode'] as String? ?? 'CODE 01';
      final defectName = DpwhStandards.reportDefectName(data);
      final responseTime = data['responseTime'] as String? ?? 'High Priority';
      final correctiveMeasure =
          data['correctiveMeasure'] as String? ??
          'Bituminous premix (hot) or penetration patching; add base material if needed.';
      final brgy = data['barangay'] as String? ?? '';
      final city = data['city'] as String? ?? '';
      final province = data['province'] as String? ?? '';
      final formatted = data['formattedAddress'] as String? ?? '';
      final String? canonicalDefectId =
          (data['canonicalDefectId'] as String?)?.trim().isNotEmpty == true
          ? (data['canonicalDefectId'] as String).trim()
          : ((data['defectClusterId'] as String?)?.trim().isNotEmpty == true
                ? (data['defectClusterId'] as String).trim()
                : null);
      final String? roadName =
          (data['roadName'] as String?)?.trim().isNotEmpty == true
          ? (data['roadName'] as String).trim()
          : ((data['streetName'] as String?)?.trim().isNotEmpty == true
                ? (data['streetName'] as String).trim()
                : null);

      List<Map<String, dynamic>>? parsedDetections;
      final dynamic rawDetections = data['detections'];
      if (rawDetections is List && rawDetections.isNotEmpty) {
        final list = <Map<String, dynamic>>[];
        for (final item in rawDetections) {
          if (item is Map) {
            list.add(Map<String, dynamic>.from(item));
          }
        }
        if (list.isNotEmpty) {
          parsedDetections = list;
        }
      } else if (data['defectClasses'] is List) {
        final list = (data['defectClasses'] as List)
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .map((s) => <String, dynamic>{'className': s.trim()})
            .toList(growable: false);
        if (list.isNotEmpty) {
          parsedDetections = list;
        }
      }
      final double? roadBearingDeg =
          (data['roadBearingDeg'] as num?)?.toDouble() ??
          (data['bearingDeg'] as num?)?.toDouble() ??
          (data['headingDeg'] as num?)?.toDouble();
      final bool roadMatched = data['roadMatched'] == true;

      return PotholeMarker(
        docId: doc.id,
        location: LatLng(lat, lng),
        imagePath: imageUrl,
        timestamp: timestamp,
        status: status,
        overallSeverity: overallSeverity,
        potholeCount: potholeCount,
        reporterEmail: reporterEmail,
        reporterUid: reporterUid,
        primaryDpwhCode: dpwhCode,
        primaryDefect: defectName,
        responseTime: responseTime,
        correctiveMeasure: correctiveMeasure,
        detections: parsedDetections,
        barangay: brgy,
        city: city,
        province: province,
        formattedAddress: formatted,
        isResolved: isResolved,
        canonicalDefectId: canonicalDefectId,
        roadName: roadName,
        isAccessible: isAccessible,
        roadBearingDeg: roadBearingDeg,
        roadMatched: roadMatched,
      );
    } catch (docErr) {
      debugPrint('Skipping malformed pothole doc ${doc.id}: $docErr');
      return null;
    }
  }

  List<String> _extractCachedDefectClasses(
    List<Map<String, dynamic>>? detections,
    String fallbackPrimaryDefect,
  ) => DpwhStandards.extractCachedDefectClasses(
    detections,
    fallbackPrimaryDefect,
  );

  Future<List<PotholeMarker>> _fetchApprovedReportsInCorridor({
    required double minLat,
    required double maxLat,
    required double minLon,
    required double maxLon,
  }) async {
    try {
      final user = CloudService.instance.currentUser;
      final docs = await CloudService.instance.fetchApprovedReportsInCorridor(
        minLat: minLat,
        maxLat: maxLat,
        minLon: minLon,
        maxLon: maxLon,
      );
      final markers = <PotholeMarker>[];
      for (final doc in docs) {
        final marker = _parseFirestoreReportDoc(
          doc,
          approvedOnly: true,
          currentUid: user?.uid,
          currentEmail: user?.email,
        );
        if (marker != null) {
          markers.add(marker);
        }
      }
      return markers;
    } catch (_) {
      return const <PotholeMarker>[];
    }
  }

  void _loadPotholesFromDB() {
    try {
      final int seq = ++_loadPotholesSeq;
      _potholeSubscription?.cancel();
      _userPotholeSubscription?.cancel();

      // Restore cached approved reports right away while network streams initialize.
      unawaited(() async {
        final cached = await RoadReportCache.loadApprovedReports();
        if (!mounted ||
            seq != _loadPotholesSeq ||
            cached == null ||
            _detectedPotholes.isNotEmpty) {
          return;
        }
        final restored = cached.records
            .where((r) => !r.isResolved)
            .map(
              (r) => PotholeMarker(
                docId: r.docId,
                location: LatLng(r.latitude, r.longitude),
                imagePath: '',
                timestamp: DateTime.fromMillisecondsSinceEpoch(r.updatedAtMs),
                status: r.status,
                potholeCount: r.potholeCount,
                primaryDpwhCode: r.primaryDpwhCode,
                primaryDefect: r.primaryDefect,
                barangay: r.barangay,
                city: r.city,
                province: r.province,
                formattedAddress: r.formattedAddress,
                isResolved: r.isResolved,
                canonicalDefectId: r.canonicalDefectId,
                roadName: r.roadName,
                detections: r.defectClasses.isNotEmpty
                    ? r.defectClasses
                          .map((c) => <String, dynamic>{'className': c})
                          .toList(growable: false)
                    : null,
                roadBearingDeg: r.roadBearingDeg,
                roadMatched: r.roadMatched,
              ),
            )
            .toList(growable: false);
        if (restored.isEmpty || !mounted || seq != _loadPotholesSeq) return;
        setState(() {
          _detectedPotholes = restored;
          _reportsLastUpdatedAt = cached.savedAt;
          _isUsingCachedData = true;
        });
      }());

      final currentUser = CloudService.instance.currentUser;
      final Map<String, PotholeMarker> approvedById = {};
      final Map<String, PotholeMarker> userOwnedById = {};

      void publishMerged({required bool fromApprovedStream}) {
        if (!mounted || seq != _loadPotholesSeq) return;
        final merged = <String, PotholeMarker>{
          ...userOwnedById,
          ...approvedById,
        };
        setState(() {
          _detectedPotholes = merged.values.toList(growable: false);
          if (fromApprovedStream) {
            _reportsLastUpdatedAt = DateTime.now();
            _isUsingCachedData = false;
          }
        });
      }

      _potholeSubscription = CloudService.instance
          .streamApprovedPotholes()
          .listen(
            (snapshot) {
              approvedById.clear();
              final cacheRecords = <CachedReportRecord>[];
              for (final doc in snapshot.docs) {
                final marker = _parseFirestoreReportDoc(
                  doc,
                  approvedOnly: true,
                  currentUid: currentUser?.uid,
                  currentEmail: currentUser?.email,
                );
                if (marker == null || marker.docId == null) continue;
                approvedById[marker.docId!] = marker;
                cacheRecords.add(
                  CachedReportRecord(
                    docId: marker.docId!,
                    canonicalDefectId: marker.canonicalDefectId,
                    latitude: marker.location.latitude,
                    longitude: marker.location.longitude,
                    primaryDefect: marker.primaryDefect,
                    primaryDpwhCode: marker.primaryDpwhCode,
                    status: marker.status,
                    isResolved: marker.isResolved,
                    potholeCount: marker.potholeCount,
                    barangay: marker.barangay,
                    city: marker.city,
                    province: marker.province,
                    formattedAddress: marker.formattedAddress,
                    roadName: marker.roadName,
                    updatedAtMs: marker.timestamp.millisecondsSinceEpoch,
                    defectClasses: _extractCachedDefectClasses(
                      marker.detections,
                      marker.primaryDefect,
                    ),
                    roadBearingDeg: marker.roadBearingDeg,
                    roadMatched: marker.roadMatched,
                  ),
                );
              }
              publishMerged(fromApprovedStream: true);
              unawaited(RoadReportCache.saveApprovedReports(cacheRecords));
            },
            onError: (e) {
              debugPrint("Error in streamApprovedPotholes: $e");
            },
          );

      if (currentUser != null) {
        _userPotholeSubscription = CloudService.instance
            .streamUserPotholes(currentUser.uid)
            .listen(
              (snapshot) {
                if (!mounted || seq != _loadPotholesSeq) return;
                userOwnedById.clear();
                final owned = <String, Map<String, dynamic>>{};
                for (final doc in snapshot.docs) {
                  final data = doc.data();
                  if (data is Map<String, dynamic>) owned[doc.id] = data;
                  final marker = _parseFirestoreReportDoc(
                    doc,
                    approvedOnly: false,
                    currentUid: currentUser.uid,
                    currentEmail: currentUser.email,
                  );
                  if (marker == null || marker.docId == null) continue;
                  userOwnedById[marker.docId!] = marker;
                }
                unawaited(
                  _approvalAlerts.observe(
                    uid: currentUser.uid,
                    reports: owned,
                    fromCache: snapshot.metadata.isFromCache,
                    isCurrent: () =>
                        mounted &&
                        seq == _loadPotholesSeq &&
                        CloudService.instance.currentUser?.uid ==
                            currentUser.uid,
                    onApproved: (ids) =>
                        unawaited(_notifyApproval(currentUser.uid, ids)),
                  ),
                );
                publishMerged(fromApprovedStream: false);
              },
              onError: (e) {
                debugPrint("Error in streamUserPotholes: $e");
              },
            );
      }
    } catch (e) {
      debugPrint("Error loading Firebase potholes: $e");
    }
  }

  Future<void> _notifyApproval(String uid, List<String> ids) async {
    if (!mounted || CloudService.instance.currentUser?.uid != uid) return;
    if (!_cameraForeground) {
      if (await PotholeNotifier.instance.showApproval(approvalMessage(ids))) {
        return;
      }
      if (!mounted || CloudService.instance.currentUser?.uid != uid) return;
      if (!_cameraForeground) {
        if (_approvalUid != uid) _deferredApprovals.clear();
        _approvalUid = uid;
        _deferredApprovals.addAll(ids);
        return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      approvalSnackBar(
        ids,
        onView: () {
          if (mounted && !_isSending && !_isCapturingScan) _onTabSelected(2);
        },
      ),
    );
  }

  Future<void> _deleteDetectedPothole(PotholeMarker pothole) async {
    try {
      if (pothole.docId != null) {
        await CloudService.instance.deletePothole(pothole.docId!);
      } else {
        throw Exception('Marker not found in cloud database.');
      }

      if (pothole.imagePath.isNotEmpty) {
        final file = File(pothole.imagePath);
        if (file.existsSync()) {
          file.deleteSync();
        }
      }

      _loadPotholesFromDB();
    } catch (e) {
      if (kDebugMode) debugPrint('Delete pothole error: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not delete road defect marker.'),
          backgroundColor: AppDesign.danger,
        ),
      );
    }
  }

  Future<void> _addMarkerFromMap(LatLng location) async {
    String docId = 'local_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final docRef = await CloudService.instance.addPotholeToCloud(
        location: location,
        imageUrl: '',
        overallSeverity: 'medium',
        potholeCount: 1,
      );
      docId = docRef.id;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Cloud write note (local fallback used for manual dev marker): $e');
      }
    }
    final newMarker = PotholeMarker(
      docId: docId,
      location: location,
      imagePath: '',
      timestamp: DateTime.now(),
      status: 'approved',
      overallSeverity: 'medium',
      potholeCount: 1,
      reporterUid: CloudService.instance.currentUser?.uid ?? 'dev_user',
      reporterEmail:
          CloudService.instance.currentUser?.email ?? 'dev@roadsense.local',
    );
    if (mounted) {
      setState(() {
        _detectedPotholes.add(newMarker);
      });
    }
  }

  void _onTabSelected(int index) {
    if (_currentIndex == index) return;
    if (_tourController.isRunning) {
      _tourController.cancelWithoutCompleting();
    }
    if (index != 1 && (_isRealtimeMode || _isStartingCamera)) {
      unawaited(_stopRealtime());
    }
    setState(() {
      _openedTabs.add(index);
      _currentIndex = index;
    });
    if (index != 1) _syncPendingIfDue();
    if (!kIsWeb && index == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prepareScanner();
      });
    }
    if (!kIsWeb) {
      unawaited(_maybeStartCurrentPageTour());
    }
  }

  Future<void> _maybeStartCurrentPageTour() async {
    if (kIsWeb || !mounted) return;
    switch (_currentIndex) {
      case 0:
        await _maybeStartMainTour();
      case 1:
        if (_staticImage != null) {
          await _maybeStartReviewTour();
        } else if (_isRealtimeMode) {
          await _maybeStartLiveScannerTour();
        } else {
          await _maybeStartScannerTour();
        }
      case 2:
        await _maybeStartReportsTour();
      case 3:
        await _maybeStartProfileTour();
    }
  }

  List<TourStepSpec> _buildMainTourSteps() {
    return [
      TourStepSpec(
        id: 'map_search',
        targetKey: _tourMapSearchKey,
        title: 'Search places & road hazards',
        description:
            'Search any barangay or road defect, or tap Directions to plan Point A to Point B.',
      ),
      TourStepSpec(
        id: 'map_filters',
        targetKey: _tourMapFiltersKey,
        title: 'Filters and defect layers',
        description:
            'Filter by potholes, alligator, longitudinal, and transverse cracks, or toggle pending vs. approved layers.',
      ),
      ...?_mapScreenKey.currentState?.mapControlGuideSteps,
      TourStepSpec(
        id: 'nav_scan',
        targetKey: _tourNavScanKey,
        title: 'Road scanner',
        description:
            'Open the live camera scanner to detect road defects and capture frames for review.',
      ),
      TourStepSpec(
        id: 'nav_reports',
        targetKey: _tourNavReportsKey,
        title: 'Track your reports',
        description:
            'View queued uploads, reports under review and repair status.',
      ),
      TourStepSpec(
        id: 'nav_profile',
        targetKey: _tourNavProfileKey,
        title: 'Profile & page guides',
        description:
            'Manage your account, display preferences, voice alerts, and replay any page guide anytime.',
      ),
    ];
  }

  List<TourStepSpec> _buildSectionSteps({required bool isReports}) {
    final keys = isReports ? _reportGuideTargets : _profileGuideTargets;
    final definitions = isReports
        ? const [
            (
              'search',
              'Search your report history',
              'Filter saved and submitted reports by defect type or barangay. Tap Details on any card to inspect the photo and location.',
            ),
            (
              'status',
              'Understand report status',
              'On Device means upload is queued; Retry sends it again. Pending Review awaits verification. Approved Live appears on the public map.',
            ),
            (
              'active',
              'Active submissions',
              'Lists your local queued and cloud reports. Available edit and removal actions depend on review status.',
            ),
            (
              'trash',
              'Recover removed reports',
              'Removed pending or rejected reports move to Trash where you can Restore or permanently delete them.',
            ),
          ]
        : const [
            (
              'details',
              'Your account details',
              'Update your name and contact number, then tap Save Profile Details.',
            ),
            (
              'settings',
              'Display & map preferences',
              'Customize theme, high contrast B&W mode, map markers, and voice hazard warnings.',
            ),
            (
              'help',
              'Help & page guides',
              'Replay any section guide or reset all first-visit page guides whenever you need a refresher.',
            ),
            (
              'signout',
              'Signing out',
              'Sign out safely on shared devices. Queued offline reports stay saved on this device for your account.',
            ),
          ];
    return [
      for (final step in definitions)
        TourStepSpec(
          id: 'section_${step.$1}',
          targetKey: keys[step.$1]!,
          title: step.$2,
          description: step.$3,
        ),
    ];
  }

  Future<void> _startFirstVisitTourWhenReady({
    required MobileTourId id,
    required int expectedTabIndex,
    required List<TourStepSpec> Function() stepsBuilder,
    int maxAttempts = 1,
    bool force = false,
  }) async {
    if (kIsWeb || !mounted) return;
    await _tourController.ensureLoaded();
    if (!force && _tourController.isCompleted(id)) return;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      await Future<void>.delayed(
        Duration(milliseconds: attempt == 0 ? 380 : 250),
      );
      if (!mounted || _currentIndex != expectedTabIndex) return;
      if (!force && _tourController.isCompleted(id)) return;
      if (_tourController.startTour(id, stepsBuilder(), force: force)) {
        return;
      }
    }
  }

  Future<void> _maybeStartMainTour({bool force = false}) =>
      _startFirstVisitTourWhenReady(
        id: MobileTourId.main,
        expectedTabIndex: 0,
        stepsBuilder: _buildMainTourSteps,
        maxAttempts: 4,
        force: force,
      );

  Future<void> _maybeStartScannerTour({bool force = false}) async {
    if (kIsWeb || !mounted) return;
    await _tourController.ensureLoaded();
    if (!force && _tourController.isCompleted(MobileTourId.scanner)) return;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted ||
        _currentIndex != 1 ||
        _isRealtimeMode ||
        _staticImage != null) {
      return;
    }
    _tourController.startTour(
      MobileTourId.scanner,
      [
        TourStepSpec(
          id: 'scanner_start',
          targetKey: _tourScannerStartKey,
          title: 'Open camera',
          description:
              'Allow camera access when prompted. Point the camera at a pothole or road crack.',
        ),
        TourStepSpec(
          id: 'scanner_close',
          targetKey: _tourScannerCloseKey,
          title: 'Return to map',
          description:
              'Close the scanner anytime without starting the camera or submitting anything.',
        ),
      ],
      force: force,
    );
  }

  Future<void> _maybeStartLiveScannerTour({bool force = false}) async {
    if (kIsWeb || !mounted) return;
    await _tourController.ensureLoaded();
    if (!force && _tourController.isCompleted(MobileTourId.liveScanner)) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 380));
    if (!mounted ||
        _currentIndex != 1 ||
        !_isRealtimeMode ||
        _staticImage != null) {
      return;
    }
    _tourController.startTour(
      MobileTourId.liveScanner,
      [
        TourStepSpec(
          id: 'live_scanner_capture',
          targetKey: _tourScannerCaptureKey,
          title: 'Take a photo',
          description:
              'Hold steady and tap the round shutter. You can check the photo before submitting.',
        ),
        TourStepSpec(
          id: 'live_scanner_close',
          targetKey: _tourScannerCloseKey,
          title: 'Stop live scanner',
          description:
              'Turn off the live camera and return to the road map without saving anything.',
        ),
      ],
      force: force,
    );
  }

  Future<void> _maybeStartReviewTour({bool force = false}) async {
    if (kIsWeb || !mounted) return;
    await _tourController.ensureLoaded();
    if (!force && _tourController.isCompleted(MobileTourId.review)) return;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted || _currentIndex != 1 || _staticImage == null) return;
    final steps = <TourStepSpec>[
      TourStepSpec(
        id: 'review_summary',
        targetKey: _tourReviewSummaryKey,
        title: 'Review the photo',
        description:
            'Tap a detection to see the repair guidance. Tap the photo to zoom.',
      ),
      TourStepSpec(
        id: 'review_submit',
        targetKey: _tourReviewSubmitKey,
        title: 'Submit for admin approval',
        description:
            'Attaches your GPS location and queues this report for LGU/DPWH verification before it appears on the public map.',
      ),
      TourStepSpec(
        id: 'review_retake',
        targetKey: _tourReviewRetakeKey,
        title: 'Retake scan',
        description: 'Discard this photo and reopen the camera.',
      ),
    ];
    _tourController.startTour(MobileTourId.review, steps, force: force);
  }

  Future<void> _maybeStartReportsTour({bool force = false}) =>
      _startFirstVisitTourWhenReady(
        id: MobileTourId.reports,
        expectedTabIndex: 2,
        stepsBuilder: () => _buildSectionSteps(isReports: true),
        maxAttempts: 8,
        force: force,
      );

  Future<void> _maybeStartProfileTour({bool force = false}) =>
      _startFirstVisitTourWhenReady(
        id: MobileTourId.profile,
        expectedTabIndex: 3,
        stepsBuilder: () => _buildSectionSteps(isReports: false),
        maxAttempts: 6,
        force: force,
      );

  Future<void> _replayAppTour() async {
    if (kIsWeb || !mounted) return;
    final mapState = _mapScreenKey.currentState;
    final bool hasDrivingGuide = mapState?.isDrivingActive ?? false;
    final bool hasSearchGuide = mapState?.isSearchOrDirectionsActive ?? false;
    final bool hasRoutePreviewGuide = mapState?.isRoutePreviewActive ?? false;
    final section = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Help & app guide'),
                subtitle: Text(
                  'Choose a short guide. Skip anytime; each page guide also shows automatically the first time you visit it.',
                ),
              ),
              for (final item in [
                (
                  0,
                  Icons.map_outlined,
                  'Map & navigation',
                  'Search, filters, Point A to B route, compass, zoom and GPS',
                ),
                if (hasSearchGuide)
                  (
                    5,
                    Icons.search_rounded,
                    'Search & directions page',
                    'Point A/B inputs, swap, travel modes and Choose on map',
                  ),
                if (hasRoutePreviewGuide)
                  (
                    6,
                    Icons.alt_route_rounded,
                    'Route preview & comparison',
                    'Start driving, find fewer potholes and compare routes',
                  ),
                if (hasDrivingGuide)
                  (
                    7,
                    Icons.directions_car_rounded,
                    'Driving mode HUD',
                    'Camera angles, search, voice alerts, reroute and 3D vehicle drawer',
                  ),
                (
                  1,
                  Icons.camera_alt_outlined,
                  'Scan & live camera',
                  'Camera, shutter and photo review',
                ),
                (
                  2,
                  Icons.receipt_long_outlined,
                  'My Reports',
                  'Local uploads, review status, search and report actions',
                ),
                (
                  3,
                  Icons.person_outline,
                  'Profile & settings',
                  'Account details, display options and signing out',
                ),
              ])
                ListTile(
                  leading: Icon(item.$2),
                  title: Text(item.$3),
                  subtitle: Text(item.$4),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(context, item.$1),
                ),
              if (_staticImage != null)
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('Review & submit this scan'),
                  onTap: () => Navigator.pop(context, 4),
                ),
              const Divider(height: 8),
              ListTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Reset all page guides'),
                subtitle: const Text(
                  'Show first-visit guides again whenever you enter any page',
                ),
                onTap: () => Navigator.pop(context, -1),
              ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'These guides only auto-run once per page on your first visit, or anytime you replay them here.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || section == null) return;
    _tourController.cancelWithoutCompleting();
    if (section == -1) {
      await _tourController.resetAllTours();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Page guides reset. Each page will show its guide on your next visit.',
          ),
        ),
      );
      await _maybeStartCurrentPageTour();
      return;
    }
    if (section == 5 || section == 6 || section == 7) {
      if (_isRealtimeMode) await _stopRealtime();
      if (!mounted) return;
      _onTabSelected(0);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || _currentIndex != 0) return;
      if (section == 5) {
        _mapScreenKey.currentState?.startSearchOrDirectionsGuide(force: true);
      } else if (section == 6) {
        _mapScreenKey.currentState?.startRoutePreviewGuide(force: true);
      } else {
        _mapScreenKey.currentState?.startDrivingGuide(force: true);
      }
      return;
    }
    final targetIndex = section == 4 ? 1 : section;
    if (_isRealtimeMode && targetIndex != 1) await _stopRealtime();
    if (!mounted) return;
    _onTabSelected(targetIndex);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted || _currentIndex != targetIndex) return;
    if (section == 0) {
      await _maybeStartMainTour(force: true);
    } else if (section == 1) {
      if (_staticImage != null) {
        await _maybeStartReviewTour(force: true);
      } else if (_isRealtimeMode) {
        await _maybeStartLiveScannerTour(force: true);
      } else {
        await _maybeStartScannerTour(force: true);
      }
    } else if (section == 4) {
      await _maybeStartReviewTour(force: true);
    } else if (section == 2) {
      await _maybeStartReportsTour(force: true);
    } else {
      await _maybeStartProfileTour(force: true);
    }
  }

  Future<void> _stopRealtime({bool notify = true}) async {
    _isRealtimeMode = false;
    _isStartingCamera = false;
    _isCapturingScan = false;
    _scannerStartup.resumeOrCancel();
    _previousAnalysis = _cameraFrames?.idle ?? _previousAnalysis;
    _cameraFrames = null;
    _liveCameraViewSize = null;
    _livePreviewAspectRatio = null;
    _scanEpoch++;
    _liveExpiry?.cancel();
    _liveBuffer.clear();
    _detectionTimer?.cancel();
    _detectionTimer = null;
    _livePreview.value = null;
    final controller = _cameraController;
    _cameraController = null;
    final previousDisposal = _cameraDisposal;
    final disposal = () async {
      await previousDisposal;
      if (controller == null) return;
      try {
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (_) {}
      try {
        await controller.dispose();
      } catch (_) {}
    }();
    _cameraDisposal = disposal;
    await disposal;
    if (mounted && notify) {
      setState(() {});
    }
  }

  void _prepareScanner() {
    if (kIsWeb ||
        _currentIndex != 1 ||
        !_cameraForeground ||
        _staticImage != null) {
      return;
    }
    // Both calls share in-flight work with a quick tap on Open camera.
    unawaited(_scannerStartup.find());
    if (!_isModelLoaded) unawaited(_loadModel());
  }

  Future<void> _initCamera(int epoch) async {
    final lens = await _scannerStartup.find();
    await _cameraDisposal;
    await _scannerStartup.foreground;
    if (lens == null || !_canScan(epoch)) return;
    final controller = CameraController(
      lens,
      ResolutionPreset.medium,
      enableAudio: false,
    );
    _cameraController = controller;
    try {
      await _scannerStartup.initialize(controller.initialize);
    } catch (error) {
      if (kDebugMode) debugPrint('Camera init error: $error');
      if (identical(_cameraController, controller)) {
        _cameraController = null;
        try {
          await controller.dispose();
        } catch (_) {}
      }
    }
  }

  bool _canScan(int epoch) =>
      mounted && _cameraForeground && _currentIndex == 1 && _scanEpoch == epoch;

  void _releaseBackgroundModel() {
    if (!_isModelLoaded || _isAnalyzingPhoto) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _isModelLoaded = false;
      unawaited(vision?.closeYoloModel());
    }
  }

  Future<void> _loadModel() => _modelLoading ??= _loadModelOnce().whenComplete(
    () => _modelLoading = null,
  );

  Future<void> _loadModelOnce() async {
    if (_isModelLoaded) return;
    try {
      final labels = (await rootBundle.loadString(
        DpwhStandards.labelsAsset,
      )).trim().split(RegExp(r'\r?\n'));
      DpwhStandards.validateModelLabels(labels);
      final loadWatch = Stopwatch()..start();
      for (final model in [
        if (Platform.isAndroid)
          'assets/dpwh_thesis_optimized/live_backbone.tflite',
        DpwhStandards.modelAsset,
      ]) {
        try {
          if (!mounted) return;
          final split = model.endsWith('live_backbone.tflite');
          await const MethodChannel(
            'flutter_vision',
          ).invokeMethod('loadYoloModel', {
            'labels': DpwhStandards.labelsAsset,
            'modelPath': model,
            'modelVersion': 'yolov8',
            'quantization': false,
            'numThreads': 4,
            'useGpu': split,
            'isAsset': true,
            'rotation': 90,
            if (split)
              'headModelPath': 'assets/dpwh_thesis_optimized/live_head.tflite',
          });
          if (!mounted) return;
          _isModelLoaded = true;
          // Loading can finish after the app was already backgrounded.
          _releaseBackgroundModel();
          if (_isRealtimeMode) setState(() {});
          debugPrint(
            '[YOLO] ${DpwhStandards.modelId} model loaded ($model, gpu=$split) in ${loadWatch.elapsedMilliseconds} ms; four supported classes (slots 0..3).',
          );
          return;
        } catch (error) {
          debugPrint('[YOLO] Could not load $model: $error');
        }
      }
      throw StateError(
        'No compatible YOLOv8s road defect model could be loaded.',
      );
    } catch (error) {
      if (kDebugMode) debugPrint('[Scanner] Model unavailable: $error');
    }
  }

  Future<void> _openCamera({bool recovering = false}) async {
    if (_isStartingCamera ||
        _isRealtimeMode ||
        !_cameraForeground ||
        _currentIndex != 1 ||
        _staticImage != null) {
      return;
    }
    if (!recovering) _cameraRecoveryAttempted = false;
    if (_tourController.activeTour == MobileTourId.scanner) {
      _tourController.cancelWithoutCompleting();
    }
    final epoch = ++_scanEpoch;
    setState(() {
      _isStartingCamera = true;
      _cameraError = null;
    });
    final watch = kDebugMode ? (Stopwatch()..start()) : null;
    final modelReady = _loadModel();
    await _initCamera(epoch);
    if (!_canScan(epoch)) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      setState(() {
        _isStartingCamera = false;
        _cameraError =
            'Allow camera access in your phone settings, then try again.';
      });
      return;
    }
    // The viewfinder and manual shutter are usable even on a cold model load.
    final frames = _cameraFrames = ScannerFrames<XFile>(controller.takePicture);
    setState(() {
      _isStartingCamera = false;
      _isRealtimeMode = true;
    });
    unawaited(_maybeStartLiveScannerTour());
    await WidgetsBinding.instance.endOfFrame;
    if (!_canScan(epoch)) return;
    if (kDebugMode) {
      debugPrint('[Scanner] Preview ready in ${watch!.elapsedMilliseconds} ms');
    }
    await modelReady;
    await _previousAnalysis;
    if (!_canScan(epoch)) return;
    if (!_isModelLoaded) {
      _cameraError =
          'The detector could not start. Try opening the camera again.';
      await _stopRealtime();
      return;
    }
    _startDetection(epoch, frames);
  }

  void _startDetection(int epoch, ScannerFrames<XFile> frames) {
    bool active() => _canScan(epoch) && _isRealtimeMode;
    Future<void> run() async {
      if (!active()) return;
      if (_isCapturingScan) {
        _detectionTimer = Timer(const Duration(milliseconds: 200), run);
        return;
      }
      final cycleWatch = kDebugMode ? (Stopwatch()..start()) : null;
      final capturedAt = DateTime.now();
      bool found = false;
      try {
        await frames.scan((photo) async {
          try {
            if (!active()) return;
            final captureMs = cycleWatch?.elapsedMilliseconds;
            final bytes = await photo.readAsBytes();
            if (!active()) return;
            final response = await _inferNativePhoto(bytes);
            if (!active()) return;
            final imageWidth = response['width'] as int;
            final imageHeight = response['height'] as int;
            List<Map<String, dynamic>> detections(
              Map<String, dynamic> output,
            ) => _postProcessDetections(
              (output['detections'] as List)
                  .map((d) => Map<String, dynamic>.from(d as Map))
                  .toList(),
              imageWidth: imageWidth,
              imageHeight: imageHeight,
            );
            var result = detections(response);
            if (result.isEmpty) {
              final detail = await _inferNativePhoto(bytes, detailPass: true);
              if (!active()) return;
              result = detections(detail);
            }
            found = result.isNotEmpty;
            _liveBuffer.update(
              bytes,
              imageWidth,
              imageHeight,
              result,
              DateTime.now(),
              capturedAt: capturedAt,
            );
            _publishLiveSnapshot(epoch);
            if (kDebugMode) {
              debugPrint(
                '[Scanner] Capture ${captureMs}ms, cycle ${cycleWatch!.elapsedMilliseconds}ms, ${result.length} detections',
              );
            }
          } finally {
            try {
              await File(photo.path).delete();
            } catch (_) {}
          }
        });
      } catch (error) {
        if (!active()) return;
        if (kDebugMode) debugPrint('[Scanner] Frame failed: $error');
        final recover =
            error is CameraException &&
            '${error.code} ${error.description}'.toLowerCase().contains(
              'not bound to a valid camera',
            ) &&
            !_cameraRecoveryAttempted;
        if (recover) {
          _cameraRecoveryAttempted = true;
        } else {
          _cameraError = 'Scanning stopped. Try opening the camera again.';
        }
        await _stopRealtime();
        if (recover && mounted && _currentIndex == 1 && _cameraForeground) {
          await _openCamera(recovering: true);
        }
        return;
      }
      // Schedule only after the current capture, inference and cleanup finish.
      if (active()) {
        _detectionTimer = Timer(Duration(milliseconds: found ? 200 : 300), run);
      }
    }

    _detectionTimer = Timer(const Duration(milliseconds: 100), run);
  }

  void _publishLiveSnapshot(int epoch) {
    final now = DateTime.now();
    _liveBuffer.expire(now);
    final snapshot = _liveBuffer.current(now);
    _livePreview.value = snapshot == null
        ? null
        : (frame: snapshot, held: _liveBuffer.isHeld);
    _liveExpiry?.cancel();
    final remaining = _liveBuffer.untilExpiry(now);
    if (remaining != null) {
      _liveExpiry = Timer(remaining, () {
        if (mounted && _isRealtimeMode && epoch == _scanEpoch) {
          _publishLiveSnapshot(epoch);
        }
      });
    }
  }

  double _cameraPreviewDisplayAspectRatio(CameraController controller) {
    final value = controller.value;
    final rawRatio = value.aspectRatio;
    if (!rawRatio.isFinite || rawRatio <= 0) {
      return 3.0 / 4.0;
    }
    final orientation =
        value.previewPauseOrientation ??
        value.lockedCaptureOrientation ??
        value.deviceOrientation;
    final isLandscape =
        orientation == DeviceOrientation.landscapeLeft ||
        orientation == DeviceOrientation.landscapeRight;
    return isLandscape ? rawRatio : (1.0 / rawRatio);
  }

  Future<void> _captureFromStream() async {
    final frames = _cameraFrames;
    if (!_isRealtimeMode || _isCapturingScan || frames == null) return;
    setState(() => _isCapturingScan = true);
    unawaited(HapticFeedback.mediumImpact());
    final captureViewSize = _liveCameraViewSize;
    final capturePreviewAspect = _livePreviewAspectRatio;
    final snapshot = _liveBuffer.current(DateTime.now());
    final epoch = ++_scanEpoch;
    _detectionTimer?.cancel();
    _liveExpiry?.cancel();
    try {
      late File file;
      List<Map<String, dynamic>>? detections;
      int width = 0;
      int height = 0;
      if (snapshot != null) {
        final directory = await getTemporaryDirectory();
        Uint8List outBytes = snapshot.bytes;
        width = snapshot.width;
        height = snapshot.height;
        List<Map<String, dynamic>> outDetections = snapshot.detections;
        String ext = 'jpg';

        if (snapshot.detections.isNotEmpty ||
            (captureViewSize != null &&
                captureViewSize.width > 0 &&
                captureViewSize.height > 0)) {
          try {
            final cropped = snapshot.detections.isNotEmpty
                ? await cropImageBytesToHazardRegion(
                    snapshot.bytes,
                    detections: snapshot.detections,
                    detectionImageWidth: snapshot.width,
                    detectionImageHeight: snapshot.height,
                    fallbackViewSize: captureViewSize,
                    fallbackPreviewAspectRatio: capturePreviewAspect,
                  )
                : await cropImageBytesToVisibleScan(
                    snapshot.bytes,
                    viewSize: captureViewSize!,
                    previewAspectRatio: capturePreviewAspect,
                  );
            outBytes = cropped.bytes;
            width = cropped.width;
            height = cropped.height;
            outDetections = remapDetectionsToCropRect(
              snapshot.detections,
              cropRect: cropped.cropRect,
              sourceWidth: cropped.sourceWidth,
              sourceHeight: cropped.sourceHeight,
              detectionImageWidth: snapshot.width,
              detectionImageHeight: snapshot.height,
              outputWidth: cropped.width,
              outputHeight: cropped.height,
            );
            ext = 'png';
          } catch (e) {
            debugPrint('[YOLO CAPTURE] Crop failed, using raw frame: $e');
          }
        }

        file = File(
          p.join(
            directory.path,
            'roadsense_scan_${DateTime.now().microsecondsSinceEpoch}.$ext',
          ),
        );
        await file.writeAsBytes(outBytes);
        detections = outDetections;
      } else {
        // The shutter can claim a pending exposure or take a new one while
        // inference on a previous photo is still running.
        final photo = await frames.capture();
        File imageFile = File(photo.path);
        if (!_canScan(epoch)) {
          unawaited(_discardCapture(imageFile));
          return;
        }
        if (captureViewSize != null &&
            captureViewSize.width > 0 &&
            captureViewSize.height > 0) {
          try {
            final rawBytes = await imageFile.readAsBytes();
            final cropped = await cropImageBytesToVisibleScan(
              rawBytes,
              viewSize: captureViewSize,
              previewAspectRatio: capturePreviewAspect,
            );
            final directory = await getTemporaryDirectory();
            final croppedFile = File(
              p.join(
                directory.path,
                'roadsense_scan_${DateTime.now().microsecondsSinceEpoch}.png',
              ),
            );
            await croppedFile.writeAsBytes(cropped.bytes);
            try {
              await imageFile.delete();
            } catch (_) {}
            imageFile = croppedFile;
          } catch (e) {
            debugPrint(
              '[YOLO CAPTURE] Static crop failed, using raw photo: $e',
            );
          }
        }
        file = imageFile;
      }
      if (!_canScan(epoch)) {
        unawaited(_discardCapture(file));
        return;
      }
      // Release hardware in parallel with review. Reopening awaits disposal.
      unawaited(_stopRealtime(notify: false));
      if (_tourController.activeTour == MobileTourId.liveScanner) {
        _tourController.cancelWithoutCompleting();
      }
      _reportNoteController.clear();
      setState(() {
        _staticImage = file;
        _staticImageWidth = width;
        _staticImageHeight = height;
        _enteredStreet = '';
        _photoLocation = _locatePhoto();
        _staticRecognitions = detections;
        _photoDetectionError = null;
        _isCapturingScan = false;
      });
      if (detections == null) {
        _previousAnalysis = _detectPotholeOnStatic(
          file.path,
          _previousAnalysis,
        );
      } else {
        unawaited(_maybeStartReviewTour());
      }
    } catch (error) {
      if (kDebugMode) debugPrint('[Scanner] Capture failed: $error');
      if (_canScan(epoch)) {
        _cameraError =
            'Could not save the photo. Try opening the camera again.';
        await _stopRealtime();
      }
    } finally {
      if (mounted && epoch == _scanEpoch && _isCapturingScan) {
        setState(() => _isCapturingScan = false);
      }
    }
  }

  Future<void> _detectPotholeOnStatic(
    String imagePath,
    Future<void>? previous,
  ) async {
    bool current() => mounted && _staticImage?.path == imagePath;
    setState(() {
      _isAnalyzingPhoto = true;
      _photoDetectionError = null;
      _staticRecognitions = null;
    });
    try {
      await previous;
      if (!current()) return;
      if (!_isModelLoaded) {
        await _loadModel();
      }
      if (!_isModelLoaded) {
        throw StateError('Model could not load. Please try again.');
      }
      final bytes = await File(imagePath).readAsBytes();
      if (!current()) return;
      final full = await _inferNativePhoto(bytes);
      if (!current()) return;
      final detail = await _inferNativePhoto(bytes, detailPass: true);
      final imageWidth = full['width'] as int,
          imageHeight = full['height'] as int;
      final raw = [
        ...full['detections'] as List,
        ...detail['detections'] as List,
      ].map((d) => Map<String, dynamic>.from(d as Map)).toList();
      final result = mergeModelDetections(
        _postProcessDetections(
          raw,
          imageWidth: imageWidth,
          imageHeight: imageHeight,
        ),
      );
      if (current()) {
        setState(() {
          _staticImageWidth = imageWidth;
          _staticImageHeight = imageHeight;
          _staticRecognitions = result;
        });
      }
    } catch (e) {
      if (current()) {
        setState(
          () => _photoDetectionError =
              'Could not analyze this photo. Retake it and try again.',
        );
      }
      if (kDebugMode) debugPrint('Photo inference failed: $e');
    } finally {
      if (current()) {
        setState(() => _isAnalyzingPhoto = false);
        _releaseBackgroundModel();
        unawaited(_maybeStartReviewTour());
      }
    }
  }

  Future<Map<String, dynamic>> _inferNativePhoto(
    Uint8List bytes, {
    bool detailPass = false,
  }) async {
    final response = await const MethodChannel('flutter_vision')
        .invokeMapMethod<String, dynamic>('yoloOnImage', {
          'bytesList': bytes,
          'roadSensePrepare': true,
          'detailPass': detailPass,
          'iouThreshold': 0.45,
          'confThreshold': AppSettings.instance.mobileAiConfidenceThreshold,
          'classThreshold': AppSettings.instance.mobileAiConfidenceThreshold,
        });
    if (response == null) throw StateError('No inference response.');
    return response;
  }

  static List<Map<String, dynamic>> _postProcessDetections(
    List<Map<String, dynamic>> raw, {
    int imageWidth = DpwhStandards.inputSize,
    int imageHeight = DpwhStandards.inputSize,
  }) => filterModelDetections(
    raw,
    confidenceThreshold: AppSettings.instance.mobileAiConfidenceThreshold,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );

  /// Extracts one detection's physical damage magnitude ('low'/'medium'/'high')
  /// via [DpwhStandards.evaluateSeverity].
  static String getDetectionSeverity(
    Map<String, dynamic> det,
    double frameArea,
  ) {
    return DpwhStandards.evaluateSeverity(det, frameArea);
  }

  /// Highest physical damage magnitude among all detected defects in the image
  static String getOverallSeverity(
    List<Map<String, dynamic>> detections,
    double frameArea,
  ) {
    if (detections.isEmpty) return 'medium';
    bool hasHigh = false;
    bool hasMed = false;
    for (final det in detections) {
      final sev = getDetectionSeverity(det, frameArea);
      if (sev == 'high') hasHigh = true;
      if (sev == 'medium') hasMed = true;
    }
    if (hasHigh) return 'high';
    if (hasMed) return 'medium';
    return 'low';
  }

  Future<(Position?, LguLocationInfo?)> _locatePhoto() async {
    final position = await _getCurrentLocation();
    if (position == null || !usablePhotoPosition(position, DateTime.now())) {
      return (null, null);
    }
    if (_isOffline) return (position, null);
    final address = await CloudService.instance.reverseGeocodeLgu(
      LatLng(position.latitude, position.longitude),
    );
    return (position, address);
  }

  Future<Position?> _getCurrentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      try {
        final position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 5),
          ),
        );
        if (usablePhotoPosition(position, DateTime.now())) return position;
      } catch (_) {
        // A recently recorded map fix is useful when the one-shot request times out.
      }
      final cached = await Geolocator.getLastKnownPosition();
      if (cached != null && usablePhotoPosition(cached, DateTime.now())) {
        return cached;
      }
    } catch (error) {
      if (kDebugMode) debugPrint('Location fetch error: $error');
    }
    return null;
  }

  // Resume and permission callbacks should not independently flush the
  // entire queue. Defer an outstanding request until the scanner is idle.
  bool get _canAutoSync =>
      mounted &&
      !_isOffline &&
      _cameraForeground &&
      _currentIndex != 1 &&
      !_isSending;

  void _syncPendingIfDue() {
    if (!_syncDue || !_canAutoSync || !_connectivityKnown) return;
    _syncDue = false;
    unawaited(_retryPendingReports(automatic: true));
  }

  void _schedulePendingUploads() {
    _pendingUploadTimer?.cancel();
    _pendingUploadTimer = Timer.periodic(DataSaver.instance.retryInterval, (_) {
      _syncDue = true;
      // Fall back to a scheduled retry if the connectivity plugin did not
      // deliver an initial event on this device.
      _connectivityKnown = true;
      _syncPendingIfDue();
    });
  }

  Future<void> _retryPendingReports({
    String? targetId,
    bool automatic = false,
  }) async {
    final service = CloudService.instance;
    final uid = service.currentUser?.uid;
    if (uid == null) return;
    try {
      final queue = await _pendingReports;
      await queue.flush(
        uid,
        (item) => syncQueuedReportPayload(
          queue: queue,
          item: item,
          uploadImage: (bytes, {required String reportId}) async {
            final photo = await reportUploadBytes(
              bytes,
              saveData: DataSaver.instance.value,
            );
            if (service.currentUser?.uid != uid) {
              throw ReportUploadException(
                category: ReportUploadErrorCategory.authentication,
                message: 'Account changed. Sign in again to retry upload.',
              );
            }
            return service.uploadReportImage(photo, reportId: reportId);
          },
          saveReport: (reportId, data, imageUrl) async {
            if (service.currentUser?.uid != uid) {
              throw ReportUploadException(
                category: ReportUploadErrorCategory.authentication,
                message: 'Account changed. Sign in again to save this report.',
              );
            }
            final rawDetections = data['detections'];
            final detections = rawDetections is List
                ? rawDetections
                      .whereType<Map>()
                      .map((m) => Map<String, dynamic>.from(m))
                      .toList()
                : <Map<String, dynamic>>[];
            await service.addPotholeToCloud(
              reportId: reportId,
              location: LatLng(
                (data['latitude'] as num).toDouble(),
                (data['longitude'] as num).toDouble(),
              ),
              imageUrl: imageUrl,
              overallSeverity: (data['overallSeverity'] as String?) ?? 'medium',
              potholeCount: (data['potholeCount'] as num?)?.toInt() ?? 1,
              primaryDpwhCode: data['primaryDpwhCode'] as String?,
              primaryDefect: data['primaryDefect'] as String?,
              responseTime: data['responseTime'] as String?,
              correctiveMeasure: data['correctiveMeasure'] as String?,
              detections: detections,
              barangay: data['barangay'] as String?,
              city: data['city'] as String?,
              province: data['province'] as String?,
              formattedAddress: data['formattedAddress'] as String?,
              roadName: data['roadName'] as String?,
              note: data['note'] as String?,
              imageDHash: data['imageDHash'] as String?,
              gpsAccuracyMeters:
                  (data['gpsAccuracyMeters'] as num?)?.toDouble(),
            );
          },
        ),
        targetId: targetId,
        canContinue: automatic
            ? () {
                final allowed = _canAutoSync && service.currentUser?.uid == uid;
                if (!allowed) _syncDue = true;
                return allowed;
              }
            : null,
      );
    } catch (error) {
      final classified = classifyUploadError(error);
      debugPrint(
        'Pending reports retained (${classified.category.name}): ${classified.message}',
      );
    }
  }

  Future<void> _sendToMap() async {
    if (_isSending || _staticImage == null) return;
    if (_staticRecognitions == null || _staticRecognitions!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No supported road defects were detected in this image.',
          ),
        ),
      );
      return;
    }
    // Lock the reviewed frame before the first await, including verification.
    File? annotation;
    final capture = _staticImage!;
    setState(() => _isSending = true);
    try {
      final service = CloudService.instance;
      final submittingUser = service.currentUser;
      final submittingUid = submittingUser?.uid;
      if (submittingUser == null) throw StateError('Sign in to save a report.');
      final saveLocally = _isOffline;
      if (saveLocally) {
        // Local queue only. The upload service verifies the account again.
        if (!submittingUser.emailVerified &&
            !service.isGoogleAuthUser(submittingUser)) {
          throw StateError('Connect to verify your account before saving.');
        }
      } else {
        final verified = await showEmailVerificationRequiredDialog(
          context,
          isDark: AppSettings.instance.isDarkMode,
        );
        if (!verified || !mounted) return;
      }

      // 1. Obtain GPS Location
      var location = await (_photoLocation ??= _locatePhoto());
      if (!mounted) return;
      if (location.$1 == null) {
        setState(() => _photoLocation = _locatePhoto());
        location = await _photoLocation!;
      }
      if (!mounted) return;
      final (position, lguInfo) = location;
      if (position == null) {
        throw StateError(
          'A recent GPS location is required. Stay near the damage and tap Retry GPS.',
        );
      }
      final LatLng loc = LatLng(position.latitude, position.longitude);

      // 2. Save annotated image with bounding boxes
      final detections = _staticRecognitions ?? [];
      String savedPath;
      try {
        savedPath = await _saveAnnotatedImage(
          imageFile: capture,
          detections: detections,
          imgWidth: _staticImageWidth > 0 ? _staticImageWidth : 640,
          imgHeight: _staticImageHeight > 0 ? _staticImageHeight : 640,
        );
        annotation = File(savedPath);
      } catch (e) {
        if (kDebugMode) {
          debugPrint("Annotated image save error, using original photo: $e");
        }
        savedPath = capture.path;
      }

      // 4. Save pothole report to Firestore
      final int fw = _staticImageWidth > 0 ? _staticImageWidth : 640;
      final int fh = _staticImageHeight > 0 ? _staticImageHeight : 640;
      final double frameArea = fw.toDouble() * fh.toDouble();
      final overallSeverity = getOverallSeverity(detections, frameArea);
      final potholeCount = detections.isNotEmpty ? detections.length : 1;

      DpwhDefectClass primaryClass = DpwhStandards.pothole;
      if (detections.isNotEmpty) {
        // Accurately select the primary detected road distress item by top confidence
        Map<String, dynamic> topDet = detections.first;
        double topConf = -1.0;
        for (final det in detections) {
          final box = det['box'] as List<dynamic>?;
          final conf = (box != null && box.length > 4)
              ? (box[4] as num).toDouble()
              : 0.0;
          if (conf > topConf) {
            topConf = conf;
            topDet = det;
          }
        }
        primaryClass = DpwhStandards.activeClassForDetection(topDet)!;
      }

      final parsedDetections = [
        for (final detection in detections) reportDetection(detection, frameArea),
      ];

      final user = CloudService.instance.currentUser;
      if (user == null) throw StateError('Sign in before submitting a report.');
      if (user.uid != submittingUid) {
        throw StateError(
          'Account changed. Please retry from your own account.',
        );
      }
      String? imageDHash;
      try {
        final photoBytes = await File(savedPath).readAsBytes();
        imageDHash = await computeImageDHashHex(photoBytes);
      } catch (_) {}

      final queue = await _pendingReports;
      if (!mounted || service.currentUser?.uid != submittingUid) return;
      final noteText = _reportNoteController.text.trim();
      final street = _enteredStreet.trim().isNotEmpty
          ? _enteredStreet.trim()
          : lguInfo?.roadName ?? '';
      final queuedId = await queue.enqueue(user.uid, savedPath, {
        'latitude': loc.latitude,
        'longitude': loc.longitude,
        if (position.accuracy.isFinite && position.accuracy >= 0)
          'gpsAccuracyMeters': position.accuracy,
        'overallSeverity': overallSeverity,
        'potholeCount': potholeCount,
        'primaryDpwhCode': primaryClass.code,
        'primaryDefect': primaryClass.name,
        'responseTime': primaryClass.responseTime,
        'correctiveMeasure': primaryClass.correctiveMeasure,
        'detections': parsedDetections,
        'barangay': lguInfo?.barangay,
        'city': lguInfo?.city,
        'province': lguInfo?.province,
        'formattedAddress': lguInfo?.formattedAddress,
        if (street.isNotEmpty) 'roadName': street,
        if (noteText.isNotEmpty) 'note': noteText,
        'imageDHash': ?imageDHash,
      });
      if (saveLocally || _isOffline) {
        _syncDue = true;
      } else {
        await _retryPendingReports(
          targetId: DataSaver.instance.value ? queuedId : null,
        );
      }
      final pendingRecord = await queue.getById(
        queuedId,
        expectedUid: user.uid,
      );

      if (mounted) {
        // The queue owns a separate copy after enqueue succeeds.
        setState(() {
          _isSending = false;
          _clearReview();
          _currentIndex = 0;
        });

        final statusMessage = pendingRecord != null
            ? queueStatusBannerForError(
                pendingRecord.errorCategory,
                pendingRecord.errorMessage,
              )
            : '$potholeCount road defect(s) submitted for admin review. Approved reports appear live on the map.';
        final statusColor =
            pendingRecord != null &&
                pendingRecord.syncState == PendingSyncState.failed &&
                pendingRecord.errorCategory !=
                    ReportUploadErrorCategory.connectivity
            ? AppDesign.warning
            : DpwhStandards.getCodeColor(primaryClass.code);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(statusMessage),
            backgroundColor: statusColor,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      final classified = classifyUploadError(e);
      debugPrint(
        '[UPLOAD] Error in _sendToMap (${classified.category.name}): ${classified.message}',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: ${classified.message}'),
            backgroundColor: AppDesign.danger,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      // Only the queue retains an annotated copy while an upload is pending.
      unawaited(_discardCapture(annotation));
      if (!mounted) unawaited(_discardCapture(capture));
      if (mounted && _isSending) setState(() => _isSending = false);
      _syncPendingIfDue();
    }
  }

  Future<String> _saveAnnotatedImage({
    required File imageFile,
    required List<Map<String, dynamic>> detections,
    required int imgWidth,
    required int imgHeight,
  }) async {
    final rawBytes = await imageFile.readAsBytes();
    ui.Codec? codec;
    ui.Image? srcImage;
    ui.Picture? picture;
    ui.Image? annotated;
    try {
      codec = await ui.instantiateImageCodec(rawBytes);
      final frame = await codec.getNextFrame();
      srcImage = frame.image;

      const double maxDim = 960.0;
      double scale = 1.0;
      if (srcImage.width > maxDim || srcImage.height > maxDim) {
        if (srcImage.width > srcImage.height) {
          scale = maxDim / srcImage.width;
        } else {
          scale = maxDim / srcImage.height;
        }
      }

      final int targetWidth = (srcImage.width * scale).round();
      final int targetHeight = (srcImage.height * scale).round();

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, targetWidth.toDouble(), targetHeight.toDouble()),
      );

      canvas.scale(scale);
      canvas.drawImage(srcImage, Offset.zero, Paint());

      for (final det in detections) {
        if (!det.containsKey('box')) continue;
        final box = det['box'] as List<dynamic>;
        final left = (box[0] as num).toDouble();
        final top = (box[1] as num).toDouble();
        final right = (box[2] as num).toDouble();
        final bottom = (box[3] as num).toDouble();
        final conf = box.length > 4 ? (box[4] as num).toDouble() * 100 : 0.0;

        final String rawTag = det['tag'] as String? ?? '';
        final DpwhDefectClass defectClass = DpwhStandards.classify(rawTag);
        final Color boxColor = defectClass.color;
        final Color textColor = boxColor.computeLuminance() > 0.55
            ? const Color(0xFF0F172A)
            : Colors.white;

        final boxPaint = Paint()
          ..color = boxColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = (srcImage.width / 200).clamp(2.0, 8.0);

        final bgPaint = Paint()..color = boxColor;

        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), boxPaint);

        final fontSize = (srcImage.width / 36).clamp(11.0, 32.0);
        final labelH = fontSize + 8;
        final labelText =
            '[${defectClass.code}] ${defectClass.name} • ${conf.toStringAsFixed(0)}%';
        final labelW = fontSize * (labelText.length * 0.62);
        canvas.drawRect(
          Rect.fromLTWH(
            left,
            (top - labelH).clamp(0.0, srcImage.height.toDouble()),
            labelW,
            labelH,
          ),
          bgPaint,
        );

        final tp = TextPainter(
          text: TextSpan(
            text: labelText,
            style: TextStyle(
              color: textColor,
              fontSize: fontSize,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        );
        tp.layout(maxWidth: labelW);
        tp.paint(
          canvas,
          Offset(
            left + 4,
            (top - labelH + 3).clamp(3.0, srcImage.height.toDouble()),
          ),
        );
      }

      picture = recorder.endRecording();
      annotated = await picture.toImage(targetWidth, targetHeight);
      final byteData = await annotated.toByteData(
        format: ui.ImageByteFormat.png,
      );
      final pngBytes = byteData!.buffer.asUint8List();

      final potholeDir = await getTemporaryDirectory();
      final savedPath = p.join(
        potholeDir.path,
        'pothole_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await File(savedPath).writeAsBytes(pngBytes);
      return savedPath;
    } finally {
      annotated?.dispose();
      picture?.dispose();
      srcImage?.dispose();
      codec?.dispose();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription?.cancel();
    _tourController.dispose();
    _scanEpoch++;
    _scannerStartup.resumeOrCancel();
    _livePreview.dispose();
    _liveExpiry?.cancel();
    _liveBuffer.clear();
    DataSaver.instance.removeListener(_schedulePendingUploads);
    _pendingUploadTimer?.cancel();
    _potholeSubscription?.cancel();
    _userPotholeSubscription?.cancel();
    _detectionTimer?.cancel();
    if (!_isSending) unawaited(_discardCapture(_staticImage));
    _reportNoteController.dispose();
    _flutterTts.stop();
    vision?.closeYoloModel();
    if (_cameraController != null) {
      _cameraController!.dispose();
    }
    super.dispose();
  }

  List<Widget> _liveDetectionBoxes(Size size, LiveDetectionSnapshot snapshot) {
    final crop = computeVisibleScanCropRect(
      imageWidth: snapshot.width,
      imageHeight: snapshot.height,
      viewWidth: size.width,
      viewHeight: size.height,
      previewAspectRatio: _livePreviewAspectRatio,
    );
    if (crop.width <= 0 || crop.height <= 0) return const [];
    final sx = size.width / crop.width;
    final sy = size.height / crop.height;
    return [
      for (final detection in snapshot.detections)
        ..._liveDetectionBox(size, detection, crop, sx, sy),
    ];
  }

  List<Widget> _liveDetectionBox(
    Size size,
    Map<String, dynamic> detection,
    Rect crop,
    double sx,
    double sy,
  ) {
    final box = detection['box'] as List;
    final cls = DpwhStandards.activeClassForDetection(detection)!;
    final rawLeft = ((box[0] as num).toDouble() - crop.left) * sx;
    final rawTop = ((box[1] as num).toDouble() - crop.top) * sy;
    final rawRight = ((box[2] as num).toDouble() - crop.left) * sx;
    final rawBottom = ((box[3] as num).toDouble() - crop.top) * sy;
    if (rawRight <= 0 ||
        rawBottom <= 0 ||
        rawLeft >= size.width ||
        rawTop >= size.height) {
      return const [];
    }
    final left = rawLeft.clamp(0.0, size.width);
    final top = rawTop.clamp(0.0, size.height);
    final right = rawRight.clamp(0.0, size.width);
    final bottom = rawBottom.clamp(0.0, size.height);
    if (right - left < 2.0 || bottom - top < 2.0) {
      return const [];
    }
    return [
      Positioned(
        key: ValueKey('live-box-${detection['trackId']}'),
        left: left,
        top: top,
        width: right - left,
        height: bottom - top,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: cls.color, width: 3),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ),
      _buildDetectionLabelPositioned(
        viewSize: size,
        boxLeft: left,
        boxTop: top,
        boxRight: right,
        defectClass: cls,
        confidencePct: (box[4] as num).toDouble() * 100,
        animDuration: Duration.zero,
      ),
    ];
  }

  List<Widget> displayBoxesForStatic(
    Size viewSize,
    List<Map<String, dynamic>>? recs,
  ) {
    if (recs == null || recs.isEmpty) return [];
    if (_staticImageWidth == 0 || _staticImageHeight == 0) return [];

    final double viewW = viewSize.width;
    final double viewH = viewSize.height;
    final double imgW = _staticImageWidth.toDouble();
    final double imgH = _staticImageHeight.toDouble();

    // Calculate scale and offset for BoxFit.contain
    final double scale = (viewW / imgW < viewH / imgH)
        ? (viewW / imgW)
        : (viewH / imgH);
    final double renderedW = imgW * scale;
    final double renderedH = imgH * scale;
    final double offsetX = (viewW - renderedW) / 2.0;
    final double offsetY = (viewH - renderedH) / 2.0;

    final boxWidgets = <Widget>[];
    final labelWidgets = <Widget>[];

    for (final result in recs) {
      if (!result.containsKey("box")) continue;
      final box = result["box"] as List<dynamic>;
      final double left = (offsetX + (box[0] as num).toDouble() * scale).clamp(
        offsetX,
        offsetX + renderedW,
      );
      final double top = (offsetY + (box[1] as num).toDouble() * scale).clamp(
        offsetY,
        offsetY + renderedH,
      );
      final double right = (offsetX + (box[2] as num).toDouble() * scale).clamp(
        offsetX,
        offsetX + renderedW,
      );
      final double bottom = (offsetY + (box[3] as num).toDouble() * scale)
          .clamp(offsetY, offsetY + renderedH);
      final double confidence = box.length > 4
          ? (box[4] as num).toDouble() * 100
          : 0.0;
      final DpwhDefectClass defectClass = DpwhStandards.classify(
        result['tag'] as String? ?? '',
      );
      final Color boxColor = defectClass.color;

      boxWidgets.add(
        Positioned(
          left: left,
          top: top,
          width: (right - left).clamp(2.0, renderedW),
          height: (bottom - top).clamp(2.0, renderedH),
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(10.0)),
                border: Border.all(color: boxColor, width: 3.0),
              ),
            ),
          ),
        ),
      );

      labelWidgets.add(
        _buildDetectionLabelPositioned(
          viewSize: viewSize,
          boxLeft: left,
          boxTop: top,
          boxRight: right,
          defectClass: defectClass,
          confidencePct: confidence,
        ),
      );
    }

    return [...boxWidgets, ...labelWidgets];
  }

  /// Renders the detection tag pill independently of narrow bounding-box widths
  /// so narrow cracks never force vertical character wrapping or edge clipping.
  Widget _buildDetectionLabelPositioned({
    required Size viewSize,
    required double boxLeft,
    required double boxTop,
    required double boxRight,
    required DpwhDefectClass defectClass,
    required double confidencePct,
    Duration? animDuration,
  }) {
    final Color boxColor = defectClass.color;
    final Color textColor = boxColor.computeLuminance() > 0.55
        ? const Color(0xFF0F172A)
        : Colors.white;
    final String label =
        '${defectClass.code} ${defectClass.name}${confidencePct > 0 ? " ${confidencePct.toStringAsFixed(0)}%" : ""}';

    final double safeTopMax = (viewSize.height - 32.0).clamp(
      6.0,
      viewSize.height,
    );
    final double preferredTop = boxTop >= 30.0 ? boxTop - 25.0 : boxTop + 4.0;
    final double pillTop = preferredTop.clamp(6.0, safeTopMax);
    final bool anchorRight = boxLeft > viewSize.width * 0.55;
    final double maxAvailableWidth = anchorRight
        ? (boxRight - 8.0).clamp(96.0, 232.0)
        : (viewSize.width - boxLeft - 8.0).clamp(96.0, 232.0);
    final double pillLeft = boxLeft.clamp(
      8.0,
      (viewSize.width - 104.0).clamp(8.0, viewSize.width),
    );
    final double pillRight = (viewSize.width - boxRight).clamp(
      8.0,
      (viewSize.width - 104.0).clamp(8.0, viewSize.width),
    );

    final Widget pill = IgnorePointer(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxAvailableWidth),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: boxColor,
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
        ),
      ),
    );

    if (animDuration != null) {
      return AnimatedPositioned(
        duration: animDuration,
        curve: Curves.easeOutCubic,
        left: anchorRight ? null : pillLeft,
        right: anchorRight ? pillRight : null,
        top: pillTop,
        child: pill,
      );
    }

    return Positioned(
      left: anchorRight ? null : pillLeft,
      right: anchorRight ? pillRight : null,
      top: pillTop,
      child: pill,
    );
  }

  Future<void> _discardCapture(File? file) async {
    if (file == null) return;
    try {
      await FileImage(file).evict();
      await file.delete();
    } on FileSystemException {
      // The OS can already have reclaimed the temporary capture.
    }
  }

  void _clearReview() {
    unawaited(_discardCapture(_staticImage));
    _reportNoteController.clear();
    _staticImage = null;
    _staticRecognitions = null;
    _photoDetectionError = null;
    _photoLocation = null;
    _enteredStreet = '';
    _isAnalyzingPhoto = false;
  }

  void _closeScanner() {
    if (_isSending || _isCapturingScan) return;
    if (_tourController.isRunning) _tourController.cancelWithoutCompleting();
    if (_isRealtimeMode || _isStartingCamera) unawaited(_stopRealtime());
    setState(() {
      _clearReview();
      _cameraError = null;
      _currentIndex = 0;
    });
    _syncPendingIfDue();
  }

  void _retake() {
    if (_tourController.isRunning) _tourController.cancelWithoutCompleting();
    setState(_clearReview);
    unawaited(_openCamera());
  }

  Widget _buildScanner() {
    final file = _staticImage;
    if (file != null) {
      return ScannerReviewView(
        summaryKey: _tourReviewSummaryKey,
        submitKey: _tourReviewSubmitKey,
        retakeKey: _tourReviewRetakeKey,
        analyzing: _isAnalyzingPhoto,
        offline: _isOffline,
        sending: _isSending,
        error: _photoDetectionError,
        detections: _staticRecognitions ?? const [],
        onClose: _closeScanner,
        onZoom: () => _zoomPhoto(file),
        onRetake: _retake,
        onSubmit: _sendToMap,
        location: _reviewLocation(file),
        photo: LayoutBuilder(
          builder: (context, box) => Stack(
            fit: StackFit.expand,
            children: [
              Image.file(file, fit: BoxFit.contain, excludeFromSemantics: true),
              ...displayBoxesForStatic(box.biggest, _staticRecognitions),
            ],
          ),
        ),
      );
    }
    final controller = _cameraController;
    if (!_isRealtimeMode || controller == null) {
      return ScannerStartView(
        startKey: _tourScannerStartKey,
        closeKey: _tourScannerCloseKey,
        onStart: _openCamera,
        onClose: _closeScanner,
        starting: _isStartingCamera,
        error: _cameraError,
      );
    }

    return ValueListenableBuilder(
      valueListenable: _livePreview,
      child: RepaintBoundary(child: CameraPreview(controller)),
      builder: (context, value, camera) {
        final frame = value?.frame;
        final held = value?.held ?? false;
        return ScannerLiveView(
          closeKey: _tourScannerCloseKey,
          captureKey: _tourScannerCaptureKey,
          onClose: _closeScanner,
          onCapture: _captureFromStream,
          busy: _isCapturingScan,
          preparing: !_isModelLoaded,
          count: frame?.detections.length ?? 0,
          held: held,
          viewfinder: LayoutBuilder(
            builder: (context, box) {
              _liveCameraViewSize = box.biggest;
              final aspect = _livePreviewAspectRatio =
                  _cameraPreviewDisplayAspectRatio(controller);
              return Stack(
                fit: StackFit.expand,
                children: [
                  ClipRect(
                    child: FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: aspect * 1000,
                        height: 1000,
                        child: camera,
                      ),
                    ),
                  ),
                  if (frame != null && !held)
                    ..._liveDetectionBoxes(box.biggest, frame),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _reviewLocation(File file) {
    return FutureBuilder<(Position?, LguLocationInfo?)>(
      key: ValueKey(file.path),
      future: _photoLocation,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Text('Finding location…');
        }
        final position = snapshot.data?.$1;
        final address = snapshot.data?.$2;
        final accuracy = position == null
            ? (label: 'GPS unavailable', warning: true)
            : gpsReading(position.accuracy);
        final dark = Theme.of(context).brightness == Brightness.dark;
        final color = accuracy.warning
            ? (dark ? const Color(0xffffdc94) : const Color(0xff873600))
            : AppDesign.textSecondary(dark);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (address != null && address.roadName.isNotEmpty)
              Text(
                [
                  address.roadName,
                  if (address.barangay.isNotEmpty &&
                      !address.barangay.startsWith('Unspecified'))
                    address.barangay,
                ].join(' · '),
              )
            else
              TextFormField(
                initialValue: _enteredStreet,
                enabled: !_isSending,
                maxLength: 256,
                decoration: const InputDecoration(
                  labelText: 'Street name (optional)',
                  counterText: '',
                ),
                onChanged: (value) => _enteredStreet = value,
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  accuracy.warning
                      ? Icons.gps_not_fixed_rounded
                      : Icons.gps_fixed_rounded,
                  size: 18,
                  color: color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(accuracy.label, style: TextStyle(color: color)),
                ),
                if (accuracy.warning)
                  TextButton(
                    onPressed: _isSending
                        ? null
                        : () => setState(() => _photoLocation = _locatePhoto()),
                    child: const Text('Retry GPS'),
                  ),
              ],
            ),
            if (accuracy.warning)
              const Text(
                'Stay near the damage and retry with a clear view of the sky.',
              ),
          ],
        );
      },
    );
  }

  Future<void> _zoomPhoto(File file) => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Image.file(file, fit: BoxFit.contain),
          ),
          Align(
            alignment: Alignment.topRight,
            child: SafeArea(
              minimum: const EdgeInsets.all(8),
              child: IconButton.filled(
                tooltip: 'Close photo',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Scaffold(
        body: IndexedStack(
          index: _currentIndex == 0
              ? 0
              : (_currentIndex > 1 ? 1 : _currentIndex),
          children: [
            MapScreen(
              key: _mapScreenKey,
              detectedPotholes: _detectedPotholes,
              onDeleteDetectedPothole: _deleteDetectedPothole,
              onAddDetectedPothole: _addMarkerFromMap,
              corridorReportFetcher: _fetchApprovedReportsInCorridor,
              onOpenProfile: () => setState(() => _currentIndex = 1),
              isMapActive: _currentIndex == 0,
              reportsLastUpdatedAt: _reportsLastUpdatedAt,
              isUsingCachedData: _isUsingCachedData,
            ),
            ProfileScreen(
              onSwitchToMap: () => setState(() => _currentIndex = 0),
              onLocateOnMap: (location, docId, data) {
                setState(() => _currentIndex = 0);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _mapScreenKey.currentState?.locatePothole(
                    location,
                    docId,
                    data,
                  );
                });
              },
              onLocateAllOnMap: (locations, {String filterLabel = 'all'}) {
                setState(() => _currentIndex = 0);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _mapScreenKey.currentState?.locateAllPotholes(
                    locations,
                    filterLabel: filterLabel,
                  );
                });
              },
            ),
          ],
        ),
      );
    }

    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return ListenableBuilder(
      listenable: _tourController,
      builder: (context, _) {
        final bool isDark = Theme.of(context).brightness == Brightness.dark;
        final bool hideBottomNav =
            _currentIndex == 1 && (_isRealtimeMode || _staticImage != null);
        final Widget scaffold = Scaffold(
          extendBody: true,
          body: IndexedStack(
            index: _currentIndex,
            children: [
              MapScreen(
                key: _mapScreenKey,
                detectedPotholes: _detectedPotholes,
                onDeleteDetectedPothole: _deleteDetectedPothole,
                onAddDetectedPothole: _addMarkerFromMap,
                corridorReportFetcher: _fetchApprovedReportsInCorridor,
                onOpenProfile: () => _onTabSelected(3),
                onOpenScanner: () => _onTabSelected(1),
                onReplayTour: _replayAppTour,
                tourController: _tourController,
                tourSearchBarKey: _tourMapSearchKey,
                tourLayersFilterKey: _tourMapFiltersKey,
                isTourActive: _tourController.isRunning,
                isMapActive: _currentIndex == 0,
                reportsLastUpdatedAt: _reportsLastUpdatedAt,
                isUsingCachedData: _isUsingCachedData,
              ),
              if (_currentIndex == 1)
                _buildScanner()
              else
                const SizedBox.shrink(),
              if (_openedTabs.contains(2))
                ProfileScreen(
                  section: ProfileScreenSection.reports,
                  tourTargets: _reportGuideTargets,
                  pendingQueue: _resolvedPendingQueue,
                  onRetryPendingReports: _retryPendingReports,
                  onSwitchToMap: () => _onTabSelected(0),
                  onOpenScan: () => _onTabSelected(1),
                  onReplayTour: _replayAppTour,
                  onLocateOnMap: (location, docId, data) {
                    _onTabSelected(0);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _mapScreenKey.currentState?.locatePothole(
                        location,
                        docId,
                        data,
                      );
                    });
                  },
                  onLocateAllOnMap: (locations, {String filterLabel = 'all'}) {
                    _onTabSelected(0);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _mapScreenKey.currentState?.locateAllPotholes(
                        locations,
                        filterLabel: filterLabel,
                      );
                    });
                  },
                )
              else
                const SizedBox.shrink(),
              if (_openedTabs.contains(3))
                ProfileScreen(
                  section: ProfileScreenSection.profile,
                  tourTargets: _profileGuideTargets,
                  pendingQueue: _resolvedPendingQueue,
                  onRetryPendingReports: _retryPendingReports,
                  onSwitchToMap: () => _onTabSelected(0),
                  onOpenScan: () => _onTabSelected(1),
                  onReplayTour: _replayAppTour,
                  onLocateOnMap: (location, docId, data) {
                    _onTabSelected(0);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _mapScreenKey.currentState?.locatePothole(
                        location,
                        docId,
                        data,
                      );
                    });
                  },
                  onLocateAllOnMap: (locations, {String filterLabel = 'all'}) {
                    _onTabSelected(0);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _mapScreenKey.currentState?.locateAllPotholes(
                        locations,
                        filterLabel: filterLabel,
                      );
                    });
                  },
                )
              else
                const SizedBox.shrink(),
            ],
          ),
          bottomNavigationBar: ValueListenableBuilder<bool>(
            valueListenable: AppSettings.instance.isRouteActiveNotifier,
            builder: (context, isRouteActive, child) {
              if (isRouteActive || hideBottomNav) {
                return const SizedBox.shrink();
              }
              return MobileFloatingNavBar(
                currentIndex: _currentIndex,
                onTabSelected: _onTabSelected,
                isDark: isDark,
                disableAnimations: disableAnimations,
                scanKey: _tourNavScanKey,
                reportsKey: _tourNavReportsKey,
                profileKey: _tourNavProfileKey,
              );
            },
          ),
        );

        return Stack(
          children: [
            PopScope(
              canPop: _currentIndex != 1,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && _currentIndex == 1) _closeScanner();
              },
              child: scaffold,
            ),
            SpotlightTourOverlay(controller: _tourController),
          ],
        );
      },
    );
  }
}
