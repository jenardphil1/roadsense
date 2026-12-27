import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'app_settings.dart';
import 'data_saver.dart';
import 'pothole_notifier.dart';
import 'app_design.dart';
import 'mobile_components.dart';
import 'onboarding_screen.dart';
import 'web_design.dart';

/// ─────────────────────────────────────────────────────────────────────────────
/// WEB PLATFORM SETTINGS DIALOG
/// Premium Desktop & Web Console Settings Center
/// ─────────────────────────────────────────────────────────────────────────────
class WebSettingsDialog extends StatefulWidget {
  final VoidCallback? onSettingsChanged;
  final VoidCallback? onPlacePinOnMap;
  final bool showMapPinPicker;

  const WebSettingsDialog({
    super.key,
    this.onSettingsChanged,
    this.onPlacePinOnMap,
    this.showMapPinPicker = true,
  });

  @override
  State<WebSettingsDialog> createState() => _WebSettingsDialogState();
}

enum _WebSettingsTab { appearance, gis, devTools, system }

class _WebSettingsDialogState extends State<WebSettingsDialog> {
  final settings = AppSettings.instance;
  _WebSettingsTab _currentTab = _WebSettingsTab.appearance;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: settings.themeModeNotifier,
      builder: (context, currentThemeMode, _) {
        final isDark = currentThemeMode == ThemeMode.system
            ? (MediaQuery.platformBrightnessOf(context) == Brightness.dark)
            : (currentThemeMode == ThemeMode.dark);

        final Color modalBg = WebDesign.surface(isDark);
        final Color sidebarBg = WebDesign.sunken(isDark);
        final Color cardBg = WebDesign.surface(isDark);
        final Color itemHoverBg = WebDesign.hover(isDark);
        final Color borderColor = WebDesign.border(isDark);
        final Color textColor = WebDesign.textPrimary(isDark);
        final Color subtextColor = WebDesign.textSecondary(isDark);
        final Color accentColor = WebDesign.brand(isDark);

        final viewport = MediaQuery.sizeOf(context);
        final isCompact = viewport.width < 700;
        final isNarrow = viewport.width < 480;
        final maxDialogWidth = math.min(
          780.0,
          viewport.width - (isNarrow ? 24.0 : 40.0),
        );
        final maxDialogHeight = math.min(620.0, viewport.height * 0.88);

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: EdgeInsets.symmetric(
            horizontal: isNarrow ? 12 : 20,
            vertical: isNarrow ? 16 : 24,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WebDesign.radiusXl),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxDialogWidth,
              maxHeight: maxDialogHeight,
            ),
            child: Container(
              width: maxDialogWidth,
              height: maxDialogHeight,
              decoration: BoxDecoration(
                color: modalBg,
                borderRadius: BorderRadius.circular(WebDesign.radiusXl),
                border: Border.all(color: borderColor, width: 1.0),
                boxShadow: WebDesign.shadowLg(isDark),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  // ── TOP MODAL HEADER ───────────────────────────────────────
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isNarrow ? 16 : 24,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: modalBg,
                      border: Border(bottom: BorderSide(color: borderColor)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(
                              WebDesign.radiusMd,
                            ),
                          ),
                          child: const Icon(
                            Icons.tune_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Preferences & Map Display',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              if (!isNarrow)
                                Text(
                                  'Theme, map layers, and diagnostic controls',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          tooltip: 'Close settings',
                          icon: Icon(
                            Icons.close_rounded,
                            color: subtextColor,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── COMPACT TOP TAB BAR (Narrow Viewports) ─────────────────
                  if (isCompact)
                    Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: sidebarBg,
                        border: Border(bottom: BorderSide(color: borderColor)),
                      ),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        children: [
                          _buildCompactTab(
                            Icons.palette_rounded,
                            'Appearance',
                            _WebSettingsTab.appearance,
                            isDark,
                            accentColor,
                            textColor,
                            subtextColor,
                          ),
                          _buildCompactTab(
                            Icons.map_rounded,
                            'GIS & Display',
                            _WebSettingsTab.gis,
                            isDark,
                            accentColor,
                            textColor,
                            subtextColor,
                          ),
                          _buildCompactTab(
                            Icons.construction_rounded,
                            'Dev Tools',
                            _WebSettingsTab.devTools,
                            isDark,
                            accentColor,
                            textColor,
                            subtextColor,
                          ),
                          _buildCompactTab(
                            Icons.info_outline_rounded,
                            'System',
                            _WebSettingsTab.system,
                            isDark,
                            accentColor,
                            textColor,
                            subtextColor,
                          ),
                        ],
                      ),
                    ),

                  // ── MAIN BODY (Desktop Split View or Full Content) ──────────
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Left Sidebar (Desktop only)
                        if (!isCompact)
                          Container(
                            width: 220,
                            decoration: BoxDecoration(
                              color: sidebarBg,
                              border: Border(
                                right: BorderSide(color: borderColor),
                              ),
                            ),
                            padding: const EdgeInsets.symmetric(
                              vertical: 16,
                              horizontal: 12,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 10,
                                    bottom: 8,
                                  ),
                                  child: Text(
                                    'PREFERENCES',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: subtextColor,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ),
                                _buildSidebarItem(
                                  Icons.palette_rounded,
                                  'Appearance',
                                  _WebSettingsTab.appearance,
                                  isDark,
                                  accentColor,
                                  textColor,
                                  subtextColor,
                                  itemHoverBg,
                                ),
                                _buildSidebarItem(
                                  Icons.map_rounded,
                                  'GIS & Display',
                                  _WebSettingsTab.gis,
                                  isDark,
                                  accentColor,
                                  textColor,
                                  subtextColor,
                                  itemHoverBg,
                                ),
                                _buildSidebarItem(
                                  Icons.construction_rounded,
                                  'Developer Tools',
                                  _WebSettingsTab.devTools,
                                  isDark,
                                  accentColor,
                                  textColor,
                                  subtextColor,
                                  itemHoverBg,
                                ),
                                const SizedBox(height: 12),
                                Divider(color: borderColor, height: 1),
                                const SizedBox(height: 12),
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 10,
                                    bottom: 8,
                                  ),
                                  child: Text(
                                    'PLATFORM',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: subtextColor,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ),
                                _buildSidebarItem(
                                  Icons.info_outline_rounded,
                                  'System & About',
                                  _WebSettingsTab.system,
                                  isDark,
                                  accentColor,
                                  textColor,
                                  subtextColor,
                                  itemHoverBg,
                                ),
                              ],
                            ),
                          ),

                        // Right Content Panel
                        Expanded(
                          child: Container(
                            color: modalBg,
                            padding: const EdgeInsets.all(24),
                            child: SingleChildScrollView(
                              child: _buildCurrentTabContent(
                                isDark: isDark,
                                cardBg: cardBg,
                                borderColor: borderColor,
                                textColor: textColor,
                                subtextColor: subtextColor,
                                accentColor: accentColor,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── BOTTOM MODAL ACTIONS FOOTER ───────────────────────────
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isNarrow ? 12 : 24,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: sidebarBg,
                      border: Border(top: BorderSide(color: borderColor)),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            settings.resetWebSettingsToDefaults();
                            widget.onSettingsChanged?.call();
                            setState(() {});
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: const Text(
                                  'Settings reset to default values.',
                                ),
                                backgroundColor: accentColor,
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                          icon: Icon(
                            Icons.restart_alt_rounded,
                            size: 16,
                            color: subtextColor,
                          ),
                          label: Text(
                            'Reset to Defaults',
                            style: TextStyle(
                              color: subtextColor,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accentColor,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 12,
                            ),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'Done & Apply',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSidebarItem(
    IconData icon,
    String title,
    _WebSettingsTab tab,
    bool isDark,
    Color accentColor,
    Color textColor,
    Color subtextColor,
    Color hoverColor,
  ) {
    final isSelected = _currentTab == tab;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: isSelected
            ? accentColor.withValues(alpha: isDark ? 0.18 : 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => setState(() => _currentTab = tab),
          borderRadius: BorderRadius.circular(10),
          hoverColor: hoverColor,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected
                    ? accentColor.withValues(alpha: 0.3)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: isSelected ? accentColor : subtextColor,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: isSelected
                          ? (isDark ? Colors.white : accentColor)
                          : textColor,
                    ),
                  ),
                ),
                if (isSelected)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: accentColor,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactTab(
    IconData icon,
    String title,
    _WebSettingsTab tab,
    bool isDark,
    Color accentColor,
    Color textColor,
    Color subtextColor,
  ) {
    final isSelected = _currentTab == tab;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        avatar: Icon(
          icon,
          size: 14,
          color: isSelected ? Colors.white : subtextColor,
        ),
        label: Text(title),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: isSelected ? Colors.white : textColor,
        ),
        selected: isSelected,
        selectedColor: accentColor,
        backgroundColor: Colors.transparent,
        showCheckmark: false,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        onSelected: (_) => setState(() => _currentTab = tab),
      ),
    );
  }

  Widget _buildCurrentTabContent({
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color textColor,
    required Color subtextColor,
    required Color accentColor,
  }) {
    switch (_currentTab) {
      case _WebSettingsTab.appearance:
        return _buildAppearanceSection(
          isDark,
          cardBg,
          borderColor,
          textColor,
          subtextColor,
          accentColor,
        );
      case _WebSettingsTab.gis:
        return _buildGisSection(
          isDark,
          cardBg,
          borderColor,
          textColor,
          subtextColor,
          accentColor,
        );
      case _WebSettingsTab.devTools:
        return _buildDevToolsSection(
          isDark,
          cardBg,
          borderColor,
          textColor,
          subtextColor,
          accentColor,
        );
      case _WebSettingsTab.system:
        return _buildSystemSection(
          isDark,
          cardBg,
          borderColor,
          textColor,
          subtextColor,
          accentColor,
        );
    }
  }

  // ── 1. APPEARANCE & THEME TAB ─────────────────────────────────────────────
  Widget _buildAppearanceSection(
    bool isDark,
    Color cardBg,
    Color borderColor,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderTitle(
          'Appearance & Visual Theme',
          'Choose how the RoadSense web console and map render on your monitor.',
        ),
        const SizedBox(height: 20),

        _buildSubhead('THEME MODE'),
        const SizedBox(height: 10),

        // Visual Theme Mode Selector Cards
        Row(
          children: [
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.brightness_auto_rounded,
                title: 'System Auto',
                subtitle: 'Match OS preference',
                isSelected:
                    settings.themeModeNotifier.value == ThemeMode.system,
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  settings.themeModeNotifier.value = ThemeMode.system;
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.dark_mode_rounded,
                title: 'Midnight Dark',
                subtitle: 'Deep obsidian theme',
                isSelected: settings.themeModeNotifier.value == ThemeMode.dark,
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  settings.toggleTheme(true);
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.light_mode_rounded,
                title: 'Daylight Light',
                subtitle: 'Crisp slate white',
                isSelected: settings.themeModeNotifier.value == ThemeMode.light,
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  settings.toggleTheme(false);
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Icon(Icons.contrast_rounded, size: 22, color: accentColor),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'High-Contrast Black & White Mode',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    Text(
                      'Monochrome high-contrast display for sunlight glare & accessibility',
                      style: TextStyle(fontSize: 12, color: subtextColor),
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: settings.highContrastMonochromeNotifier,
                builder: (context, isBw, _) {
                  return Switch(
                    value: isBw,
                    activeTrackColor: accentColor,
                    onChanged: (val) {
                      settings.toggleHighContrastMonochrome(val);
                      widget.onSettingsChanged?.call();
                    },
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 26),
        ValueListenableBuilder<bool>(
          valueListenable: DataSaver.instance,
          builder: (context, enabled, _) => Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: enabled,
              onChanged: DataSaver.instance.setEnabled,
              secondary: Icon(Icons.data_saver_on_rounded, color: accentColor),
              title: const Text('Data Saver'),
              subtitle: const Text(
                'Load fewer map tiles and use one place search service while typing.',
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildSubhead('GIS CARTOGRAPHY STYLE'),
        const SizedBox(height: 10),

        // Visual Map Style Selector Cards
        Row(
          children: [
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.layers_rounded,
                title: 'Dark Canvas',
                subtitle: 'High contrast vector tiles',
                isSelected: settings.webMapStyle == 'Dark Canvas',
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  setState(() => settings.webMapStyle = 'Dark Canvas');
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.map_rounded,
                title: 'Google Maps',
                subtitle: 'Standard roadmap tiles',
                isSelected: settings.webMapStyle == 'Google Maps',
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  setState(() => settings.webMapStyle = 'Google Maps');
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSelectableCard(
                icon: Icons.satellite_alt_rounded,
                title: 'Satellite',
                subtitle: 'High-res aerial imagery',
                isSelected: settings.webMapStyle == 'Satellite',
                isDark: isDark,
                accentColor: accentColor,
                borderColor: borderColor,
                cardBg: cardBg,
                textColor: textColor,
                subtextColor: subtextColor,
                onTap: () {
                  setState(() => settings.webMapStyle = 'Satellite');
                  widget.onSettingsChanged?.call();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── 2. GIS & CARTOGRAPHY TAB ──────────────────────────────────────────────
  Widget _buildGisSection(
    bool isDark,
    Color cardBg,
    Color borderColor,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderTitle(
          'GIS & Map Display',
          'Configure map hazard overlays and surveyor markers.',
        ),
        const SizedBox(height: 20),

        ValueListenableBuilder<bool>(
          valueListenable: settings.showPotholesNotifier,
          builder: (context, showPotholes, _) {
            return _buildToggleCard(
              icon: Icons.warning_amber_rounded,
              iconColor: const Color(0xFFEF4444),
              title: 'Hazard Pins Overlay',
              description:
                  'Display detected pothole markers and surveyor inspection points on the active map.',
              value: showPotholes,
              onChanged: (val) {
                settings.toggleShowPotholes(val);
                widget.onSettingsChanged?.call();
              },
              isDark: isDark,
              cardBg: cardBg,
              borderColor: borderColor,
              textColor: textColor,
              subtextColor: subtextColor,
              accentColor: accentColor,
            );
          },
        ),
      ],
    );
  }

  // ── 3. DEVELOPER TOOLS TAB ────────────────────────────────────────────────
  Widget _buildDevToolsSection(
    bool isDark,
    Color cardBg,
    Color borderColor,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderTitle(
          'Developer & Testing Tools',
          'Simulate field inspections, place custom test hazards, and adjust GPS coordinates.',
        ),
        const SizedBox(height: 20),

        // 1. Open custom marker editor Card with Action Button
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.add_location_alt_rounded,
                      color: Color(0xFF10B981),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Open custom marker editor',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Choose all four classes and coordinates. Saved only on this device/browser.',
                          style: TextStyle(fontSize: 11.5, color: subtextColor),
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: settings.manualPotholePlacementNotifier,
                    builder: (context, enabled, _) {
                      return Switch(
                        value: enabled,
                        activeTrackColor: const Color(0xFF10B981),
                        onChanged: (val) {
                          settings.toggleManualPotholePlacement(val);
                          widget.onSettingsChanged?.call();
                        },
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: borderColor.withValues(alpha: 0.6), height: 1),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Open the local editor or drop a pin directly on the map:',
                      style: TextStyle(fontSize: 11.5, color: subtextColor),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.showMapPinPicker)
                        OutlinedButton.icon(
                          onPressed: () {
                            settings.toggleDevMockMode(true);
                            settings.requestManualPinPicker();
                            widget.onSettingsChanged?.call();
                            Navigator.of(context).pop();
                            widget.onPlacePinOnMap?.call();
                          },
                          icon: const Icon(
                            Icons.add_location_alt_rounded,
                            size: 16,
                          ),
                          label: const Text(
                            'Pin on map',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF10B981),
                            side: const BorderSide(color: Color(0xFF10B981)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ElevatedButton.icon(
                        onPressed: () {
                          settings.toggleManualPotholePlacement(true);
                          widget.onSettingsChanged?.call();
                          Navigator.of(context).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Custom markers are saved locally. No report is submitted.',
                              ),
                              backgroundColor: Color(0xFF10B981),
                              duration: Duration(seconds: 4),
                            ),
                          );
                        },
                        icon: const Icon(
                          Icons.touch_app_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        label: const Text(
                          'Open editor',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 2. Manual / Simulated GPS Location with Action Button
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.my_location_rounded,
                      color: Color(0xFF6366F1),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Manual GPS Location (Draggable Pin)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Override live GPS and drag current position pin for route testing.',
                          style: TextStyle(fontSize: 11.5, color: subtextColor),
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: settings.devEditLocationNotifier,
                    builder: (context, enabled, _) {
                      return Switch(
                        value: enabled,
                        activeTrackColor: const Color(0xFF6366F1),
                        onChanged: (val) {
                          settings.toggleDevEditLocation(val);
                          widget.onSettingsChanged?.call();
                        },
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: borderColor.withValues(alpha: 0.6), height: 1),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Reposition your simulated vehicle / surveyor GPS:',
                      style: TextStyle(fontSize: 11.5, color: subtextColor),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: () {
                      settings.toggleDevEditLocation(true);
                      widget.onSettingsChanged?.call();
                      Navigator.of(context).pop();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'GPS Location Editing active. Drag your location marker on the map.',
                          ),
                          backgroundColor: Color(0xFF6366F1),
                          duration: Duration(seconds: 4),
                        ),
                      );
                    },
                    icon: const Icon(
                      Icons.edit_location_alt_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                    label: const Text(
                      'Edit GPS Location',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6366F1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Developer controls are explicit; there is no built-in sample layer.
        const SizedBox(height: 16),

        // 3. Master Mock Mode Switch
        ValueListenableBuilder<bool>(
          valueListenable: settings.devMockModeNotifier,
          builder: (context, mockMode, _) {
            return _buildToggleCard(
              icon: Icons.biotech_rounded,
              iconColor: const Color(0xFFEC4899),
              title: 'Developer options',
              description:
                  'Show the Custom markers map button. Add or edit any of the four classes locally; nothing is submitted.',
              value: mockMode,
              onChanged: (val) {
                settings.toggleDevMockMode(val);
                widget.onSettingsChanged?.call();
              },
              isDark: isDark,
              cardBg: cardBg,
              borderColor: borderColor,
              textColor: textColor,
              subtextColor: subtextColor,
              accentColor: accentColor,
            );
          },
        ),
      ],
    );
  }

  // ── 4. SYSTEM INFO & ABOUT TAB ────────────────────────────────────────────
  Widget _buildSystemSection(
    bool isDark,
    Color cardBg,
    Color borderColor,
    Color textColor,
    Color subtextColor,
    Color accentColor,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderTitle(
          'System & Diagnostics',
          'Platform telemetry and service connectivity.',
        ),
        const SizedBox(height: 20),

        Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            children: [
              _buildDiagnosticRow(
                Icons.layers_rounded,
                'Platform Core',
                'RoadSense AI Web Console v2.4.0 (Enterprise)',
                const Color(0xFF0284C7),
                textColor,
                subtextColor,
                borderColor,
              ),
              _buildDiagnosticRow(
                Icons.cloud_done_rounded,
                'Database Backend',
                'Google Cloud Firestore Real-Time (Connected)',
                const Color(0xFF10B981),
                textColor,
                subtextColor,
                borderColor,
              ),
              _buildDiagnosticRow(
                Icons.map_rounded,
                'Cartography Engine',
                'Geoapify & OpenStreetMap Vector Engine',
                const Color(0xFF10B981),
                textColor,
                subtextColor,
                borderColor,
              ),
              _buildDiagnosticRow(
                Icons.alt_route_rounded,
                'Avoidance Routing',
                'OpenRouteService Safety Dispatch (Active)',
                const Color(0xFF10B981),
                textColor,
                subtextColor,
                borderColor,
                isLast: true,
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.verified_rounded,
                color: Color(0xFF10B981),
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Enterprise Security & Privacy Enforced',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),
                    Text(
                      'All geospatial coordinates and surveyor reports are encrypted in transit via TLS 1.3.',
                      style: TextStyle(fontSize: 11.5, color: subtextColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── REUSABLE HELPER BUILDERS ──────────────────────────────────────────────
  Widget _buildHeaderTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
        ),
      ],
    );
  }

  Widget _buildSubhead(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w800,
        color: Color(0xFF94A3B8),
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _buildSelectableCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isSelected,
    required bool isDark,
    required Color accentColor,
    required Color borderColor,
    required Color cardBg,
    required Color textColor,
    required Color subtextColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected
          ? accentColor.withValues(alpha: isDark ? 0.18 : 0.08)
          : cardBg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? accentColor : borderColor,
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(
                    icon,
                    size: 22,
                    color: isSelected ? accentColor : subtextColor,
                  ),
                  if (isSelected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 16,
                      color: accentColor,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: isSelected
                      ? (isDark ? Colors.white : accentColor)
                      : textColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11,
                  color: subtextColor,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToggleCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color textColor,
    required Color subtextColor,
    required Color accentColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: subtextColor,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            value: value,
            activeTrackColor: accentColor,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildDiagnosticRow(
    IconData icon,
    String label,
    String status,
    Color statusColor,
    Color textColor,
    Color subtextColor,
    Color borderColor, {
    bool isLast = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        border: isLast ? null : Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: subtextColor),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
          const Spacer(),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            status,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: subtextColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// ─────────────────────────────────────────────────────────────────────────────
/// MOBILE PLATFORM SETTINGS SHEET
/// Tailored for Drivers, Road Inspectors & Mobile Navigation
/// ─────────────────────────────────────────────────────────────────────────────
class MobileSettingsSheet extends StatefulWidget {
  final VoidCallback? onSettingsChanged;
  final VoidCallback? onReplayTour;
  final VoidCallback? onPlacePinOnMap;

  const MobileSettingsSheet({
    super.key,
    this.onSettingsChanged,
    this.onReplayTour,
    this.onPlacePinOnMap,
  });

  @override
  State<MobileSettingsSheet> createState() => _MobileSettingsSheetState();
}

class _MobileSettingsSheetState extends State<MobileSettingsSheet> {
  final settings = AppSettings.instance;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: settings.themeModeNotifier,
      builder: (context, currentThemeMode, _) {
        final isDark = currentThemeMode == ThemeMode.system
            ? (MediaQuery.platformBrightnessOf(context) == Brightness.dark)
            : (currentThemeMode == ThemeMode.dark);
        final bgColor = AppDesign.bg(isDark);
        final cardColor = AppDesign.surface(isDark);
        final textColor = AppDesign.textPrimary(isDark);
        final subtextColor = AppDesign.textSecondary(isDark);
        final borderColor = AppDesign.border(isDark);
        final accentColor = AppDesign.accent(isDark);

        return SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                // Drag Handle
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: subtextColor.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Title
                Row(
                  children: [
                    const RoadSenseLogo(size: 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'RoadSense Settings',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                            ),
                          ),
                          Text(
                            'Appearance & Map Layers',
                            style: TextStyle(fontSize: 12, color: subtextColor),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      tooltip: 'Close settings',
                      icon: Icon(
                        Icons.close_rounded,
                        color: subtextColor,
                        size: 22,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(color: borderColor, height: 1),
                const SizedBox(height: 14),

                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // SECTION 1: THEME & DISPLAY
                        _buildSectionHeader(
                          'APPEARANCE & DISPLAY',
                          Icons.dark_mode_rounded,
                          accentColor,
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isDark
                                        ? Icons.dark_mode_rounded
                                        : Icons.light_mode_rounded,
                                    color: isDark
                                        ? AppDesign.accent(isDark)
                                        : AppDesign.warning,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Theme Mode',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),
                                        Text(
                                          isDark
                                              ? 'Dark Theme (Midnight mode)'
                                              : 'Light Theme (Daylight mode)',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subtextColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: isDark,
                                    activeTrackColor: accentColor,
                                    onChanged: (val) {
                                      settings.toggleTheme(val);
                                    },
                                  ),
                                ],
                              ),
                              Divider(color: borderColor, height: 20),
                              Row(
                                children: [
                                  Icon(
                                    Icons.contrast_rounded,
                                    color: accentColor,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'High-Contrast Black & White',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),
                                        Text(
                                          'Monochrome display for sunlight visibility & anti-glare',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subtextColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ValueListenableBuilder<bool>(
                                    valueListenable:
                                        settings.highContrastMonochromeNotifier,
                                    builder: (context, isBw, _) {
                                      return Switch(
                                        value: isBw,
                                        activeTrackColor: accentColor,
                                        onChanged: (val) {
                                          settings.toggleHighContrastMonochrome(
                                            val,
                                          );
                                          widget.onSettingsChanged?.call();
                                        },
                                      );
                                    },
                                  ),
                                ],
                              ),
                              Divider(color: borderColor, height: 20),
                              ValueListenableBuilder<bool>(
                                valueListenable: DataSaver.instance,
                                builder: (context, enabled, _) => Material(
                                  type: MaterialType.transparency,
                                  child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: enabled,
                                  onChanged: DataSaver.instance.setEnabled,
                                  secondary: Icon(Icons.data_saver_on_rounded, color: accentColor),
                                  title: const Text('Data Saver', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                                  subtitle: Text('Compress uploads, load fewer map tiles and retry queued reports less often.',
                                    style: TextStyle(fontSize: 12, color: subtextColor)),
                                  ),
                                ),
                              ),
                              Divider(color: borderColor, height: 20),
                              ValueListenableBuilder<bool>(
                                valueListenable: PotholeNotifier.instance.approvalAlerts,
                                builder: (context, enabled, _) => Material(
                                  type: MaterialType.transparency,
                                  child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: enabled,
                                    onChanged: (value) async {
                                      final granted = await PotholeNotifier.instance.setApprovalAlerts(value);
                                      if (!granted && context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Allow notifications in your phone settings. In-app alerts stay on.')),
                                        );
                                      }
                                    },
                                    secondary: Icon(Icons.notifications_outlined, color: accentColor),
                                    title: const Text('Approval notifications', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                                    subtitle: Text('Also notify this phone when reports are approved while the app is in the background.',
                                      style: TextStyle(fontSize: 12, color: subtextColor)),
                                  ),
                                ),
                              ),
                              Divider(color: borderColor, height: 20),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.warning_amber_rounded,
                                    color: Color(0xFFEF4444),
                                    size: 22,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Road Defect Markers Layer',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),
                                        Text(
                                          'Show or hide reported defect pins on map view',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subtextColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ValueListenableBuilder<bool>(
                                    valueListenable:
                                        settings.showPotholesNotifier,
                                    builder: (context, showPotholes, _) {
                                      return Switch(
                                        value: showPotholes,
                                        activeTrackColor: accentColor,
                                        onChanged: (val) {
                                          settings.toggleShowPotholes(val);
                                          widget.onSettingsChanged?.call();
                                        },
                                      );
                                    },
                                  ),
                                ],
                              ),
                              Divider(color: borderColor, height: 20),
                              ValueListenableBuilder<double>(
                                valueListenable: settings
                                    .mobileProximityDistanceMetersNotifier,
                                builder: (context, proximityMeters, _) {
                                  return Row(
                                    children: [
                                      Icon(
                                        Icons.radar_rounded,
                                        color: accentColor,
                                        size: 22,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Pothole proximity alert',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: textColor,
                                              ),
                                            ),
                                            Text(
                                              'Alert distance radius around nearby potholes',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: subtextColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Wrap(
                                        spacing: 6,
                                        children: [
                                          for (final meters in const [
                                            20.0,
                                            50.0,
                                          ])
                                            ChoiceChip(
                                              label: Text('${meters.round()} m'),
                                              selected:
                                                  (proximityMeters - meters)
                                                      .abs() <
                                                  5.0,
                                              selectedColor: accentColor
                                                  .withValues(alpha: 0.18),
                                              labelStyle: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color:
                                                    (proximityMeters - meters)
                                                            .abs() <
                                                        5.0
                                                    ? accentColor
                                                    : subtextColor,
                                              ),
                                              onSelected: (_) {
                                                settings
                                                        .mobileProximityDistanceMeters =
                                                    meters;
                                                widget.onSettingsChanged
                                                    ?.call();
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                              Divider(color: borderColor, height: 20),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        // SECTION 2: DEVELOPER & SIMULATION TOOLS
                        _buildSectionHeader(
                          'DEVELOPER & SIMULATION TOOLS',
                          Icons.science_rounded,
                          accentColor,
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: accentColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      Icons.developer_mode_rounded,
                                      color: accentColor,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Developer options',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: textColor,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Show the Custom markers map button for local class and coordinate editing. Turn off to hide test markers.',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: subtextColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ValueListenableBuilder<bool>(
                                    valueListenable:
                                        settings.devMockModeNotifier,
                                    builder: (context, isDevMock, _) {
                                      return Switch(
                                        value: isDevMock,
                                        activeTrackColor: accentColor,
                                        onChanged: (val) {
                                          settings.toggleDevMockMode(val);
                                          widget.onSettingsChanged?.call();
                                        },
                                      );
                                    },
                                  ),
                                ],
                              ),
                              Divider(color: borderColor, height: 20),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Choose a spot on the map with a pin, then pick a defect class locally:',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: subtextColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  ElevatedButton.icon(
                                    onPressed: () {
                                      settings.toggleDevMockMode(true);
                                      settings.requestManualPinPicker();
                                      widget.onSettingsChanged?.call();
                                      Navigator.of(context).pop();
                                      widget.onPlacePinOnMap?.call();
                                    },
                                    icon: const Icon(
                                      Icons.add_location_alt_rounded,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                    label: const Text(
                                      'Pin on map',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: accentColor,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Divider(color: borderColor, height: 20),
                              ValueListenableBuilder<double>(
                                valueListenable:
                                    settings.simulatedDriveSpeedKmhNotifier,
                                builder: (context, simSpeedKmh, _) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.speed_rounded,
                                            color: accentColor,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              'Simulated drive speed',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: textColor,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: accentColor.withValues(
                                                alpha: 0.14,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              '${simSpeedKmh.round()} km/h',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: accentColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      Slider(
                                        value: simSpeedKmh.clamp(10.0, 150.0),
                                        min: 10,
                                        max: 150,
                                        divisions: 28,
                                        activeColor: accentColor,
                                        label: '${simSpeedKmh.round()} km/h',
                                        onChanged: (val) {
                                          settings.setSimulatedDriveSpeedKmh(
                                            val,
                                          );
                                        },
                                      ),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          for (final preset in const [
                                            20.0,
                                            40.0,
                                            60.0,
                                            100.0,
                                          ])
                                            ChoiceChip(
                                              label: Text(
                                                '${preset.round()} km/h',
                                              ),
                                              selected:
                                                  (simSpeedKmh - preset).abs() <
                                                  2.5,
                                              selectedColor: accentColor
                                                  .withValues(alpha: 0.18),
                                              labelStyle: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color:
                                                    (simSpeedKmh - preset)
                                                            .abs() <
                                                        2.5
                                                    ? accentColor
                                                    : subtextColor,
                                              ),
                                              onSelected: (_) {
                                                settings
                                                    .setSimulatedDriveSpeedKmh(
                                                      preset,
                                                    );
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        // SECTION 3: HELP & APP TOUR
                        _buildSectionHeader(
                          'HELP & APP TOUR',
                          Icons.help_outline_rounded,
                          accentColor,
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () {
                                  Navigator.of(context).pop();
                                  if (widget.onReplayTour != null) {
                                    widget.onReplayTour!.call();
                                  } else {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (ctx) => OnboardingScreen(
                                          isReviewMode: true,
                                          onComplete: () =>
                                              Navigator.of(ctx).pop(),
                                        ),
                                      ),
                                    );
                                  }
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 56,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: accentColor.withValues(
                                              alpha: 0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.explore_rounded,
                                            color: accentColor,
                                            size: 22,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Help & app tour',
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: textColor,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Replay or reset interactive spotlight guides for all app pages',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: subtextColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          color: subtextColor,
                                          size: 14,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Divider(color: borderColor, height: 8),
                              InkWell(
                                onTap: () {
                                  Navigator.of(context).pop();
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (ctx) => OnboardingScreen(
                                        isReviewMode: true,
                                        onComplete: () =>
                                            Navigator.of(ctx).pop(),
                                      ),
                                    ),
                                  );
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 52,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: AppDesign.success.withValues(
                                              alpha: 0.15,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.menu_book_rounded,
                                            color: AppDesign.success,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Road Defect Guide',
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: textColor,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Review road defect classes (pothole, alligator, longitudinal & transverse cracks)',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: subtextColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          color: subtextColor,
                                          size: 14,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: AppDesign.primaryButtonStyle(isDark: isDark),
                    child: const Text(
                      'Done',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader(String title, IconData icon, Color accentColor) {
    return Row(
      children: [
        Icon(icon, size: 15, color: accentColor),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.7,
            color: accentColor,
          ),
        ),
      ],
    );
  }
}
