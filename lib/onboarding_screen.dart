import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_design.dart';
import 'app_settings.dart';
import 'dpwh_standards.dart';
import 'mobile_components.dart';

/// Preference key tracking whether user has completed the first-install onboarding.
const String kHasSeenOnboardingPrefKey = 'has_seen_onboarding_v1';

/// Checks if this is a first-time install / launch.
Future<bool> checkHasSeenOnboarding() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(kHasSeenOnboardingPrefKey) ?? false;
  } catch (_) {
    return false;
  }
}

/// Marks onboarding as completed in local storage.
Future<void> markOnboardingCompleted() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kHasSeenOnboardingPrefKey, true);
  } catch (_) {}
}

/// Clean, easy-to-read 5-step onboarding & permission guide for RoadSense AI.
class OnboardingScreen extends StatefulWidget {
  final VoidCallback onComplete;
  final bool isReviewMode;

  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.isReviewMode = false,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  static const int _totalPages = 5;

  bool _isRequestingPermissions = false;
  bool _locationGranted = false;
  bool _locationDeniedForever = false;
  bool _cameraGranted = kIsWeb;
  bool _cameraDenied = false;
  bool _attemptedPermissionPrompt = false;

  bool get _bothGranted => _locationGranted && _cameraGranted;
  bool get _needsFallbackSettings =>
      _locationDeniedForever || _cameraDenied || _attemptedPermissionPrompt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshLocationPermissionState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _currentPage == _totalPages - 1) {
      _refreshLocationPermissionState();
    }
  }

  Future<void> _refreshLocationPermissionState() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (!mounted) return;
      setState(() {
        _locationGranted =
            perm == LocationPermission.always ||
            perm == LocationPermission.whileInUse;
        _locationDeniedForever = perm == LocationPermission.deniedForever;
      });
    } catch (_) {}
  }

  Future<bool> _requestLocationOnly() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      final granted =
          perm == LocationPermission.always ||
          perm == LocationPermission.whileInUse;
      if (mounted) {
        setState(() {
          _locationGranted = granted;
          _locationDeniedForever = perm == LocationPermission.deniedForever;
        });
      }
      return granted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestCameraOnly() async {
    if (kIsWeb) {
      if (mounted) {
        setState(() {
          _cameraGranted = true;
          _cameraDenied = false;
        });
      }
      return true;
    }
    CameraController? tempController;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        return false;
      }
      tempController = CameraController(
        cams.first,
        ResolutionPreset.low,
        enableAudio: false,
      );
      await tempController.initialize();
      if (mounted) {
        setState(() {
          _cameraGranted = true;
          _cameraDenied = false;
        });
      }
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _cameraGranted = false;
          _cameraDenied = true;
        });
      }
      return false;
    } finally {
      try {
        await tempController?.dispose();
      } catch (_) {}
    }
  }

  Future<void> _requestAllAndContinue() async {
    if (_isRequestingPermissions) return;
    setState(() => _isRequestingPermissions = true);
    HapticFeedback.mediumImpact();
    try {
      final locOk = await _requestLocationOnly();
      if (!kIsWeb) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final camOk = await _requestCameraOnly();
      if (mounted) {
        setState(() => _attemptedPermissionPrompt = true);
      }
      if (locOk && camOk) {
        await _finishOnboarding();
      }
    } finally {
      if (mounted) {
        setState(() => _isRequestingPermissions = false);
      }
    }
  }

  Future<void> _openSystemAppSettings() async {
    HapticFeedback.selectionClick();
    try {
      await Geolocator.openAppSettings();
    } catch (_) {}
  }

  void _goToPage(int page) {
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      page,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finishOnboarding() async {
    HapticFeedback.mediumImpact();
    if (!widget.isReviewMode) {
      await markOnboardingCompleted();
    }
    if (mounted) {
      widget.onComplete();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppSettings.instance.themeModeNotifier,
      builder: (context, _, _) {
        final isDark = AppSettings.instance.isDarkMode;
        final bgColor = AppDesign.bg(isDark);
        final textColor = AppDesign.textPrimary(isDark);
        final subtextColor = AppDesign.textSecondary(isDark);
        final accentColor = AppDesign.accent(isDark);
        final borderColor = AppDesign.border(isDark);

        return Scaffold(
          backgroundColor: bgColor,
          body: SafeArea(
            child: Column(
              children: [
                _buildTopBar(isDark, subtextColor, accentColor, borderColor),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (idx) {
                      setState(() => _currentPage = idx);
                      if (idx == _totalPages - 1) {
                        _refreshLocationPermissionState();
                      }
                    },
                    children: [
                      _buildPageShell(
                        child: _buildWelcomePage(
                          isDark,
                          textColor,
                          subtextColor,
                          accentColor,
                        ),
                      ),
                      _buildPageShell(
                        child: _buildScannerPage(
                          isDark,
                          textColor,
                          subtextColor,
                          accentColor,
                        ),
                      ),
                      _buildPageShell(
                        child: _buildRoutesPage(
                          isDark,
                          textColor,
                          subtextColor,
                          accentColor,
                        ),
                      ),
                      _buildPageShell(
                        child: _buildReportsPage(
                          isDark,
                          textColor,
                          subtextColor,
                          accentColor,
                        ),
                      ),
                      _buildPageShell(
                        child: _buildPermissionsPage(
                          isDark,
                          textColor,
                          subtextColor,
                          accentColor,
                        ),
                      ),
                    ],
                  ),
                ),
                _buildBottomDock(
                  isDark,
                  textColor,
                  subtextColor,
                  accentColor,
                  borderColor,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(
    bool isDark,
    Color subtextColor,
    Color accentColor,
    Color borderColor,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
      child: Row(
        children: [
          RoadSenseLogo(size: 30, showWordmark: true, isDarkOverride: isDark),
          const Spacer(),
          Text(
            '${_currentPage + 1} / $_totalPages',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: subtextColor,
            ),
          ),
          const SizedBox(width: 6),
          if (widget.isReviewMode)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Close',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: accentColor,
                ),
              ),
            )
          else if (_currentPage < _totalPages - 1)
            TextButton(
              onPressed: _finishOnboarding,
              child: Text(
                'Skip',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: subtextColor,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPageShell({required Widget child}) {
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: child,
        ),
      ),
    );
  }

  Widget _buildHeroIcon({
    required IconData icon,
    required Color color,
    required bool isDark,
    Widget? customChild,
  }) {
    return Container(
      width: 92,
      height: 92,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
      ),
      child: customChild ?? Icon(icon, size: 42, color: color),
    );
  }

  Widget _buildFeatureRow({
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required Color textColor,
    required Color subtextColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppDesign.surface(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppDesign.border(isDark)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: isDark ? 0.18 : 0.11),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 21, color: iconColor),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    color: subtextColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── PAGE 1: WELCOME ─────────────────────────────────────────────────────────
  Widget _buildWelcomePage(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      children: [
        _buildHeroIcon(
          icon: Icons.explore_rounded,
          color: accentColor,
          isDark: isDark,
          customChild: RoadSenseLogo(size: 56, isDarkOverride: isDark),
        ),
        const SizedBox(height: 22),
        Text(
          'Welcome to RoadSense',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'See verified road hazards in Brgy. Poblacion, scan defects with AI, and travel safer streets.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, height: 1.45, color: subtextColor),
        ),
        const SizedBox(height: 24),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.map_rounded,
          iconColor: accentColor,
          title: 'Live Hazard Map',
          subtitle: 'View reported potholes and road cracks before you drive.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
        const SizedBox(height: 10),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.camera_alt_rounded,
          iconColor: const Color(0xFF047857),
          title: 'AI Road Scanner',
          subtitle: 'Spot 4 road defect types right from your phone camera.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
        const SizedBox(height: 10),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.verified_rounded,
          iconColor: const Color(0xFFB45309),
          title: 'Easy Report Tracking',
          subtitle: 'Follow every submitted report from pending to approved.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
      ],
    );
  }

  // ── PAGE 2: AI SCANNER ──────────────────────────────────────────────────────
  Widget _buildScannerPage(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      children: [
        _buildHeroIcon(
          icon: Icons.document_scanner_rounded,
          color: accentColor,
          isDark: isDark,
        ),
        const SizedBox(height: 22),
        Text(
          'Scan Roads with AI',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Point your camera at the road ahead. Save a clear frame when a pothole or crack is detected.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, height: 1.45, color: subtextColor),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: DpwhStandards.allClasses
              .map((cls) => MobileDefectPill(defectClass: cls, showCode: false))
              .toList(),
        ),
        const SizedBox(height: 20),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.add_road_rounded,
          iconColor: const Color(0xFF0284C7),
          title: 'Keep the road in view',
          subtitle:
              'Include the surrounding lane. Longitudinal cracks run along the road and transverse cracks run across it.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
        const SizedBox(height: 10),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.crop_free_rounded,
          iconColor: const Color(0xFF047857),
          title: 'Privacy Auto-Crop',
          subtitle:
              'Saved report images focus tightly on the damaged pavement before upload.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
      ],
    );
  }

  // ── PAGE 3: SAFER ROUTES ────────────────────────────────────────────────────
  Widget _buildRoutesPage(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      children: [
        _buildHeroIcon(
          icon: Icons.alt_route_rounded,
          color: const Color(0xFF047857),
          isDark: isDark,
        ),
        const SizedBox(height: 22),
        Text(
          'Safer Routes & Alerts',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Plan Point A-to-B trips with live pothole counts and get early warnings before rough pavement.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, height: 1.45, color: subtextColor),
        ),
        const SizedBox(height: 24),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.route_rounded,
          iconColor: accentColor,
          title: 'Compare Fewer-Pothole Routes',
          subtitle:
              'See how many hazards sit along each path and switch to a smoother route in one tap.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
        const SizedBox(height: 10),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.notifications_active_rounded,
          iconColor: const Color(0xFFDC2626),
          title: 'Pothole Ahead Banner',
          subtitle:
              'Shows distance, defect type, and severity ahead without needing to tap the screen.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
      ],
    );
  }

  // ── PAGE 4: REPORTS & STATUS ────────────────────────────────────────────────
  Widget _buildReportsPage(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      children: [
        _buildHeroIcon(
          icon: Icons.fact_check_rounded,
          color: const Color(0xFFB45309),
          isDark: isDark,
        ),
        const SizedBox(height: 22),
        Text(
          'Review Before You Submit',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Nothing leaves your phone automatically. You always review captured detections before sending.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, height: 1.45, color: subtextColor),
        ),
        const SizedBox(height: 24),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.cloud_upload_rounded,
          iconColor: accentColor,
          title: 'Works Offline Too',
          subtitle:
              'Queued reports stay safely in My Reports and upload automatically when internet returns.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
        const SizedBox(height: 10),
        _buildFeatureRow(
          isDark: isDark,
          icon: Icons.assignment_turned_in_rounded,
          iconColor: const Color(0xFF047857),
          title: 'Pending to Live on Map',
          subtitle:
              'Once verified by a moderator, your report warns nearby drivers on the live map.',
          textColor: textColor,
          subtextColor: subtextColor,
        ),
      ],
    );
  }

  // ── PAGE 5: PERMISSIONS (GPS & CAMERA/VIDEO) ────────────────────────────────
  Widget _buildPermissionsPage(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      children: [
        _buildHeroIcon(
          icon: _bothGranted
              ? Icons.verified_user_rounded
              : Icons.security_rounded,
          color: const Color(0xFF047857),
          isDark: isDark,
        ),
        const SizedBox(height: 20),
        Text(
          'Allow GPS & Camera',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'RoadSense needs location and video camera access so live alerts and AI scanning work properly.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14.5, height: 1.45, color: subtextColor),
        ),
        const SizedBox(height: 20),
        _buildPermissionTile(
          isDark: isDark,
          icon: Icons.my_location_rounded,
          title: 'GPS Location',
          description:
              'Centers the map on you, warns of hazards ahead, and tags report coordinates.',
          granted: _locationGranted,
          denied: _locationDeniedForever,
          accentColor: accentColor,
          textColor: textColor,
          subtextColor: subtextColor,
          onAllow: () async {
            final ok = await _requestLocationOnly();
            if (!ok && mounted) {
              setState(() => _attemptedPermissionPrompt = true);
            }
          },
          onOpenSettings: _openSystemAppSettings,
        ),
        const SizedBox(height: 12),
        _buildPermissionTile(
          isDark: isDark,
          icon: Icons.videocam_rounded,
          title: 'Camera & Video',
          description:
              'Runs on-device AI road detection and lets you save hazard photos for review.',
          granted: _cameraGranted,
          denied: _cameraDenied,
          accentColor: const Color(0xFFB45309),
          textColor: textColor,
          subtextColor: subtextColor,
          onAllow: () async {
            final ok = await _requestCameraOnly();
            if (!ok && mounted) {
              setState(() => _attemptedPermissionPrompt = true);
            }
          },
          onOpenSettings: _openSystemAppSettings,
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppDesign.sunken(isDark),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppDesign.border(isDark)),
          ),
          child: Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 17, color: subtextColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'All AI detection runs locally on your phone. Nothing uploads unless you submit a report.',
                  style: TextStyle(fontSize: 12.5, color: subtextColor),
                ),
              ),
            ],
          ),
        ),
        if (!_bothGranted && _needsFallbackSettings) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Permission was not allowed yet',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'You can open App Settings to enable GPS and Camera anytime, or continue browsing the map without them.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: subtextColor,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _openSystemAppSettings,
                      icon: const Icon(Icons.settings_outlined, size: 17),
                      label: const Text('Open App Settings'),
                    ),
                    TextButton(
                      onPressed: _finishOnboarding,
                      child: const Text('Continue anyway'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPermissionTile({
    required bool isDark,
    required IconData icon,
    required String title,
    required String description,
    required bool granted,
    required bool denied,
    required Color accentColor,
    required Color textColor,
    required Color subtextColor,
    required VoidCallback onAllow,
    required VoidCallback onOpenSettings,
  }) {
    final statusColor = granted
        ? const Color(0xFF16A34A)
        : (denied ? const Color(0xFFD97706) : accentColor);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppDesign.surface(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: granted
              ? const Color(0xFF16A34A).withValues(alpha: 0.45)
              : AppDesign.border(isDark),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: isDark ? 0.18 : 0.11),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 22, color: statusColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: subtextColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (granted)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF16A34A).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 15,
                    color: Color(0xFF16A34A),
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Allowed',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF16A34A),
                    ),
                  ),
                ],
              ),
            )
          else if (denied)
            TextButton(
              onPressed: onOpenSettings,
              child: const Text(
                'Settings',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          else
            FilledButton.tonal(
              onPressed: _isRequestingPermissions ? null : onAllow,
              child: const Text(
                'Allow',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomDock(
    bool isDark,
    Color textColor,
    Color subtextColor,
    Color accentColor,
    Color borderColor,
  ) {
    final isLastPage = _currentPage == _totalPages - 1;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      decoration: BoxDecoration(
        color: AppDesign.surface(isDark),
        border: Border(top: BorderSide(color: borderColor, width: 1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(_totalPages, (index) {
                  final active = _currentPage == index;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    margin: const EdgeInsets.only(right: 6),
                    width: active ? 22 : 7,
                    height: 6,
                    decoration: BoxDecoration(
                      color: active
                          ? accentColor
                          : AppDesign.borderStrong(isDark),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  );
                }),
              ),
              const Spacer(),
              if (_currentPage > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: OutlinedButton(
                    onPressed: () => _goToPage(_currentPage - 1),
                    style: AppDesign.outlinedButtonStyle(
                      isDark: isDark,
                      borderRadius: AppDesign.radiusMd,
                    ),
                    child: Text(
                      'Back',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                    ),
                  ),
                ),
              if (isLastPage)
                ElevatedButton(
                  onPressed: _isRequestingPermissions
                      ? null
                      : (_bothGranted
                            ? _finishOnboarding
                            : _requestAllAndContinue),
                  style: AppDesign.primaryButtonStyle(
                    isDark: isDark,
                    borderRadius: AppDesign.radiusMd,
                  ),
                  child: Text(
                    _isRequestingPermissions
                        ? 'Checking...'
                        : (_bothGranted ? 'Get Started' : 'Allow & Continue'),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                ElevatedButton(
                  onPressed: () => _goToPage(_currentPage + 1),
                  style: AppDesign.primaryButtonStyle(
                    isDark: isDark,
                    borderRadius: AppDesign.radiusMd,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Next',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(Icons.arrow_forward_rounded, size: 17),
                    ],
                  ),
                ),
            ],
          ),
          if (isLastPage && !_bothGranted) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: _finishOnboarding,
                child: Text(
                  'Not now — continue without permissions',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: subtextColor,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
