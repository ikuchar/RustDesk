import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class UuSvgIcon extends StatelessWidget {
  final String name;
  final double size;
  final Color? color;

  const UuSvgIcon(
    this.name, {
    Key? key,
    this.size = 18,
    this.color,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ??
        IconTheme.of(context).color ??
        Theme.of(context).textTheme.bodyMedium?.color ??
        Colors.black87;
    return SvgPicture.asset(
      'assets/icons/uu/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(effectiveColor, BlendMode.srcIn),
    );
  }
}

class UuHoverBox extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final double borderRadius;
  final Color? color;
  final Color? hoverColor;
  final Color? borderColor;
  final Color? hoverBorderColor;
  final AlignmentGeometry? alignment;

  const UuHoverBox({
    Key? key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.width,
    this.height,
    this.padding,
    this.borderRadius = 6,
    this.color,
    this.hoverColor,
    this.borderColor,
    this.hoverBorderColor,
    this.alignment,
  }) : super(key: key);

  @override
  State<UuHoverBox> createState() => _UuHoverBoxState();
}

class _UuHoverBoxState extends State<UuHoverBox> {
  bool _hovered = false;
  DateTime? _lastTapAt;

  // GestureDetector with onTap + onDoubleTap delays every single click by the
  // double-tap timeout. Run onTap immediately and detect a second click in
  // the window ourselves so chips open without a 300ms stall.
  void _handleTap() {
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 300)) {
      _lastTapAt = null;
      widget.onDoubleTap?.call();
    } else {
      _lastTapAt = now;
      widget.onTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultHoverBg = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.055);
    final hoverTarget = widget.hoverColor ?? defaultHoverBg;
    // When no resting colour is given, rest on the hover colour at zero alpha
    // so AnimatedContainer fades alpha instead of interpolating from black
    // transparent (which flashes grey on light surfaces).
    final restColor = widget.color ?? hoverTarget.withAlpha(0);
    final bg = _hovered ? hoverTarget : restColor;
    final effectiveBorder = _hovered
        ? (widget.hoverBorderColor ?? widget.borderColor)
        : widget.borderColor;
    final interactive = widget.onTap != null || widget.onDoubleTap != null;

    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onDoubleTap != null ? _handleTap : widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          width: widget.width,
          height: widget.height,
          padding: widget.padding,
          alignment: widget.alignment,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: effectiveBorder != null
                ? Border.all(color: effectiveBorder)
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
