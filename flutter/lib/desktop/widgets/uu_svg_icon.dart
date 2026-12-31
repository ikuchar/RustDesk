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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultHoverBg = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.055);
    final bg = _hovered
        ? (widget.hoverColor ?? defaultHoverBg)
        : (widget.color ?? Colors.transparent);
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
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: Container(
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
