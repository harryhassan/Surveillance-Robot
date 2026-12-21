import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/topics.dart';
import '../services/rosbridge_service.dart';

/// Live JPEG stream from a sensor_msgs/CompressedImage topic, with an
/// FPS / frame counter and a "no frames" overlay when the stream stalls.
/// Used by the Camera and YOLO tabs.
class RosImageView extends StatefulWidget {
  final RosTopic topic;
  final int throttleMs;
  final String waitingText;

  /// Shown instead of the default "waiting" text until the first frame.
  final Widget? placeholder;

  /// Called with every decoded JPEG (e.g. to keep it for a snapshot).
  final ValueChanged<Uint8List>? onFrame;

  const RosImageView({
    super.key,
    required this.topic,
    this.throttleMs = 100,
    this.waitingText = 'Waiting for frames…',
    this.placeholder,
    this.onFrame,
  });

  @override
  State<RosImageView> createState() => _RosImageViewState();
}

class _RosImageViewState extends State<RosImageView> {
  static const staleAfter = Duration(seconds: 3);

  StreamSubscription? _sub;
  Timer? _ticker;
  Uint8List? _frame;
  int _frames = 0;
  double _fps = 0;
  final List<DateTime> _recent = [];
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    _subscribe();
    // Re-evaluate FPS / staleness even when no frames arrive.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(_updateFps);
    });
  }

  @override
  void didUpdateWidget(RosImageView old) {
    super.didUpdateWidget(old);
    if (old.topic.name != widget.topic.name) {
      _frame = null;
      _frames = 0;
      _last = null;
      _recent.clear();
      _subscribe();
    }
  }

  void _subscribe() {
    _sub?.cancel();
    _sub = RosBridgeService.instance
        .subscribe(widget.topic.name, widget.topic.type,
            throttleMs: widget.throttleMs)
        .listen((msg) {
      final data = msg['data'];
      if (data is! String) return;
      try {
        final bytes = base64Decode(data);
        if (!mounted) return;
        final now = DateTime.now();
        setState(() {
          _frame = bytes;
          _frames++;
          _last = now;
          _recent.add(now);
          _updateFps();
        });
        widget.onFrame?.call(bytes);
      } on FormatException {
        // corrupt frame: skip
      }
    });
  }

  void _updateFps() {
    final cutoff = DateTime.now().subtract(const Duration(seconds: 2));
    _recent.removeWhere((t) => t.isBefore(cutoff));
    _fps = _recent.length / 2;
  }

  bool get _stale =>
      _last == null || DateTime.now().difference(_last!) > staleAfter;

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        if (_frame != null)
          Image.memory(_frame!, gaplessPlayback: true, fit: BoxFit.contain)
        else if (widget.placeholder != null)
          widget.placeholder!
        else
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.videocam_off, color: Colors.white38, size: 40),
              const SizedBox(height: 8),
              Text(widget.waitingText,
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 4),
              Text(widget.topic.name,
                  style: const TextStyle(
                      color: Colors.white38,
                      fontFamily: 'Consolas',
                      fontSize: 12)),
            ]),
          ),
        Positioned(
          left: 8,
          top: 8,
          child: _chip(
            '${_fps.toStringAsFixed(1)} fps · $_frames frames',
            _stale ? Colors.grey : Colors.green,
          ),
        ),
        if (_frame != null && _stale)
          Positioned(
            right: 8,
            top: 8,
            child: _chip('No new frames for ${staleAfter.inSeconds}+ s',
                Colors.orange),
          ),
      ]),
    );
  }

  Widget _chip(String text, Color dot) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 8, color: dot),
          const SizedBox(width: 6),
          Text(text,
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ]),
      );
}
