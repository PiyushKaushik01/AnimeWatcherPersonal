import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'dart:ui' as ui;

import '../mobile/mobile_ui.dart';
import '../state/app_preferences.dart';
import '../state/fullscreen_state.dart';
import '../theme/app_theme.dart';
import 'ambient_background.dart';
import 'app_splash.dart';
import 'profile_menu.dart';

class AppShell extends StatelessWidget {
  const AppShell({
    required this.child,
    required this.router,
    required this.bootReady,
    super.key,
  });

  final Widget child;
  final GoRouter router;
  final bool bootReady;

  @override
  Widget build(BuildContext context) {
    // Mobile presentation is rendered by the router's MobileShell (bottom bar
    // or tablet rail) so this desktop chrome — sidebar, ambient background and
    // splash — never appears on phones, tablets or the Mobile Preview frame.
    if (MobileUi.enabled) return child;
    final compact = context.watch<AppPreferences>().compactSidebar;

    return ValueListenableBuilder<bool>(
      valueListenable: appFullscreen,
      builder: (context, fullscreen, _) {
        // Native fullscreen gives the video the whole window; the sidebar,
        // ambient background and splash all step out of the way.
        if (fullscreen) {
          return Scaffold(body: child);
        }

        return Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final compactForWidth = compact || constraints.maxWidth < 900;
              final sidebarWidth = compactForWidth ? 82.0 : 244.0;

              return Stack(
                children: [
                  const AmbientBackground(),
                  Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 360),
                        curve: const Cubic(0.2, 0.75, 0.25, 1),
                        width: sidebarWidth,
                      ),
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 350),
                          curve: const Cubic(0.2, 0.75, 0.25, 1),
                          color: Colors.transparent,
                          child: child,
                        ),
                      ),
                    ],
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: AppSidebar(compact: compactForWidth, router: router),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: bootReady,
                      child: AnimatedOpacity(
                        opacity: bootReady ? 0 : 1,
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOut,
                        child: const AppSplash(),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class AppSidebar extends StatefulWidget {
  const AppSidebar({required this.compact, required this.router, super.key});

  final bool compact;
  final GoRouter router;

  @override
  State<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends State<AppSidebar> {
  bool _hovered = false;
  Timer? _leaveTimer;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRouteChanged);
  }

  @override
  void didUpdateWidget(covariant AppSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router != widget.router) {
      oldWidget.router.routerDelegate.removeListener(_onRouteChanged);
      widget.router.routerDelegate.addListener(_onRouteChanged);
    }
    if (!widget.compact) {
      _hovered = false;
    }
  }

  void _onRouteChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    _leaveTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final path = widget.router.routerDelegate.currentConfiguration.uri.path;
    final expanded = !widget.compact || _hovered;

    return MouseRegion(
      onEnter: (_) {
        _leaveTimer?.cancel();
        if (widget.compact) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (!widget.compact) return;
        _leaveTimer?.cancel();
        _leaveTimer = Timer(const Duration(milliseconds: 160), () {
          if (mounted) setState(() => _hovered = false);
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        curve: const Cubic(0.2, 0.75, 0.25, 1),
        width: expanded ? 244 : 82,
        decoration: BoxDecoration(
          color: palette.glass,
          border: Border(right: BorderSide(color: palette.glassBorder)),
          boxShadow: widget.compact && expanded
              ? const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 38,
                    offset: Offset(14, 0),
                  ),
                ]
              : null,
        ),
        child: ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 25, sigmaY: 25),
            child: _buildSidebar(context, expanded, path, palette),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebar(
    BuildContext context,
    bool expanded,
    String path,
    AnimePalette palette,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(15, 30, 15, 17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 45,
            child: _Brand(expanded: expanded, palette: palette),
          ),
          const SizedBox(height: 39),
          if (expanded)
            Padding(
              padding: const EdgeInsets.only(left: 9, bottom: 13),
              child: Text(
                'LIBRARY',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.8,
                ),
              ),
            ),
          _navItem(
            context,
            '/',
            'Home',
            Icons.home_outlined,
            path == '/',
            expanded,
            palette,
          ),
          _navItem(
            context,
            '/browse',
            'Discover',
            Icons.search,
            path == '/browse',
            expanded,
            palette,
          ),
          _navItem(
            context,
            '/my-list',
            'My List',
            Icons.format_list_bulleted,
            path == '/my-list',
            expanded,
            palette,
          ),
          _navItem(
            context,
            '/manga',
            'Manga',
            Icons.menu_book_outlined,
            path == '/manga',
            expanded,
            palette,
          ),
          _navItem(
            context,
            '/history',
            'History',
            Icons.history,
            path == '/history',
            expanded,
            palette,
          ),
          _navItem(
            context,
            '/party',
            'Watch party',
            Icons.groups_outlined,
            path == '/party' || path.startsWith('/party/'),
            expanded,
            palette,
          ),
          const Spacer(),
          Divider(color: palette.border, height: 16),
          _action(
            context,
            icon: Icons.compare_arrows_rounded,
            label: 'Compact sidebar',
            expanded: expanded,
            onTap: () => context.read<AppPreferences>().toggleCompactSidebar(),
            palette: palette,
          ),
          _action(
            context,
            icon: Theme.of(context).brightness == Brightness.dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            label: 'Appearance',
            expanded: expanded,
            selected: true,
            onTap: () => context.read<AppPreferences>().toggleTheme(),
            palette: palette,
          ),
          const SizedBox(height: 5),
          ProfileMenuButton(
            expanded: expanded,
            palette: palette,
            router: widget.router,
          ),
          const SizedBox(height: 5),
          _action(
            context,
            icon: Icons.settings_outlined,
            label: 'Settings',
            expanded: expanded,
            selected: path == '/settings',
            onTap: () => widget.router.go('/settings'),
            palette: palette,
          ),
        ],
      ),
    );
  }

  Widget _navItem(
    BuildContext context,
    String route,
    String label,
    IconData icon,
    bool active,
    bool expanded,
    AnimePalette palette,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: _SidebarHover(
      child: Material(
        color: active
            ? palette.text.withValues(alpha: 0.085)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: () => widget.router.go(route),
          borderRadius: BorderRadius.circular(9),
          hoverColor: palette.text.withValues(alpha: 0.055),
          child: SizedBox(
            height: 43,
            child: Stack(
              children: [
                if (active)
                  Positioned(
                    left: 0,
                    top: 10,
                    bottom: 10,
                    child: Container(
                      width: 2,
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(3),
                        boxShadow: [
                          BoxShadow(
                            color: palette.accent.withValues(alpha: 0.45),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: expanded ? 10 : 0),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final showLabel = expanded && constraints.maxWidth >= 118;
                      return Row(
                        mainAxisAlignment: showLabel
                            ? MainAxisAlignment.start
                            : MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 20,
                            height: 43,
                            child: Center(
                              child: Icon(
                                icon,
                                size: 20,
                                color: active
                                    ? palette.text
                                    : palette.textSecondary,
                              ),
                            ),
                          ),
                          if (showLabel) ...[
                            const SizedBox(width: 13),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: TextStyle(
                                  color: active
                                      ? palette.text
                                      : palette.textSecondary,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _action(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool expanded,
    required VoidCallback onTap,
    required AnimePalette palette,
    bool selected = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Material(
      color: selected
          ? palette.text.withValues(alpha: 0.055)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          height: 39,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: expanded ? 10 : 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showLabel = expanded && constraints.maxWidth >= 118;
                return Row(
                  mainAxisAlignment: showLabel
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: selected ? palette.text : palette.textSecondary,
                    ),
                    if (showLabel) ...[
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: TextStyle(
                            color: selected
                                ? palette.text
                                : palette.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class _Brand extends StatefulWidget {
  const _Brand({required this.expanded, required this.palette});

  final bool expanded;
  final AnimePalette palette;

  @override
  State<_Brand> createState() => _BrandState();
}

class _BrandState extends State<_Brand> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      onTap: () => context.go('/'),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: const Cubic(0.2, 0.75, 0.25, 1),
                transform: Matrix4.identity()
                  ..rotateZ(_hovered ? -0.157 : 0)
                  ..scaleByDouble(
                    _hovered ? 1.1 : 1.0,
                    _hovered ? 1.1 : 1.0,
                    _hovered ? 1.1 : 1.0,
                    1.0,
                  ),
                child: Image.asset(
                  'assets/kitsune-logo.png',
                  width: 38,
                  height: 38,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
          ),
          if (widget.expanded)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: 13),
                child: Text(
                  'ANIME',
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: TextStyle(
                    color: widget.palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _SidebarHover extends StatefulWidget {
  const _SidebarHover({required this.child});

  final Widget child;

  @override
  State<_SidebarHover> createState() => _SidebarHoverState();
}

class _SidebarHoverState extends State<_SidebarHover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedSlide(
      offset: _hovered ? const Offset(0.01, 0) : Offset.zero,
      duration: const Duration(milliseconds: 260),
      curve: const Cubic(0.2, 0.75, 0.25, 1),
      child: widget.child,
    ),
  );
}
