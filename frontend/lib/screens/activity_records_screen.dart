import 'dart:async';
import 'package:flutter/material.dart';
import '../models/analytics.dart';
import '../services/activity_uploader.dart';
import '../services/api_service.dart';
import '../utils/activity_style.dart';
import '../widgets/api_widgets.dart';

/// Activity Records (Step 12): every row in PostgreSQL as a table, with
/// search, activity / alert / date filters and server-side pagination.
class ActivityRecordsScreen extends StatefulWidget {
  final bool active;
  const ActivityRecordsScreen({super.key, this.active = true});

  @override
  State<ActivityRecordsScreen> createState() => _ActivityRecordsScreenState();
}

class _ActivityRecordsScreenState extends State<ActivityRecordsScreen> {
  static const pageSizes = [25, 50, 100];
  static const _labels = ['Walking', 'Running', 'Staying'];

  final _search = TextEditingController();
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _uploader = ActivityUploader.instance;
  Timer? _debounce;
  Timer? _retry;
  int _sentSeen = 0;

  String? _activity;
  bool _alertsOnly = false;
  DateTime? _date;
  int _page = 0;
  int _pageSize = 25;

  RecordPage? _data;
  ApiException? _error;
  bool _loading = false;
  int _request = 0; // ignore answers to older requests

  @override
  void initState() {
    super.initState();
    _sentSeen = _uploader.sent;
    _uploader.addListener(_onUpload);
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(ActivityRecordsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    _uploader.removeListener(_onUpload);
    _debounce?.cancel();
    _retry?.cancel();
    _search.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  /// New live rows appear at the top: refresh only when page 1 is shown.
  void _onUpload() {
    if (_uploader.sent == _sentSeen) return;
    _sentSeen = _uploader.sent;
    if (!widget.active || _page != 0 || _data == null) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), _load);
  }

  Future<void> _load() async {
    _retry?.cancel();
    final id = ++_request;
    setState(() => _loading = true);
    try {
      final page = await ApiService.instance.activities(
        search: _search.text,
        activity: _activity,
        date: _date,
        alerted: _alertsOnly ? true : null,
        limit: _pageSize,
        offset: _page * _pageSize,
      );
      if (!mounted || id != _request) return;
      // The last page can vanish (e.g. demo data removed): step back.
      if (page.items.isEmpty && _page > 0 && page.total > 0) {
        _page = (page.total - 1) ~/ _pageSize;
        await _load();
        return;
      }
      setState(() {
        _data = page;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted || id != _request) return;
      setState(() => _error = e);
      if (widget.active) _retry = Timer(const Duration(seconds: 5), _load);
    } finally {
      if (mounted && id == _request) setState(() => _loading = false);
    }
  }

  /// Any filter change starts again at page 1.
  void _refilter(VoidCallback change) {
    setState(change);
    _page = 0;
    _load();
  }

  void _onSearchChanged(String _) {
    setState(() {}); // show/hide the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _page = 0;
      _load();
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) _refilter(() => _date = d);
  }

  void _goTo(int page) {
    setState(() => _page = page);
    _load();
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final err = _error;
    if (err != null && _data == null) {
      return ApiErrorView(error: err, onRetry: _load);
    }
    return Column(children: [
      _filters(),
      if (err != null)
        Container(
          width: double.infinity,
          color: Colors.orange.shade900,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text('Showing old data: ${err.message}',
              style: const TextStyle(color: Colors.white)),
        ),
      if (_loading) const LinearProgressIndicator(minHeight: 2),
      Expanded(child: _table()),
      const Divider(height: 1),
      _pager(),
    ]);
  }

  Widget _filters() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                controller: _search,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Person ID, building or video',
                  border: const OutlineInputBorder(),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () => _refilter(_search.clear),
                        ),
                ),
              ),
            ),
            ChoiceChip(
              label: const Text('All'),
              selected: _activity == null,
              onSelected: (_) => _refilter(() => _activity = null),
            ),
            for (final l in _labels)
              ChoiceChip(
                avatar: Icon(ActivityStyle.of(l).icon,
                    size: 16, color: ActivityStyle.of(l).color),
                label: Text(l),
                selected: _activity == l,
                onSelected: (_) => _refilter(() => _activity = l),
              ),
            FilterChip(
              avatar: const Icon(Icons.warning_amber, size: 16),
              label: const Text('Alerts only'),
              selected: _alertsOnly,
              onSelected: (v) => _refilter(() => _alertsOnly = v),
            ),
            _date == null
                ? OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month, size: 18),
                    label: const Text('Any date'),
                  )
                : InputChip(
                    avatar: const Icon(Icons.calendar_month, size: 16),
                    label: Text(apiDate(_date!)),
                    onPressed: _pickDate,
                    onDeleted: () => _refilter(() => _date = null),
                  ),
          ],
        ),
      );

  Widget _table() {
    final rows = _data?.items ?? const <ActivityRecord>[];
    if (_data != null && rows.isEmpty) {
      return const Center(child: Text('No records match these filters.'));
    }
    return Scrollbar(
      controller: _vertical,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _vertical,
        child: Scrollbar(
          controller: _horizontal,
          thumbVisibility: true,
          notificationPredicate: (n) => n.depth == 0,
          child: SingleChildScrollView(
            controller: _horizontal,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: DataTable(
              headingRowHeight: 40,
              dataRowMinHeight: 36,
              dataRowMaxHeight: 40,
              columnSpacing: 28,
              columns: const [
                DataColumn(label: Text('ID'), numeric: true),
                DataColumn(label: Text('Person ID'), numeric: true),
                DataColumn(label: Text('Activity')),
                DataColumn(label: Text('Building')),
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Start')),
                DataColumn(label: Text('Duration (s)'), numeric: true),
                DataColumn(label: Text('Video / source')),
                DataColumn(label: Text('Alert')),
              ],
              rows: [
                for (final r in rows)
                  DataRow(cells: [
                    DataCell(Text('${r.id}')),
                    DataCell(Text('${r.personId}')),
                    DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(ActivityStyle.of(r.activityType).icon,
                          size: 16,
                          color: ActivityStyle.of(r.activityType).color),
                      const SizedBox(width: 6),
                      Text(r.activityType),
                    ])),
                    DataCell(Text(r.buildingName)),
                    DataCell(Text(apiDate(r.date))),
                    DataCell(Tooltip(
                      message: r.isLive
                          ? 'Time of day (live)'
                          : 'Offset into the video',
                      child: Text(r.startLabel),
                    )),
                    DataCell(Text(r.durationSec.toStringAsFixed(1))),
                    DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(r.isLive ? Icons.sensors : Icons.movie,
                          size: 16, color: Theme.of(context).colorScheme.outline),
                      const SizedBox(width: 6),
                      Text(r.videoName),
                    ])),
                    DataCell(r.alerted
                        ? const Icon(Icons.warning_amber,
                            color: Colors.redAccent, size: 18)
                        : const SizedBox.shrink()),
                  ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pager() {
    final d = _data;
    final total = d?.total ?? 0;
    final first = total == 0 ? 0 : _page * _pageSize + 1;
    final last = (_page * _pageSize + (d?.items.length ?? 0));
    final lastPage = total == 0 ? 0 : (total - 1) ~/ _pageSize;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          const Text('Rows per page'),
          DropdownButton<int>(
            value: _pageSize,
            underline: const SizedBox.shrink(),
            items: [
              for (final n in pageSizes)
                DropdownMenuItem(value: n, child: Text('$n')),
            ],
            onChanged: (n) {
              if (n != null) _refilter(() => _pageSize = n);
            },
          ),
          const SizedBox(width: 12),
          Text('$first–$last of $total'),
          IconButton(
            tooltip: 'First page',
            onPressed: _page > 0 ? () => _goTo(0) : null,
            icon: const Icon(Icons.first_page),
          ),
          IconButton(
            tooltip: 'Previous page',
            onPressed: _page > 0 ? () => _goTo(_page - 1) : null,
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: 'Next page',
            onPressed: _page < lastPage ? () => _goTo(_page + 1) : null,
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    );
  }
}
