import 'package:flutter/material.dart';

/// Button that reports press and release (for hold-to-drive).
/// Doesn't take keyboard focus, so W/A/S/D keep working after clicking it.
class HoldButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final bool active; // also lit when the matching key is held
  final ValueChanged<bool> onChanged;
  const HoldButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onChanged,
    this.active = false,
  });

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> {
  bool _down = false;

  void _set(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lit = _down || widget.active;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: lit ? cs.primary : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(widget.icon,
              size: 32, color: lit ? cs.onPrimary : cs.onSurface),
        ),
      ),
    );
  }
}
