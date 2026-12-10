import 'package:flutter/material.dart';

import '../../../services/hybrid_tracking_service.dart';
import '../../../services/vehicle_service.dart';
import '../../../utils/philippine_time.dart';
import '../../../widgets/recorded_trip_route.dart';

class UnknownTravels extends StatefulWidget {
  const UnknownTravels({super.key});

  @override
  State<UnknownTravels> createState() => _UnknownTravelsState();
}

class _UnknownTravelsState extends State<UnknownTravels>
    with AutomaticKeepAliveClientMixin {
  DateTime _date = DateTime.now().toUtc().add(const Duration(hours: 8));
  late Future<List<ApiRow>> _vehicles = _loadVehicles();
  late Future<List<ApiRow>> _records = _loadRecords();

  @override
  bool get wantKeepAlive => true;

  String get _day => _date.toIso8601String().substring(0, 10);

  Future<List<ApiRow>> _loadVehicles() async {
    final vehicles = <ApiRow>[];
    var lastPage = 1;
    for (var page = 1; page <= lastPage; page++) {
      final response = await VehicleService.getVehicles(
        page: page,
        perPage: 50,
      );
      vehicles.addAll(
        apiRows(response is List ? response : apiRow(response)['data']),
      );
      lastPage = int.tryParse('${apiRow(response)['last_page']}') ?? 1;
    }
    return vehicles
        .where((row) => int.tryParse('${row['id']}') != null)
        .toList();
  }

  Future<List<ApiRow>> _loadRecords() async {
    final day = _day;
    final vehicles = await _vehicles;
    final rows = <ApiRow>[];
    for (var offset = 0; offset < vehicles.length; offset += 4) {
      final results = await Future.wait(
        vehicles.skip(offset).take(4).map((vehicle) async {
          final result = await HybridTrackingService.get(
            'gps/vehicles/${vehicle['id']}/unknown-travels',
            {'date': day},
          );
          return [
            for (final row in apiRows(result['data']))
              if (row['classification'] == 'unauthorized_travel')
                {...row, 'vehicle': vehicle},
          ];
        }),
      );
      rows.addAll(results.expand((result) => result));
    }
    rows.sort((a, b) => (_firstFix(b) ?? '').compareTo(_firstFix(a) ?? ''));
    return rows;
  }

  String? _firstFix(ApiRow row) {
    final point = apiRows(apiRow(row['route'])['points']).firstOrNull;
    return (point?['captured_at'] ?? point?['recorded_at'])?.toString();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (date == null || !mounted) return;
    setState(() {
      _date = date;
      _records = _loadRecords();
    });
  }

  void _refresh() => setState(() {
    _vehicles = _loadVehicles();
    _records = _loadRecords();
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Recorded movement',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('$_day PHT'),
            ),
            IconButton(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh recorded movement',
            ),
          ],
        ),
        FutureBuilder<List<ApiRow>>(
          future: _records,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return const Text('Recorded movement could not be loaded.');
            }
            final rows = snapshot.data ?? const [];
            if (rows.isEmpty) {
              return const Text('No unknown travel recorded for this date.');
            }
            return Column(
              children: [
                for (final row in rows)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.route_outlined),
                      title: Text(
                        [
                          apiRow(row['vehicle'])['name'] ?? 'Vehicle',
                          ?apiRow(row['vehicle'])['plate_no'],
                        ].join(' · '),
                      ),
                      subtitle: Text(
                        formatPhilippineTimestamp(
                              _firstFix(row),
                              naiveTimestampIsUtc: true,
                            ) ??
                            'GPS capture time unavailable',
                      ),
                      trailing: const Chip(label: Text('Unknown Travel')),
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (_) => AlertDialog(
                          title: const Text('Unknown Travel'),
                          scrollable: true,
                          content: SizedBox(
                            width: 650,
                            child: RecordedRouteMap(
                              legs: [apiRow(row['route'])],
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
