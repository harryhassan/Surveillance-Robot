import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../config/topics.dart';
import '../widgets/ros_image_view.dart';
import '../widgets/start_process_hint.dart';

/// A camera the Camera tab can show.
class CameraSource {
  final String id;
  final String label;
  final IconData icon;
  final RosTopic topic;

  /// Why there may be no frames, and which launcher processes provide them.
  final String needs;
  final List<String> providers;

  const CameraSource({
    required this.id,
    required this.label,
    required this.icon,
    required this.topic,
    required this.needs,
    required this.providers,
  });

  static const surveillance = CameraSource(
    id: 'surveillance',
    label: 'Overhead camera',
    icon: Icons.videocam,
    topic: Topics.surveillanceCamera,
    needs: 'Needs the Phase 2 world (overhead camera) and Camera Compress. '
        'To test without it, start Mock Data.',
    providers: ['rosbridge', 'gazebo', 'cam_compress', 'mock'],
  );

  static const robot = CameraSource(
    id: 'robot',
    label: 'Robot camera',
    icon: Icons.smart_toy,
    topic: Topics.robotCamera,
    needs: 'Needs Gazebo running with the waffle robot '
        '(TURTLEBOT3_MODEL=waffle; burger has no camera).',
    providers: ['rosbridge', 'gazebo'],
  );

  static const all = [surveillance, robot];
}

enum CameraLayout { single, split }

/// Camera tab: live overhead / robot camera, single or side by side,
/// with snapshots and an actionable "no frames" state.
class RosCameraScreen extends StatefulWidget {
  const RosCameraScreen({super.key});
  @override
  State<RosCameraScreen> createState() => _RosCameraScreenState();
}

class _RosCameraScreenState extends State<RosCameraScreen> {
  // Static: the choice survives switching tabs (the State is recreated).
  static CameraSource _source = CameraSource.surveillance;
  static CameraLayout _layout = CameraLayout.single;

  final Map<String, Uint8List> _lastFrame = {};

  /// Snapshots go to %USERPROFILE%\Pictures\SurveillanceSnapshots.
  static Directory snapshotDir() {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '.';
    return Directory('$home${Platform.pathSeparator}Pictures'
        '${Platform.pathSeparator}SurveillanceSnapshots');
  }

  static String snapshotName(String sourceId, DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${sourceId}_${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.jpg';
  }

  Future<void> _snapshot() async {
    final messenger = ScaffoldMessenger.of(context);
    final sources =
        _layout == CameraLayout.split ? CameraSource.all : [_source];
    final saved = <String>[];
    try {
      final dir = snapshotDir();
      await dir.create(recursive: true);
      final now = DateTime.now();
      for (final s in sources) {
        final bytes = _lastFrame[s.id];
        if (bytes == null) continue;
        final f = File('${dir.path}${Platform.pathSeparator}'
            '${snapshotName(s.id, now)}');
        await f.writeAsBytes(bytes);
        saved.add(f.path);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Snapshot failed: $e')));
      return;
    }
    messenger.showSnackBar(SnackBar(
      content: Text(saved.isEmpty
          ? 'No frame to save yet.'
          : 'Saved ${saved.length == 1 ? saved.single : '${saved.length} snapshots to ${snapshotDir().path}'}'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _toolbar(context),
      const Divider(height: 1),
      Expanded(
        child: _layout == CameraLayout.single
            ? _view(_source)
            : Row(children: [
                for (final s in CameraSource.all) ...[
                  Expanded(
                    child: Column(children: [
                      _caption(s),
                      Expanded(child: _view(s, throttleMs: 150)),
                    ]),
                  ),
                  if (s != CameraSource.all.last)
                    const VerticalDivider(width: 2),
                ],
              ]),
      ),
    ]);
  }

  Widget _toolbar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<CameraLayout>(
            segments: const [
              ButtonSegment(
                  value: CameraLayout.single,
                  icon: Icon(Icons.crop_square),
                  label: Text('Single')),
              ButtonSegment(
                  value: CameraLayout.split,
                  icon: Icon(Icons.view_column),
                  label: Text('Split')),
            ],
            selected: {_layout},
            onSelectionChanged: (s) => setState(() => _layout = s.first),
          ),
          if (_layout == CameraLayout.single)
            DropdownButton<CameraSource>(
              value: _source,
              underline: const SizedBox.shrink(),
              items: [
                for (final s in CameraSource.all)
                  DropdownMenuItem(
                    value: s,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(s.icon, size: 18),
                      const SizedBox(width: 8),
                      Text(s.label),
                    ]),
                  ),
              ],
              onChanged: (s) => setState(() => _source = s!),
            ),
          if (_layout == CameraLayout.single)
            Text(_source.topic.name,
                style: TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.outline)),
          FilledButton.tonalIcon(
            onPressed: kIsWeb ? null : _snapshot,
            icon: const Icon(Icons.photo_camera),
            label: const Text('Snapshot'),
          ),
        ],
      ),
    );
  }

  Widget _caption(CameraSource s) => Container(
        width: double.infinity,
        color: Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(children: [
          Icon(s.icon, size: 16, color: Colors.white70),
          const SizedBox(width: 6),
          Text(s.label, style: const TextStyle(color: Colors.white70)),
        ]),
      );

  Widget _view(CameraSource s, {int throttleMs = 100}) => RosImageView(
        key: ValueKey(s.id),
        topic: s.topic,
        throttleMs: throttleMs,
        placeholder: _NoFrames(source: s),
        onFrame: (b) => _lastFrame[s.id] = b,
      );
}

/// Explains why a camera has no frames and offers to start what provides it.
class _NoFrames extends StatelessWidget {
  final CameraSource source;
  const _NoFrames({required this.source});

  @override
  Widget build(BuildContext context) => StartProcessHint(
        icon: source.icon,
        title: 'No frames from the ${source.label.toLowerCase()}',
        topic: source.topic.name,
        message: source.needs,
        providers: source.providers,
      );
}

/// Lets tests check the snapshot naming without a widget.
@visibleForTesting
class RosCameraScreenTestHooks {
  static String name(String sourceId, DateTime t) =>
      _RosCameraScreenState.snapshotName(sourceId, t);
}
