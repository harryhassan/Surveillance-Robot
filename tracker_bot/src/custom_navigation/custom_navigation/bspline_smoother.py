"""Arc-length parameterized Cubic/B-Spline smoother with obstacle-clearance safety check."""

from __future__ import annotations

import math
from typing import List, Optional, Tuple

import numpy as np
from scipy.interpolate import BSpline

from .grid_map import GridMap


class PathSmootherCore:
    """Converts sparse LOS waypoints into dense C2-smooth trajectories with heading."""

    def __init__(
        self,
        num_points: int = 160,
        max_segment_len_m: float = 0.75,
        corner_offset_m: float = 0.75,
    ) -> None:
        self.num_points = max(10, int(num_points))
        self.max_segment_len_m = float(max_segment_len_m)
        self.corner_offset_m = float(corner_offset_m)

    def _subdivide_for_shape(self, pts: np.ndarray) -> np.ndarray:
        """Build a corner-guarded B-spline control polygon that visibly rounds corners."""
        if len(pts) <= 2:
            return pts

        refined: List[np.ndarray] = [pts[0]]
        for i in range(len(pts) - 1):
            p0, p1 = pts[i], pts[i + 1]
            seg = p1 - p0
            length = float(np.linalg.norm(seg))
            if length < 1e-4:
                continue

            u = seg / length
            offset = min(self.corner_offset_m, 0.45 * length) if self.corner_offset_m > 0.0 else 0.0

            start_pt = p0
            if i > 0 and offset > 0.05:
                entry = p0 + u * offset
                if np.linalg.norm(entry - refined[-1]) > 0.03:
                    refined.append(entry)
                start_pt = entry

            end_pt = p1
            if i < len(pts) - 2 and offset > 0.05:
                end_pt = p1 - u * offset

            span_vec = end_pt - start_pt
            span = float(np.linalg.norm(span_vec))
            if span > self.max_segment_len_m:
                steps = max(2, int(math.ceil(span / self.max_segment_len_m)))
                for k in range(1, steps):
                    mid = start_pt + (k / steps) * span_vec
                    if np.linalg.norm(mid - refined[-1]) > 0.03 and np.linalg.norm(end_pt - mid) > 0.03:
                        refined.append(mid)

            if i < len(pts) - 2 and offset > 0.05:
                if np.linalg.norm(end_pt - refined[-1]) > 0.03:
                    refined.append(end_pt)

            if np.linalg.norm(p1 - refined[-1]) > 1e-3:
                refined.append(p1)

        return np.asarray(refined, dtype=float)

    def _sample_linear(self, pts: np.ndarray, num_points: int) -> np.ndarray:
        diffs = np.diff(pts, axis=0)
        seg_lens = np.linalg.norm(diffs, axis=1)
        s = np.concatenate([[0.0], np.cumsum(seg_lens)])
        total = float(s[-1])
        if total < 1e-5:
            return np.repeat(pts[:1], num_points, axis=0)
        s_eval = np.linspace(0.0, total, num_points)
        xs = np.interp(s_eval, s, pts[:, 0])
        ys = np.interp(s_eval, s, pts[:, 1])
        return np.column_stack([xs, ys])

    def smooth(
        self,
        waypoints: List[Tuple[float, float]],
        grid_map: Optional[GridMap] = None,
    ) -> List[Tuple[float, float, float]]:
        """Return dense list of (x, y, yaw) along the smoothed collision-free path."""
        if not waypoints:
            return []
        if len(waypoints) == 1:
            x, y = waypoints[0]
            return [(float(x), float(y), 0.0)]

        # Deduplicate near-identical consecutive points
        cleaned = [waypoints[0]]
        for x, y in waypoints[1:]:
            if math.hypot(x - cleaned[-1][0], y - cleaned[-1][1]) > 1e-3:
                cleaned.append((float(x), float(y)))
        if len(cleaned) < 2:
            x, y = cleaned[0]
            return [(float(x), float(y), 0.0)]

        raw_pts = np.asarray(cleaned, dtype=float)
        linear_samples = self._sample_linear(raw_pts, self.num_points)

        if len(raw_pts) == 2:
            chosen = linear_samples
        else:
            ctrl = self._subdivide_for_shape(raw_pts)
            diffs = np.diff(ctrl, axis=0)
            seg_lens = np.linalg.norm(diffs, axis=1)
            keep = np.concatenate([[True], seg_lens > 1e-4])
            ctrl = ctrl[keep]

            if len(ctrl) <= 2:
                chosen = linear_samples
            else:
                n = len(ctrl)
                k = min(3, n - 1)
                knots = np.concatenate([
                    np.zeros(k + 1),
                    np.linspace(0.0, 1.0, n - k + 1)[1:-1],
                    np.ones(k + 1),
                ])
                t_dense = np.linspace(0.0, 1.0, max(400, self.num_points * 3))
                bs_x = BSpline(knots, ctrl[:, 0], k)
                bs_y = BSpline(knots, ctrl[:, 1], k)
                dense_curve = np.column_stack([bs_x(t_dense), bs_y(t_dense)])
                spline_samples = self._sample_linear(dense_curve, self.num_points)

                chosen = spline_samples
                if grid_map is not None:
                    # Blend toward safe linear polyline if curve rounding touches inflated obstacles
                    for alpha in (1.0, 0.8, 0.6, 0.4, 0.2, 0.0):
                        cand = alpha * spline_samples + (1.0 - alpha) * linear_samples
                        collision = False
                        for px, py in cand:
                            r, c = grid_map.world_to_grid(float(px), float(py))
                            if not grid_map.is_free(r, c):
                                collision = True
                                break
                        if not collision:
                            chosen = cand
                            break

        # Compute tangent headings
        result: List[Tuple[float, float, float]] = []
        n = len(chosen)
        for i in range(n):
            if i < n - 1:
                dx = float(chosen[i + 1, 0] - chosen[i, 0])
                dy = float(chosen[i + 1, 1] - chosen[i, 1])
            else:
                dx = float(chosen[i, 0] - chosen[i - 1, 0])
                dy = float(chosen[i, 1] - chosen[i - 1, 1])
            yaw = math.atan2(dy, dx) if (abs(dx) + abs(dy)) > 1e-6 else 0.0
            result.append((float(chosen[i, 0]), float(chosen[i, 1]), yaw))
        return result
