import 'dart:async';
import 'package:flutter/material.dart';
import '../models/analytics.dart';
import '../services/activity_uploader.dart';
import '../services/api_service.dart';
import '../services/app_navigation.dart';
import '../utils/activity_style.dart';
import '../widgets/activity_charts.dart';
import '../widgets/api_widgets.dart';
import '../widgets/start_process_hint.dart';
import 'activity_records_screen.dart';

/// Database section (Step 12): Overview (6 cards + charts) and Activity
/// Records (searchable table). Data comes from the Analytics API.
///
/// [active] is true while the section is visible; nothing is loaded before
/// it is first opened, and auto-refresh only runs while it is visible.
class DashboardScreen extends StatefulWidget {
  final bool active;
  const DashboardScreen({super.key, this.active = true});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

/// The selected tab follows [AppNavigation] (AI Commander) and reports the
/// user's choice back.
class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  final _nav = AppNavigation.instance;
  late final TabController _tabs =
      TabController(length: 2, vsync: this, initialIndex: _nav.dbTab);

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTab);
    _nav.addListener(_onNav);
  }

  @override
  void dispose() {
    _nav.removeListener(_onNav);
    _tabs.removeListener(_onTab);
    _tabs.dispose();
    super.dispose();
  }

  void _onTab() => _nav.setDbTab(_tabs.index);

  void _onNav() {
    if (_tabs.index != _nav.dbTab) _tabs.animateTo(_nav.dbTab);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Surveillance Analytics'),
        actions: const [
          UploadStatusChip(),
          SizedBox(width: 12),
        ],
        bottom: TabBar(controller: _tabs, tabs: const [
          Tab(icon: Icon(Icons.dashboard), text: 'Overview'),
          Tab(icon: Icon(Icons.table_rows), text: 'Activity Records'),
        ]),
      ),
      body: TabBarView(
        controller: _tabs,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          AnalyticsOverview(active: widget.active),
          ActivityRecordsScreen(active: widget.active),
        ],
      ),
    );
  }
}

class AnalyticsOverview extends StatefulWidget {
  final bool active;
  const AnalyticsOverview({super.key, this.active = true});

  @override
  State<AnalyticsOverview> createState() => _AnalyticsOverviewState();
}

class _AnalyticsOverviewState extends State<AnalyticsOverview> {
  ApiService get api => ApiService.instance;
  final _uploader = ActivityUploader.instance;

  bool _loading = false;
  bool _loadedOnce = false;
  ApiException? _error;
  Timer? _retry;
  Timer? _debounce;
  int _sentSeen = 0;

  DateTime? _date;
  ApiHealth? _health;
  int _people = 0;
  List<ActivityStat> _stats = const [];
  List<VideoInfo> _videos = const [];
  int? _videoId;
  List<ActivityStat> _videoStats = const [];
  List<ActivityRecord> _recent = const [];
  MaxActivityDay? _maxDay;

  @override
  void initState() {
    super.initState();
    _sentSeen = _uploader.sent;
    _uploader.addListener(_onUpload);
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(AnalyticsOverview old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load(quiet: _loadedOnce);
  }

  @override
  void dispose() {
    _uploader.removeListener(_onUpload);
    _retry?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  /// A live episode reached the DB: refresh (debounced) while visible.
  void _onUpload() {
    if (_uploader.sent == _sentSeen) return;
    _sentSeen = _uploader.sent;
    if (!widget.active || !_loadedOnce) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500),
        () => _load(quiet: true));
  }

  Future<void> _load({bool quiet = false}) async {
    if (_loading) return;
    _retry?.cancel();
    setState(() {
      _loading = true;
      if (!quiet) _error = null;
    });
    try {
      final h = await api.health();
      final date = _date ?? h.latestDate ?? _today();
      if (h.isEmpty) {
        if (!mounted) return;
        setState(() {
          _health = h;
          _date = date;
          _error = null;
          _loadedOnce = true;
        });
        return;
      }
      // Future.wait handles every error (no uncaught async errors).
      final res = await Future.wait<Object>([
        api.peopleByDate(date),
        api.activitiesByDate(date),
        api.videos(),
        api.recent(limit: 8),
        api.maxDay(),
      ]);
      final p = res[0] as int;
      final s = res[1] as List<ActivityStat>;
      final vids = res[2] as List<VideoInfo>;
      final r = res[3] as List<ActivityRecord>;
      final m = res[4] as MaxActivityDay;
      final videoId = vids.any((v) => v.id == _videoId)
          ? _videoId
          : (vids.isEmpty ? null : vids.first.id);
      final videoStats = videoId == null
          ? const <ActivityStat>[]
          : await api.activitiesByVideo(videoId);
      if (!mounted) return;
      setState(() {
        _health = h;
        _date = date;
        _people = p;
        _stats = s;
        _videos = vids;
        _videoId = videoId;
        _videoStats = videoStats;
        _recent = r;
        _maxDay = m;
        _error = null;
        _loadedOnce = true;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (widget.active) {
        _retry = Timer(const Duration(seconds: 5), () => _load(quiet: true));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  void _setDate(DateTime d) {
    _date = DateTime(d.year, d.month, d.day);
    _load(quiet: true);
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? _today(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) _setDate(d);
  }

  Future<void> _selectVideo(int? id) async {
    if (id == null) return;
    setState(() => _videoId = id);
    try {
      final s = await api.activitiesByVideo(id);
      if (mounted) setState(() => _videoStats = s);
    } on ApiException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _demo(bool load) async {
    try {
      if (load) {
        final n = await api.seedDemo();
        _snack('Loaded $n demo activities (last 7 days).');
      } else {
        final n = await api.deleteDemo();
        _snack('Removed $n demo videos. Live data is kept.');
      }
      _date = null; // jump to the newest day with data
      _load(quiet: true);
    } on ApiException catch (e) {
      _snack(e.message);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final err = _error;
    if (err != null && (!_loadedOnce || (_health?.isEmpty ?? true))) {
      return ApiErrorView(error: err, onRetry: _load);
    }
    final h = _health;
    if (h == null) {
      // Nothing before the section is first opened (no offstage animation).
      return _loading
          ? const Center(child: CircularProgressIndicator())
          : const SizedBox.shrink();
    }
    if (h.isEmpty) return _emptyView();
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 1200 ? 3 : (c.maxWidth >= 760 ? 2 : 1);
      return CustomScrollView(slivers: [
        SliverToBoxAdapter(child: _header()),
        if (err != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Card(
                color: Colors.orange.shade900,
                child: ListTile(
                  leading: const Icon(Icons.cloud_off, color: Colors.white),
                  title: Text('Showing old data: ${err.message}',
                      style: const TextStyle(color: Colors.white)),
                ),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisExtent: 290,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
            ),
            delegate: SliverChildListDelegate([
              _peopleCard(h),
              _activitiesCard(),
              _videoCard(),
              _recentCard(),
              _maxDayCard(),
              _allCard(h),
            ]),
          ),
        ),
      ]);
    });
  }

  Widget _header() {
    final d = _date ?? _today();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Previous day',
            onPressed: () => _setDate(d.subtract(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_left),
          ),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_month, size: 18),
            label: Text(apiDate(d)),
          ),
          IconButton(
            tooltip: 'Next day',
            onPressed: () => _setDate(d.add(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_right),
          ),
          TextButton(
              onPressed: () => _setDate(_today()), child: const Text('Today')),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : () => _load(quiet: true),
            icon: _loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
          PopupMenuButton<bool>(
            tooltip: 'Demo data',
            icon: const Icon(Icons.science_outlined),
            onSelected: _demo,
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: true, child: Text('Load demo data (7 days)')),
              PopupMenuItem(
                  value: false,
                  enabled: _health?.hasDemo ?? false,
                  child: const Text('Remove demo data')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emptyView() => StartProcessHint(
        icon: Icons.inbox,
        title: 'No activity records yet',
        topic: ApiService.instance.baseUrl,
        message: 'Live activity is saved automatically while YOLO (or Mock '
            'Data) publishes /person_activity. Or load 7 days of demo data '
            'to try the dashboard now.',
        providers: const ['rosbridge', 'mock'],
        onDark: false,
        footer: Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: () => _demo(true),
            icon: const Icon(Icons.science),
            label: const Text('Load demo data'),
          ),
          TextButton.icon(
            onPressed: () => _load(quiet: true),
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh'),
          ),
        ]),
      );

  String get _dateLabel => apiDate(_date ?? _today());

  Widget _peopleCard(ApiHealth h) => DashboardCard(
        title: 'People on $_dateLabel',
        icon: Icons.groups,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BigStat('$_people', 'unique people detected'),
            const SizedBox(height: 16),
            Text('${h.totalPeople} people in the whole database'),
          ],
        ),
      );

  Widget _activitiesCard() {
    final total = _stats.fold<int>(0, (t, s) => t + s.count);
    return DashboardCard(
      title: 'Activities on $_dateLabel',
      icon: Icons.bar_chart,
      trailing: Text('$total total'),
      child: total == 0
          ? const Center(child: Text('No activities on this day.'))
          : ActivityBarChart(_stats),
    );
  }

  Widget _videoCard() => DashboardCard(
        title: 'Activities by video',
        icon: Icons.video_library,
        child: _videos.isEmpty
            ? const Center(child: Text('No videos.'))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                DropdownButton<int>(
                  isExpanded: true,
                  value: _videoId,
                  onChanged: _selectVideo,
                  items: [
                    for (final v in _videos)
                      DropdownMenuItem(
                        value: v.id,
                        child: Text(
                            '${v.name}  (${v.activityCount})',
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(child: ActivityPieChart(_videoStats)),
              ]),
      );

  Widget _recentCard() => DashboardCard(
        title: 'Recent activity',
        icon: Icons.history,
        child: _recent.isEmpty
            ? const Center(child: Text('Nothing yet.'))
            : ListView(children: [
                for (final r in _recent)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(ActivityStyle.of(r.activityType).icon,
                        color: ActivityStyle.of(r.activityType).color),
                    title: Text('${r.activityType} · person ${r.personId}'),
                    subtitle: Text(
                        '${r.buildingName} · ${apiDate(r.date)} ${r.startLabel}'
                        ' · ${r.durationSec.toStringAsFixed(1)} s',
                        overflow: TextOverflow.ellipsis),
                    trailing: r.alerted
                        ? const Icon(Icons.warning_amber,
                            color: Colors.redAccent)
                        : null,
                  ),
              ]),
      );

  Widget _maxDayCard() {
    final m = _maxDay;
    final d = m?.date;
    return DashboardCard(
      title: 'Busiest day',
      icon: Icons.emoji_events,
      child: d == null
          ? const Center(child: Text('No data.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BigStat(apiDate(d), '${m!.count} activities'),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => _setDate(d),
                  icon: const Icon(Icons.today),
                  label: const Text('Show this day'),
                ),
              ],
            ),
    );
  }

  Widget _allCard(ApiHealth h) => DashboardCard(
        title: 'All records',
        icon: Icons.storage,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            BigStat('${h.totalActivities}', 'activities in PostgreSQL'),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (h.hasLive)
                const Chip(
                    avatar: Icon(Icons.sensors, size: 16),
                    label: Text('Live data')),
              if (h.hasDemo)
                const Chip(
                    avatar: Icon(Icons.science, size: 16),
                    label: Text('Demo data')),
            ]),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: () => AppNavigation.instance.setDbTab(1),
              icon: const Icon(Icons.table_rows),
              label: const Text('Open Activity Records'),
            ),
          ],
        ),
      );
}
