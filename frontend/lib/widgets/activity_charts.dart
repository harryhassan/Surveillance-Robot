import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../models/analytics.dart';
import '../utils/activity_style.dart';

/// Bars per activity label (counts), coloured like the rest of the app.
class ActivityBarChart extends StatelessWidget {
  final List<ActivityStat> stats;
  const ActivityBarChart(this.stats, {super.key});

  @override
  Widget build(BuildContext context) {
    final maxY = stats.fold<int>(0, (m, s) => s.count > m ? s.count : m);
    final muted = Theme.of(context).colorScheme.outline;
    return BarChart(
      BarChartData(
        maxY: maxY == 0 ? 1 : maxY * 1.2,
        alignment: BarChartAlignment.spaceAround,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, _, rod, _) {
              final s = stats[group.x];
              return BarTooltipItem(
                  '${s.activityType}\n${s.count} · '
                  '${(s.totalDurationSec / 60).toStringAsFixed(1)} min',
                  const TextStyle(color: Colors.white, fontSize: 12));
            },
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 32,
              getTitlesWidget: (v, meta) => v % 1 != 0
                  ? const SizedBox.shrink()
                  : Text('${v.toInt()}',
                      style: TextStyle(color: muted, fontSize: 11)),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (v, meta) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(stats[v.toInt()].activityType,
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < stats.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: stats[i].count.toDouble(),
                width: 28,
                color: ActivityStyle.of(stats[i].activityType).color,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(6)),
              ),
            ]),
        ],
      ),
    );
  }
}

/// Share of each label (counts) as a donut, with a legend.
class ActivityPieChart extends StatelessWidget {
  final List<ActivityStat> stats;
  const ActivityPieChart(this.stats, {super.key});

  @override
  Widget build(BuildContext context) {
    final total = stats.fold<int>(0, (t, s) => t + s.count);
    if (total == 0) {
      return const Center(child: Text('No activities for this video.'));
    }
    return Row(children: [
      Expanded(
        child: PieChart(PieChartData(
          centerSpaceRadius: 28,
          sectionsSpace: 2,
          sections: [
            for (final s in stats)
              if (s.count > 0)
                PieChartSectionData(
                  value: s.count.toDouble(),
                  color: ActivityStyle.of(s.activityType).color,
                  radius: 34,
                  title: '${(100 * s.count / total).round()}%',
                  titleStyle: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                ),
          ],
        )),
      ),
      const SizedBox(width: 8),
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in stats)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.circle,
                    size: 10, color: ActivityStyle.of(s.activityType).color),
                const SizedBox(width: 6),
                Text('${s.activityType}  ${s.count}',
                    style: const TextStyle(fontSize: 12)),
              ]),
            ),
        ],
      ),
    ]);
  }
}
