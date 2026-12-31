import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/uu_svg_icon.dart';

enum UuMenuEntryType { item, header, divider }

class UuMenuEntry<T> {
  final UuMenuEntryType type;
  final T? value;
  final String label;
  final IconData? icon;
  final String? svgIcon;
  final Color? iconColor;
  final Color? textColor;
  final bool selected;
  final bool enabled;

  const UuMenuEntry.item({
    required this.value,
    required this.label,
    this.icon,
    this.svgIcon,
    this.iconColor,
    this.textColor,
    this.selected = false,
    this.enabled = true,
  }) : type = UuMenuEntryType.item;

  const UuMenuEntry.header({
    required this.label,
    this.icon,
    this.svgIcon,
    this.iconColor,
  })  : type = UuMenuEntryType.header,
        value = null,
        textColor = null,
        selected = false,
        enabled = false;

  const UuMenuEntry.divider()
      : type = UuMenuEntryType.divider,
        value = null,
        label = '',
        icon = null,
        svgIcon = null,
        iconColor = null,
        textColor = null,
        selected = false,
        enabled = false;
}

Future<T?> showUuPopupMenu<T>({
  required BuildContext context,
  required RenderBox anchorBox,
  required List<UuMenuEntry<T>> entries,
  double minWidth = 136,
  double? maxWidth,
  double maxHeight = 320,
  bool alignRight = false,
  double verticalGap = 6,
}) {
  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (overlay == null) return Future<T?>.value(null);

  final topLeft = anchorBox.localToGlobal(Offset.zero, ancestor: overlay);
  final anchorRect = topLeft & anchorBox.size;

  return Navigator.of(context, rootNavigator: true).push<T>(
    _UuPopupMenuRoute<T>(
      anchorRect: anchorRect,
      overlaySize: overlay.size,
      entries: entries,
      minWidth: minWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      alignRight: alignRight,
      verticalGap: verticalGap,
    ),
  );
}

class _UuPopupMenuRoute<T> extends PopupRoute<T> {
  final Rect anchorRect;
  final Size overlaySize;
  final List<UuMenuEntry<T>> entries;
  final double minWidth;
  final double? maxWidth;
  final double maxHeight;
  final bool alignRight;
  final double verticalGap;

  _UuPopupMenuRoute({
    required this.anchorRect,
    required this.overlaySize,
    required this.entries,
    required this.minWidth,
    this.maxWidth,
    required this.maxHeight,
    required this.alignRight,
    required this.verticalGap,
  });

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 110);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1A202C) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF2D3748) : const Color(0xFFE2E8F0);
    final dividerColor =
        isDark ? const Color(0xFF2A3242) : const Color(0xFFECEFF4);

    // Estimate height so we can flip upward cleanly when near the bottom edge.
    double estimatedHeight = 12;
    for (final e in entries) {
      estimatedHeight += e.type == UuMenuEntryType.divider ? 9 : 36;
    }
    final clampedHeight = estimatedHeight.clamp(48.0, maxHeight);
    final spaceBelow =
        overlaySize.height - anchorRect.bottom - verticalGap - 12;
    final openUpward =
        spaceBelow < clampedHeight && anchorRect.top > spaceBelow;

    final effectiveMaxWidth = maxWidth ?? minWidth;
    final menuWidth = minWidth.clamp(120.0, effectiveMaxWidth);

    double left = alignRight
        ? (anchorRect.right - menuWidth)
        : anchorRect.left;
    left = left.clamp(
        10.0,
        (overlaySize.width - menuWidth - 10.0)
            .clamp(10.0, double.infinity));

    final double top = openUpward
        ? (anchorRect.top - verticalGap - clampedHeight)
            .clamp(10.0, overlaySize.height - clampedHeight - 10.0)
        : (anchorRect.bottom + verticalGap)
            .clamp(10.0, overlaySize.height - clampedHeight - 10.0);

    final scaleAlignment = openUpward
        ? (alignRight ? Alignment.bottomRight : Alignment.bottomLeft)
        : (alignRight ? Alignment.topRight : Alignment.topLeft);

    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, openUpward ? 0.04 : -0.04),
                end: Offset.zero,
              ).animate(curved),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
                alignment: scaleAlignment,
                child: RepaintBoundary(
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      width: menuWidth,
                      constraints: BoxConstraints(
                        maxHeight: maxHeight,
                      ),
                      decoration: BoxDecoration(
                        color: bgColor,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: borderColor, width: 1),
                        boxShadow: [
                          BoxShadow(
                            color: isDark
                                ? Colors.black.withOpacity(0.42)
                                : const Color(0xFF0F172A).withOpacity(0.11),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                          BoxShadow(
                            color: isDark
                                ? Colors.black.withOpacity(0.24)
                                : const Color(0xFF0F172A).withOpacity(0.05),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(5),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final entry in entries)
                                if (entry.type == UuMenuEntryType.divider)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    child: Container(
                                      height: 1,
                                      color: dividerColor,
                                    ),
                                  )
                                else if (entry.type == UuMenuEntryType.header)
                                  _UuMenuHeaderTile(
                                      entry: entry, isDark: isDark)
                                else
                                  _UuMenuItemTile<T>(
                                    entry: entry,
                                    isDark: isDark,
                                    onSelect: () => Navigator.of(context)
                                        .pop<T>(entry.value),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UuMenuHeaderTile extends StatelessWidget {
  final UuMenuEntry entry;
  final bool isDark;

  const _UuMenuHeaderTile({
    required this.entry,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final textColor =
        isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(
        children: [
          if (entry.svgIcon != null) ...[
            UuSvgIcon(
              entry.svgIcon!,
              size: 15,
              color: entry.iconColor ?? textColor.withOpacity(0.75),
            ),
            const SizedBox(width: 8),
          ] else if (entry.icon != null) ...[
            Icon(
              entry.icon,
              size: 16,
              color: entry.iconColor ?? textColor.withOpacity(0.75),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              entry.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UuMenuItemTile<T> extends StatefulWidget {
  final UuMenuEntry<T> entry;
  final bool isDark;
  final VoidCallback onSelect;

  const _UuMenuItemTile({
    required this.entry,
    required this.isDark,
    required this.onSelect,
  });

  @override
  State<_UuMenuItemTile<T>> createState() => _UuMenuItemTileState<T>();
}

class _UuMenuItemTileState<T> extends State<_UuMenuItemTile<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final isDark = widget.isDark;
    final baseTextColor =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final hoverBg = isDark
        ? Colors.white.withOpacity(0.08)
        : const Color(0xFFF1F5F9);
    final selectedBg = MyTheme.accent.withOpacity(isDark ? 0.18 : 0.10);

    final bg = !entry.enabled
        ? Colors.transparent
        : (_hovered
            ? hoverBg
            : (entry.selected ? selectedBg : Colors.transparent));

    final effectiveTextColor = !entry.enabled
        ? baseTextColor.withOpacity(0.4)
        : (entry.textColor ??
            (entry.selected ? MyTheme.accent : baseTextColor));
    final effectiveIconColor = !entry.enabled
        ? baseTextColor.withOpacity(0.4)
        : (entry.iconColor ??
            (entry.selected
                ? MyTheme.accent
                : baseTextColor.withOpacity(0.75)));

    return MouseRegion(
      cursor: entry.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (entry.enabled) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: entry.enabled ? widget.onSelect : null,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              if (entry.svgIcon != null) ...[
                UuSvgIcon(entry.svgIcon!, size: 15, color: effectiveIconColor),
                const SizedBox(width: 8),
              ] else if (entry.icon != null) ...[
                Icon(entry.icon, size: 15, color: effectiveIconColor),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        entry.selected ? FontWeight.w600 : FontWeight.w400,
                    color: effectiveTextColor,
                  ),
                ),
              ),
              if (entry.selected) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.check_rounded,
                  size: 15,
                  color: MyTheme.accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

OverlayEntry? _activeVantToastEntry;

void dismissVantToast() {
  _activeVantToastEntry?.remove();
  _activeVantToastEntry = null;
}

void showVantToast(
  String text, {
  IconData? icon,
  bool loading = false,
  Duration? timeout = const Duration(milliseconds: 2200),
}) {
  final overlayState = globalKey.currentState?.overlay;
  if (overlayState == null) return;
  dismissVantToast();

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _VantToastOverlay(
      text: text,
      icon: icon,
      loading: loading,
    ),
  );
  _activeVantToastEntry = entry;
  overlayState.insert(entry);

  if (timeout != null) {
    Future.delayed(timeout, () {
      if (_activeVantToastEntry == entry) {
        dismissVantToast();
      }
    });
  }
}

class _VantToastOverlay extends StatefulWidget {
  final String text;
  final IconData? icon;
  final bool loading;

  const _VantToastOverlay({
    required this.text,
    this.icon,
    this.loading = false,
  });

  @override
  State<_VantToastOverlay> createState() => _VantToastOverlayState();
}

class _VantToastOverlayState extends State<_VantToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _opacity = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _scale = Tween<double>(begin: 0.94, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: FadeTransition(
          opacity: _opacity,
          child: ScaleTransition(
            scale: _scale,
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: const BoxConstraints(
                  minWidth: 124,
                  minHeight: 112,
                  maxWidth: 200,
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                decoration: BoxDecoration(
                  color: const Color(0xD9000000),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.loading)
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    else if (widget.icon != null)
                      Icon(
                        widget.icon,
                        size: 32,
                        color: Colors.white,
                      ),
                    if (widget.loading || widget.icon != null)
                      const SizedBox(height: 12),
                    Text(
                      widget.text,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        decoration: TextDecoration.none,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
