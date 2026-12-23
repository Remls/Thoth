import 'package:material_ui/material_ui.dart';

/// A tab named [label], with a pulsing dot beside the name while a job
/// is [running] on what the tab shows.
class JobTab extends StatelessWidget {
  const JobTab(this.label, {super.key, required this.running});

  final String label;
  final bool running;

  @override
  Widget build(BuildContext context) {
    return Tab(
      child: Stack(
        clipBehavior: .none,
        children: [
          Text(label, softWrap: false, overflow: .fade),
          if (running)
            const PositionedDirectional(
              end: -14,
              top: 0,
              bottom: 0,
              child: Center(child: PulsingDot()),
            ),
        ],
      ),
    );
  }
}

/// A small dot that fades out and in. It holds still when the phone's
/// animations are off.
class PulsingDot extends StatefulWidget {
  const PulsingDot({super.key});

  @override
  State<PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<PulsingDot>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    value: 1,
    lowerBound: 0.25,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse
        ..stop()
        ..value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _pulse,
      child: Semantics(
        label: 'Running',
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: .circle,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
