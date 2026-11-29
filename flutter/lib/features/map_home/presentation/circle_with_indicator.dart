import 'package:material_ui/material_ui.dart';

class CircleWithIndicator extends StatelessWidget {
  final Color color;
  final int number;
  final VoidCallback? onTap;

  const CircleWithIndicator({
    super.key,
    required this.color,
    required this.number,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Align(
      child: Semantics(
        button: true,
        label: number == 1 ? 'Show 1 pin' : 'Show $number pins',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colorScheme.primaryContainer == const Color(0xFFE88F1D)
                      ? const Color(0xFFF29A2E)
                      : colorScheme.primaryContainer,
                  border: Border.all(
                    color: Colors.white,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                    BoxShadow(
                      color: colorScheme.primaryContainer.withValues(
                        alpha: 0.25,
                      ),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(3.0),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        number.toString(),
                        style: const TextStyle(
                          fontSize: 14.0,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1F160A),
                          fontFeatures: [FontFeature.tabularFigures()],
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
    );
  }
}
