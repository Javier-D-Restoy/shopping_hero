import 'dart:async';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shopping_hero/core/providers/theme_provider.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum ProductAdd { active, frequent }

class ProductBubble extends StatefulWidget {
  const ProductBubble({
    super.key,
    required this.label,
    required this.amount,
    this.icon,
    this.onTap,
    this.onLongPress,
    this.longPressDuration = const Duration(milliseconds: 400),
    required this.productAdd,
    this.animateOnEntry = false,
    this.categoryColor,
    this.isRemoving = false,
    this.fadeOut = false,
  });

  static const Duration entryDuration = Duration(milliseconds: 500);
  static const Duration fadeDuration = Duration(milliseconds: 200);

  final String label;
  final int amount;
  final String? icon;
  final ProductAdd productAdd;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Duration longPressDuration;
  final bool animateOnEntry;
  final Color? categoryColor;
  final bool isRemoving;
  final bool fadeOut;

  @override
  State<ProductBubble> createState() => _ProductBubbleState();
}

class _ProductBubbleState extends State<ProductBubble> with TickerProviderStateMixin {
  Timer? _longPressTimer;
  bool _longPressTriggered = false;
  late final AnimationController _entryController;
  late final AnimationController _exitController;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: ProductBubble.entryDuration,
      value: widget.animateOnEntry ? 0 : 1,
    );
    _exitController = AnimationController(vsync: this, duration: ProductBubble.fadeDuration, value: 1);
    final blink = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 1),
      TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 1),
      TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 1),
    ]);
    _opacity = AnimationMin(_entryController.drive(blink), _exitController.drive(CurveTween(curve: Curves.easeIn)));
    if (widget.animateOnEntry) _entryController.forward();
    if (widget.fadeOut) _exitController.reverse();
  }

  @override
  void didUpdateWidget(ProductBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRemoving) _cancelLongPressTimer();
    if (widget.fadeOut && !oldWidget.fadeOut) _exitController.reverse();
  }

  void _startLongPressTimer() {
    _longPressTriggered = false;
    _longPressTimer?.cancel();
    if (widget.onLongPress == null) return;

    _longPressTimer = Timer(widget.longPressDuration, () {
      _longPressTriggered = true;
      widget.onLongPress?.call();
    });
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _handleTap() {
    if (_longPressTriggered) {
      _longPressTriggered = false;
      return;
    }
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _cancelLongPressTimer();
    _entryController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final hasCategoryBorder = widget.productAdd == ProductAdd.active && widget.categoryColor != null;
    final bubble = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _handleTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: hasCategoryBorder
              ? const EdgeInsets.all(5) // antes 2.5
              : const EdgeInsets.all(1), // antes en 1
          child: Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: widget.productAdd == ProductAdd.active
                  ? const Color.fromARGB(255, 255, 169, 41) // Colors.orange
                  : widget.productAdd == ProductAdd.frequent
                  ? Colors.green
                  : Colors.grey,
              borderRadius: BorderRadius.circular(10),
              border: hasCategoryBorder
                  ? Border.all(color: Colors.black, width: 2.5) // antes 1.2
                  : Border.all(color: Colors.black, width: 1.2),
              boxShadow: hasCategoryBorder
                  ? [
                      // 2º Borde (Intermedio): Color Negro Contraste
                      const BoxShadow(
                        color: Colors.black,
                        spreadRadius: 5.5, // antes 3.5
                        blurRadius: 0,
                      ),

                      // 3er Borde (Exterior): Color de la categoría
                      BoxShadow(
                        color: widget.categoryColor!,
                        spreadRadius: 3.5, // antes 2.0
                        blurRadius: 0,
                      ),
                    ]
                  : [const BoxShadow(color: Colors.black, spreadRadius: 1.5)],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (widget.amount > 1)
                      Container(
                        height: 28,
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.only(topLeft: Radius.circular(4), bottomRight: Radius.circular(8)),
                        ),

                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '${widget.amount}',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight(500)),
                          ),
                        ),
                      ),
                    if (widget.icon != null && themeProvider.availableIconsSvg.containsKey(widget.icon)) ...{
                      if (widget.amount < 2) Container(),
                      Container(
                        height: 28,
                        decoration: const BoxDecoration(
                          borderRadius: BorderRadius.only(bottomLeft: Radius.circular(8)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: SvgPicture.asset(
                            themeProvider.availableIconsSvg[widget.icon]!,
                            width: 40,
                            height: 40,
                            fit: BoxFit.cover,
                          ),
                          // Icon(
                          //   themeProvider.availableIcons[widget.icon],
                          //   size: 35,
                          //   color: Colors.deepPurple,
                          //   shadows: themeProvider.shadowsSoft,
                          // ),
                        ),
                      ),
                    },
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  child: Center(
                    child: Stack(
                      children: [
                        AutoSizeText(
                          widget.label,
                          maxLines: 3,
                          minFontSize: 6,
                          stepGranularity: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            foreground: Paint()
                              ..style = PaintingStyle.stroke
                              ..strokeWidth = 4
                              ..color = Colors.black,
                            shadows: [
                              Shadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 8, offset: Offset(0, 0)),
                              Shadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 4, offset: Offset(0, 0)),
                            ],
                          ),
                          textAlign: TextAlign.center,
                        ),
                        AutoSizeText(
                          widget.label,
                          maxLines: 3,
                          minFontSize: 6,
                          stepGranularity: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(),
              ],
            ),
          ),
        ),
      ),
    );

    final interactiveBubble = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _startLongPressTimer(),
      onTapUp: (_) => _cancelLongPressTimer(),
      onTapCancel: _cancelLongPressTimer,
      child: bubble,
    );

    return FadeTransition(
      opacity: _opacity,
      child: IgnorePointer(ignoring: widget.isRemoving, child: interactiveBubble),
    );
  }
}
