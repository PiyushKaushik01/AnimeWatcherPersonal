import 'dart:ui' as ui;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/profile_store.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';
import '../widgets/profile_avatar.dart';
import 'mobile_ui.dart';
import 'sheets/mobile_profile_sheet.dart';

const _mainRoots = <String>{
  '/',
  '/browse',
  '/my-list',
  '/history',
  '/manga',
  '/party',
};

/// True while the route uses the full window/device without app chrome.
bool _isImmersiveLocation(String location) =>
    location.startsWith('/player') || location.startsWith('/party/room');

/// The mobile adaptive shell:
///  * compact widths get the five-destination frosted bottom bar on root tabs;
///  * 600dp+ widths get a slim translucent navigation rail with the extra
///    History destination and account / appearance / settings controls.
class MobileShell extends StatelessWidget {
  const MobileShell({
    required this.child,
    required this.location,
    required this.router,
    super.key,
  });

  final Widget child;
  final String location;
  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final useRail = MobileUi.useRail(width);
    final immersive = _isImmersiveLocation(location);
    final showRail = useRail && !immersive;
    final showBottom = !useRail && !immersive && _mainRoots.contains(location);

    if (immersive) {
      return ColoredBox(color: Colors.black, child: child);
    }

    return Scaffold(
      backgroundColor: p.background,
      extendBody: true,
      body: Row(
        children: [
          if (showRail) _MobileNavRail(location: location, router: router),
          Expanded(child: child),
        ],
      ),
      bottomNavigationBar: showBottom
          ? _MobileBottomBar(location: location, router: router)
          : null,
    );
  }
}

class _NavDestination {
  const _NavDestination(this.route, this.label, this.icon, this.activeIcon);

  final String route;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

const _railDestinations = <_NavDestination>[
  _NavDestination('/', 'Home', Icons.home_outlined, Icons.home_rounded),
  _NavDestination(
    '/browse',
    'Discover',
    Icons.search_rounded,
    Icons.search_rounded,
  ),
  _NavDestination(
    '/my-list',
    'My List',
    Icons.format_list_bulleted_rounded,
    Icons.format_list_bulleted_rounded,
  ),
  _NavDestination(
    '/history',
    'History',
    Icons.history_rounded,
    Icons.history_rounded,
  ),
  _NavDestination(
    '/manga',
    'Manga',
    Icons.menu_book_outlined,
    Icons.menu_book_rounded,
  ),
  _NavDestination(
    '/party',
    'Watch Party',
    Icons.groups_2_outlined,
    Icons.groups_2_rounded,
  ),
];

const _bottomDestinations = <_NavDestination>[
  _NavDestination('/', 'Home', Icons.home_outlined, Icons.home_rounded),
  _NavDestination(
    '/browse',
    'Discover',
    Icons.search_rounded,
    Icons.search_rounded,
  ),
  _NavDestination(
    '/my-list',
    'My List',
    Icons.format_list_bulleted_rounded,
    Icons.format_list_bulleted_rounded,
  ),
  _NavDestination(
    '/manga',
    'Manga',
    Icons.menu_book_outlined,
    Icons.menu_book_rounded,
  ),
  _NavDestination(
    '/party',
    'Watch Party',
    Icons.groups_2_outlined,
    Icons.groups_2_rounded,
  ),
];

bool _matches(String location, String route) {
  if (route == '/') return location == '/';
  return location == route || location.startsWith('$route/');
}

class _MobileBottomBar extends StatelessWidget {
  const _MobileBottomBar({required this.location, required this.router});

  final String location;
  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: EdgeInsets.only(top: 5, bottom: bottom),
          decoration: BoxDecoration(
            color: dark
                ? const Color(0xC70A0A0C)
                : p.glass.withValues(alpha: 0.88),
            border: Border(top: BorderSide(color: p.glassBorder)),
          ),
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                for (final destination in _bottomDestinations)
                  Expanded(
                    child: _BottomItem(
                      destination: destination,
                      selected: _matches(location, destination.route),
                      onTap: () => _goTab(router, destination.route),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tabs replace the current shell child; pushing the destination would pile
/// duplicate roots on top of each other.
void _goTab(GoRouter router, String route) {
  if (router.routerDelegate.currentConfiguration.uri.path == route) return;
  router.go(route);
}

class _BottomItem extends StatelessWidget {
  const _BottomItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final color = selected ? p.accent : p.textMuted;
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: SizedBox(
          height: 64,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: selected
                    ? p.accent.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(17),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? destination.activeIcon : destination.icon,
                    size: 23,
                    color: color,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    destination.label,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    style: TextStyle(
                      color: color,
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      letterSpacing: -0.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileNavRail extends StatelessWidget {
  const _MobileNavRail({required this.location, required this.router});

  final String location;
  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final mq = MediaQuery.of(context);
    final store = ProfileStore.instance;
    return SizedBox(
      width: 88,
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            decoration: BoxDecoration(
              color: p.glass.withValues(alpha: 0.78),
              border: Border(right: BorderSide(color: p.glassBorder)),
            ),
            padding: EdgeInsets.only(
              top: mq.padding.top + 10,
              bottom: mq.padding.bottom + 10,
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 50,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _goTab(router, '/'),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Image.asset(
                          'assets/kitsune-logo.png',
                          width: 34,
                          height: 34,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: Column(
                      children: [
                        for (final destination in _railDestinations)
                          _RailItem(
                            destination: destination,
                            selected: _matches(location, destination.route),
                            onTap: () => _goTab(router, destination.route),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Divider(color: p.border, indent: 18, endIndent: 18, height: 12),
                ListenableBuilder(
                  listenable: store,
                  builder: (context, _) {
                    final profile = store.active;
                    return Tooltip(
                      message: profile == null ? 'Log in' : profile.name,
                      child: InkWell(
                        onTap: () => showMobileProfileSheet(context),
                        customBorder: const CircleBorder(),
                        child: SizedBox(
                          width: 56,
                          height: 54,
                          child: Center(
                            child: ProfileAvatar(
                              profile: profile,
                              size: 36,
                              palette: p,
                              selected: profile != null,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                _RailAction(
                  icon: Theme.of(context).brightness == Brightness.dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  label: 'Theme',
                  onTap: () => context.read<AppPreferences>().toggleTheme(),
                ),
                _RailAction(
                  icon: Icons.settings_outlined,
                  label: 'Settings',
                  selected: _matches(location, '/settings'),
                  onTap: () => router.go('/settings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final color = selected ? p.accent : p.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? p.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(15),
          child: SizedBox(
            height: 60,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? destination.activeIcon : destination.icon,
                  size: 22,
                  color: color,
                ),
                const SizedBox(height: 4),
                Text(
                  destination.label,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: color,
                    fontSize: 9.8,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailAction extends StatelessWidget {
  const _RailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final color = selected ? p.text : p.textMuted;
    return SizedBox(
      width: 64,
      height: 48,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 9.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
