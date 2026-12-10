// ignore_for_file: file_names
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/gps_service.dart';
import '../../../services/gps_sync_service.dart';
import '../../../services/hybrid_tracking_service.dart';
import '../../../utils/philippine_time.dart';
import '../../../widgets/admin_layout.dart';
import '../../../widgets/app_shell.dart';
import '../../../widgets/hybrid_sync_details.dart';

class SyncLogs extends StatefulWidget {
  const SyncLogs({super.key, this.loadLogs});
  final Future<ApiRow> Function(int page)? loadLogs;

  @override
  State<SyncLogs> createState() => _SyncLogsState();
}

class _SyncLogsState extends State<SyncLogs>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final TabController _tabs;
  int _selectedTab = 0;
  final _search = TextEditingController();
  Timer? _timer;
  Timer? _debounce;
  bool _visible = true;
  bool _loading = true;
  bool _inFlight = false;
  bool _reload = false;
  String? _error;
  String? _method;
  String? _status;
  int _page = 1;
  int _lastPage = 1;
  int _version = 0;
  List<ApiRow> _rows = [];
  Future<List<ApiRow>>? _uploads;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_onTabChanged);
    if (widget.loadLogs == null) _uploads = _loadUploads();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && _visible && ModalRoute.of(context)?.isCurrent != false) {
        _refreshUploads();
        _load();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible && mounted && ModalRoute.of(context)?.isCurrent != false) {
      _refreshUploads();
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _debounce?.cancel();
    _search.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_selectedTab != _tabs.index) {
      setState(() => _selectedTab = _tabs.index);
    }
  }

  void _change({int page = 1}) {
    _version++;
    setState(() {
      _page = page;
      _loading = true;
      _rows = [];
      _error = null;
    });
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (_inFlight) {
      _reload = _reload || _loading;
      return;
    }
    _inFlight = true;
    final version = _version;
    try {
      final result =
          await (widget.loadLogs?.call(_page) ??
              HybridTrackingService.sessions(
                page: _page,
                search: _search.text.trim(),
                method: _method,
                status: _status,
              ));
      if (!mounted || version != _version) return;
      setState(() {
        _rows = apiRows(result['data']);
        _lastPage = int.tryParse('${result['last_page']}') ?? 1;
        _error = null;
      });
    } catch (error) {
      if (!mounted || version != _version) return;
      setState(() {
        if (error is GpsAccessException) _rows = [];
        _error = error.toString();
      });
    } finally {
      _inFlight = false;
      if (mounted && version == _version) setState(() => _loading = false);
      if (_reload) {
        _reload = false;
        _load();
      }
    }
  }

  bool _loadingUploads = false;

  void _refreshUploads() {
    if (widget.loadLogs == null && !_loadingUploads) {
      setState(() => _uploads = _loadUploads());
    }
  }

  Future<List<ApiRow>> _loadUploads() async {
    _loadingUploads = true;
    try {
      final results = await Future.wait([
        GpsSyncService.getLogs(1, summary: true),
        GpsSyncService.getLogs(
          1,
          summary: true,
          uploadSource: 'recovered_lora',
        ),
      ]);
      final rows = {
        for (final result in results.reversed)
          for (final row in apiRows(result['data']))
            if (row['id'] != null) row['id']: row,
      }.values.toList();
      rows.addAll(
        apiRows(
          results.first['data'],
        ).where((row) => row['id'] == null && row['transfer'] is Map),
      );
      return rows;
    } finally {
      _loadingUploads = false;
    }
  }

  Widget _savedUploads(AsyncSnapshot<List<ApiRow>> snapshot) {
    if (_uploads == null) return const Text('No matching GPS uploads.');
    if (snapshot.hasError) {
      return const Text('Saved GPS uploads could not be loaded.');
    }
    if (!snapshot.hasData) return const LinearProgressIndicator();
    final search = _search.text.trim().toLowerCase();
    final rows = snapshot.requireData.where((row) {
      final vehicle = apiRow(row['vehicle']);
      return [
        vehicle['name'],
        vehicle['plate_no'],
        row['driver_name'],
      ].any((value) => '${value ?? ''}'.toLowerCase().contains(search));
    }).toList();
    if (rows.isEmpty) return const Text('No matching GPS uploads.');
    return Column(
      children: [
        for (final row in rows)
          Card(
            child: ListTile(
              title: Text(
                [
                  syncValue(
                    apiRow(row['vehicle'])['name'],
                    'Unassigned vehicle',
                  ),
                  if (apiRow(row['vehicle'])['plate_no'] case final plate?)
                    '$plate',
                ].join(' · '),
              ),
              subtitle: Text(
                [
                  'Campus: ${syncValue(row['campus_name'], 'Unassigned')}',
                  'Driver: ${syncValue(row['driver_name'], 'Unassigned')}',
                  'Last upload: ${formatPhilippineTimestamp((row['received_at'] ?? row['created_at'])?.toString(), naiveTimestampIsUtc: true) ?? 'Unavailable'}',
                  switch (row['upload_source']) {
                    'recovered_lora' => 'Recovered via LoRa',
                    'recovered_lte' => 'Recovered via LTE',
                    'live_lte' => 'Live LTE',
                    _ =>
                      row['id'] == null
                          ? 'Awaiting GPS upload'
                          : 'Delivery method unavailable',
                  },
                  if (row['transfer'] case final Map transfer)
                    'Last gateway report: ${switch (transfer['state']) {
                          'receiving' => 'Receiving data',
                          'waiting_for_connection' => 'Waiting for internet',
                          'upload_delayed' => 'Upload delayed',
                          'needs_review' => 'Needs review',
                          'uploaded' => 'Uploaded',
                          _ => 'Unavailable',
                        }} · ${syncValue(transfer['pending_count'])} pending'
                        '\nReported: ${formatPhilippineTimestamp(transfer['reported_at']?.toString(), naiveTimestampIsUtc: true) ?? 'Unavailable'}',
                ].join('\n'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _filter(
    String label,
    String? value,
    Map<String, String> options,
    ValueChanged<String?> change,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: value ?? '',
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: '', child: Text('All $label')),
        for (final item in options.entries)
          if (item.key.isNotEmpty)
            DropdownMenuItem(
              value: item.key,
              child: Text(item.value, overflow: TextOverflow.ellipsis),
            ),
      ],
      onChanged: (value) {
        change(value == '' ? null : value);
        _change();
      },
    ),
  );

  @override
  Widget build(BuildContext context) => AppShell(
    currentRoute: '/sync-logs',
    child: AdminPageScaffold(
      title: 'Sync Logs',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            borderRadius: 0,
            child: AdminTabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: 'Sync Sessions'),
                Tab(text: 'Saved GPS Uploads'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 270,
                child: TextField(
                  controller: _search,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Search vehicle, plate or driver',
                    counterText: '',
                  ),
                  onChanged: (_) {
                    _debounce?.cancel();
                    _debounce = Timer(
                      const Duration(milliseconds: 350),
                      _change,
                    );
                  },
                ),
              ),
              if (_selectedTab == 0) ...[
                _filter(
                  'methods',
                  _method,
                  syncMethods,
                  (value) => _method = value,
                ),
                _filter(
                  'statuses',
                  _status,
                  syncStatuses,
                  (value) => _status = value,
                ),
              ],
              IconButton(
                tooltip: 'Refresh sync logs',
                onPressed: () {
                  if (_selectedTab == 0) {
                    _load();
                  } else {
                    _refreshUploads();
                  }
                },
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<ApiRow>>(
              future: _uploads,
              builder: (context, snapshot) => TabBarView(
                controller: _tabs,
                children: [
                  _sessions(),
                  SingleChildScrollView(
                    key: const PageStorageKey('sync-uploads'),
                    child: _savedUploads(snapshot),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _sessions() => SingleChildScrollView(
    key: const PageStorageKey('sync-sessions'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_loading && _error == null && _rows.isEmpty)
          const Text('No synchronization sessions found.'),
        if (_rows.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              dataRowMinHeight: 56,
              dataRowMaxHeight: 100,
              columns: const [
                DataColumn(label: Text('Vehicle / Driver')),
                DataColumn(label: Text('Method')),
                DataColumn(label: Text('Records')),
                DataColumn(label: Text('Status')),
                DataColumn(label: Text('Action')),
              ],
              rows: [
                for (final row in _rows)
                  DataRow(
                    cells: [
                      DataCell(
                        Text(
                          '${syncValue(row['vehicle_name'], 'Unknown vehicle')} / ${syncValue(row['plate_no'])}\n${syncDrivers(row)}',
                        ),
                      ),
                      DataCell(Text(syncMethod(row['method']))),
                      DataCell(
                        Text(
                          '${syncValue(row['acknowledged'])}/${syncValue(row['total'])}',
                        ),
                      ),
                      DataCell(Text(syncStatus(row['status']))),
                      DataCell(
                        TextButton(
                          onPressed: row['id'] == null
                              ? null
                              : () => showDialog<void>(
                                  context: context,
                                  builder: (_) => HybridSyncDetails(
                                    session: '${row['id']}',
                                  ),
                                ),
                          child: const Text('View Details'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        SyncPagination(
          page: _page,
          lastPage: _lastPage,
          onChange: _loading ? null : (page) => _change(page: page),
        ),
      ],
    ),
  );
}
