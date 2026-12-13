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

String? _vehicleLabel(Object? metadata, Object? id) {
  if (id == null) return null;
  final vehicle = apiRow(metadata);
  final name = [
    vehicle['name'],
    vehicle['plate_no'],
  ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
  return name.isEmpty ? '#$id' : name;
}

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
  Future<GpsUploadSummaries>? _uploads;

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

  Future<GpsUploadSummaries> _loadUploads() async {
    _loadingUploads = true;
    try {
      return await GpsSyncService.getUploadSummaries();
    } finally {
      _loadingUploads = false;
    }
  }

  void _openGpsReceipts({ApiRow? row}) {
    final device = apiRow(row?['device']);
    showDialog<void>(
      context: context,
      builder: (_) => _GpsReceiptsDialog(
        deviceRegistryId: int.tryParse(
          '${row?['device_registry_id'] ?? device['id']}',
        ),
        vehicleId: int.tryParse('${row?['vehicle_id']}'),
      ),
    );
  }

  String _uploadLabel(ApiRow row) {
    final current = _vehicleLabel(row['vehicle'], row['current_vehicle_id']);
    if (current != null) return 'Current vehicle: $current';
    final stored = _vehicleLabel(row['recorded_vehicle'], row['vehicle_id']);
    if (stored != null) return 'Stored vehicle: $stored';

    final device = apiRow(row['device']);
    if (device['device_id'] case final id?) return 'Device $id';
    final registryId = row['device_registry_id'] ?? device['id'];
    return registryId == null ? 'GPS upload' : 'Device registry #$registryId';
  }

  Widget _savedUploads(AsyncSnapshot<GpsUploadSummaries> snapshot) {
    if (_uploads == null) return const Text('No matching GPS uploads.');
    if (snapshot.connectionState != ConnectionState.done) {
      return const LinearProgressIndicator();
    }
    if (snapshot.error is GpsAccessException) {
      return const Text('GPS access denied. Please log in again.');
    }
    if (snapshot.hasError) {
      return const Text('Saved GPS uploads could not be loaded.');
    }
    final result = snapshot.requireData;
    final search = _search.text.trim().toLowerCase();
    final rows = result.rows.where((row) {
      final vehicle = apiRow(row['recorded_vehicle']);
      final device = apiRow(row['device']);
      return [
        _uploadLabel(row),
        vehicle['name'],
        vehicle['plate_no'],
        row['vehicle_id'],
        row['current_vehicle_id'],
        device['device_id'],
        row['device_registry_id'],
        row['driver_name'],
      ].any((value) => '${value ?? ''}'.toLowerCase().contains(search));
    }).toList();
    return Column(
      children: [
        if (result.failedSummaries > 0) ...[
          Text(
            result.failedSummaries == 2
                ? 'Saved GPS upload summaries could not be loaded.'
                : 'Some GPS upload summaries could not be loaded.',
          ),
          TextButton(
            onPressed: () => _openGpsReceipts(),
            child: const Text('Browse GPS receipts'),
          ),
        ],
        if (rows.isEmpty && result.failedSummaries < 2)
          const Text('No matching GPS uploads.'),
        for (final row in rows)
          Card(
            child: ListTile(
              title: Text(_uploadLabel(row)),
              trailing: IconButton(
                tooltip: 'View GPS receipts',
                icon: const Icon(Icons.receipt_long_outlined),
                onPressed: () => _openGpsReceipts(row: row),
              ),
              subtitle: Text(
                [
                  'Campus: ${syncValue(row['campus_name'])}',
                  'Driver: ${syncValue(row['driver_name'])}',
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
                  decoration: InputDecoration(
                    labelText: 'Search vehicle, plate or driver',
                    counterText: '',
                    suffixIcon: _selectedTab == 1
                        ? const Tooltip(
                            message: 'Searches the GPS upload summary by '
                                'current or stored vehicle, device, or driver.',
                            child: Icon(Icons.info_outline),
                          )
                        : null,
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
            child: FutureBuilder<GpsUploadSummaries>(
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

class _GpsReceiptsDialog extends StatefulWidget {
  const _GpsReceiptsDialog({this.deviceRegistryId, this.vehicleId});

  final int? deviceRegistryId;
  final int? vehicleId;

  @override
  State<_GpsReceiptsDialog> createState() => _GpsReceiptsDialogState();
}

class _GpsReceiptsDialogState extends State<_GpsReceiptsDialog> {
  int _page = 1;
  late Future<ApiRow> _receipts = _loadPage(_page);

  Future<ApiRow> _loadPage(int page) => GpsSyncService.getLogs(
    page,
    deviceRegistryId: widget.deviceRegistryId,
    vehicleId: widget.deviceRegistryId == null ? widget.vehicleId : null,
  );

  void _changePage(int page) => setState(() {
    _page = page;
    _receipts = _loadPage(page);
  });

  Widget _receipt(ApiRow row) {
    final device = apiRow(row['device']);
    final registryId = row['device_registry_id'] ?? device['id'];
    final storedId = row['vehicle_id'];
    final currentId = row['current_vehicle_id'];
    final stored = _vehicleLabel(row['recorded_vehicle'], storedId);
    final current = _vehicleLabel(row['vehicle'], currentId);
    final differentAssignment =
        storedId != null && currentId != null && '$storedId' != '$currentId';
    return ListTile(
      title: SelectableText(
        'Record ID: ${syncValue(row['record_id'], 'Not recorded')}',
      ),
      subtitle: Text(
        [
          'GPS captured: ${syncTime(row['captured_at'] ?? row['recorded_at'])}',
          'Server received: ${syncTime(row['received_at'])}',
          'Upload source: ${syncSource(row['upload_source'])}',
          if (device['device_id'] != null || registryId != null)
            'Device: ${syncValue(device['device_id'], 'Registry #$registryId')}',
          'Stored vehicle: ${stored ?? 'Not recorded'}',
          if (current != null && (differentAssignment || storedId == null))
            'Current assignment: $current'
                '${differentAssignment ? ' (differs from stored vehicle)' : ''}',
        ].join('\n'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 640,
      height: 570,
      child: Column(
        children: [
          ListTile(
            title: const Text('GPS receipts'),
            subtitle: widget.deviceRegistryId != null
                ? const Text('Filtered by tracker, across stored vehicles.')
                : widget.vehicleId != null
                ? Text(
                    'Vehicle #${widget.vehicleId} filter uses current tracker '
                    'assignments. Receipts without a tracker use the stored vehicle.',
                  )
                : null,
            trailing: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Expanded(
            child: FutureBuilder<ApiRow>(
              future: _receipts,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          snapshot.error is GpsAccessException
                              ? 'GPS access denied. Please log in again.'
                              : 'GPS receipts could not be loaded.',
                        ),
                        TextButton(
                          onPressed: () => _changePage(_page),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }
                final data = snapshot.requireData;
                final rows = apiRows(data['data']);
                return Column(
                  children: [
                    Expanded(
                      child: rows.isEmpty
                          ? const Center(child: Text('No GPS receipts found.'))
                          : ListView.builder(
                              key: ValueKey(_page),
                              itemCount: rows.length,
                              itemBuilder: (context, index) =>
                                  _receipt(rows[index]),
                            ),
                    ),
                    SyncPagination(
                      page: _page,
                      lastPage: int.tryParse('${data['last_page']}') ?? 1,
                      onChange: _changePage,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
