import 'package:flutter/material.dart';

/// Cuadrícula de celdas cuadradas que desliza cada hijo (identificado por su key) a su nueva posición.
class AnimatedProductGrid extends StatelessWidget {
  const AnimatedProductGrid({super.key, required this.spacing, required this.children});

  static const Duration moveDuration = Duration(milliseconds: 300);
  static const int _columns = 3;

  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = (constraints.maxWidth - (_columns - 1) * spacing) / _columns;
        final rows = (children.length + _columns - 1) ~/ _columns;
        return SizedBox(
          height: rows == 0 ? 0 : rows * size + (rows - 1) * spacing,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Orden inverso: las primeras posiciones se pintan por encima.
              for (var index = children.length - 1; index >= 0; index--)
                AnimatedPositioned(
                  key: children[index].key,
                  duration: moveDuration,
                  curve: Curves.easeInOut,
                  left: (index % _columns) * (size + spacing),
                  top: (index ~/ _columns) * (size + spacing),
                  width: size,
                  height: size,
                  child: children[index],
                ),
            ],
          ),
        );
      },
    );
  }
}
