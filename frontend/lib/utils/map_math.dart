import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// nav_msgs/OccupancyGrid metadata.
class MapInfo {
  final int width; // cells
  final int height; // cells
  final double resolution; // m per cell
  final double originX; // m, world position of cell (0,0)'s corner
  final double originY;
  const MapInfo({
    required this.width,
    required this.height,
    required this.resolution,
    required this.originX,
    required this.originY,
  });

  double get widthM => width * resolution;
  double get heightM => height * resolution;

  @override
  bool operator ==(Object other) =>
      other is MapInfo &&
      other.width == width &&
      other.height == height &&
      other.resolution == resolution &&
      other.originX == originX &&
      other.originY == originY;

  @override
  int get hashCode =>
      Object.hash(width, height, resolution, originX, originY);
}

// "Scene" = the map image: 1 unit per cell, (0,0) at the TOP-left, y down.
// ROS grid: row 0 at the BOTTOM (y = originY), y up. Hence the flips below.

Offset worldToScene(MapInfo m, double x, double y) => Offset(
    (x - m.originX) / m.resolution, m.height - (y - m.originY) / m.resolution);

(double, double) sceneToWorld(MapInfo m, Offset p) => (
      m.originX + p.dx * m.resolution,
      m.originY + (m.height - p.dy) * m.resolution,
    );

/// Occupancy value under a scene point (−1 unknown, 0 free … 100 wall),
/// or null outside the map.
int? cellAt(MapInfo m, List<int> data, Offset p) {
  final col = p.dx.floor();
  final row = m.height - 1 - p.dy.floor();
  if (col < 0 || col >= m.width || row < 0 || row >= m.height) return null;
  final i = row * m.width + col;
  return i < data.length ? data[i] : null;
}

/// Goals must be in free space (INTERFACES.md §2): known and below 50.
bool isFreeCell(int? v) => v != null && v >= 0 && v < 50;

/// World yaw of a drag from [from] to [to] in scene coords (scene y is down).
double sceneDragYaw(Offset from, Offset to) =>
    math.atan2(-(to.dy - from.dy), to.dx - from.dx);

Map<String, double> quaternionFromYaw(double yaw) =>
    {'x': 0.0, 'y': 0.0, 'z': math.sin(yaw / 2), 'w': math.cos(yaw / 2)};

/// Input for [occupancyToRgba] (top-level so it can run in an isolate).
class OccupancyRaster {
  final int width;
  final int height;
  final List<int> data;
  const OccupancyRaster(this.width, this.height, this.data);
}

/// RGBA pixels for the map image, rows flipped so north is up.
/// unknown → grey, free → near-white, occupied → near-black, in between shaded.
Uint8List occupancyToRgba(OccupancyRaster r) {
  final out = Uint8List(r.width * r.height * 4);
  for (var row = 0; row < r.height; row++) {
    final src = (r.height - 1 - row) * r.width;
    final dst = row * r.width * 4;
    for (var col = 0; col < r.width; col++) {
      final i = src + col;
      final v = i < r.data.length ? r.data[i] : -1;
      int g;
      if (v < 0) {
        g = 0x9E; // unknown
      } else if (v == 0) {
        g = 0xF5; // free
      } else if (v >= 100) {
        g = 0x21; // wall
      } else {
        g = (0xF5 - (0xF5 - 0x21) * v / 100).round();
      }
      final o = dst + col * 4;
      out[o] = g;
      out[o + 1] = g;
      out[o + 2] = g;
      out[o + 3] = 0xFF;
    }
  }
  return out;
}
