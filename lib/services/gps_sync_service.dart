import 'dart:convert';
import '../pages/services/auth_service.dart';
import 'api_reads.dart';
import 'gps_service.dart';
import 'api_config.dart';
import 'coordinator_assignment_service.dart';
import 'vehicle_service.dart';
import 'device_service.dart';

typedef GpsUploadSummaries = ({
  List<Map<String, dynamic>> rows,
  int failedSummaries,
});

class GpsSyncService {
  static String _name(dynamic value) {
    if (value is! Map) return '';
    final direct = [value['name'], value['full_name'], value['title']]
        .whereType<String>()
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .firstOrNull;
    return direct ??
        [value['first_name'], value['last_name']]
            .whereType<String>()
            .join(' ')
            .trim();
  }

  static String? _vehicleId(Map value) {
    final nested = value['vehicle'];
    final id = value['vehicle_id'] ?? (nested is Map ? nested['id'] : null);
    return id == null ? null : int.tryParse('$id')?.toString();
  }

  static Future<Map<String, dynamic>> getLogs(
    int page, {
    bool summary = false,
    int? vehicleId,
    int? deviceRegistryId,
    String? uploadSource,
  }) async {
    final token = await _sessionToken();
    final body = await _fetchLogs(
      page,
      token,
      summary: summary,
      vehicleId: vehicleId,
      deviceRegistryId: deviceRegistryId,
      uploadSource: uploadSource,
    );
    body['data'] = await _enrichRows(_rows(body), token);
    return body;
  }

  static Future<GpsUploadSummaries> getUploadSummaries() async {
    final token = await _sessionToken();
    Future<Map<String, dynamic>?> fetch({String? source}) async {
      try {
        return await _fetchLogs(1, token, summary: true, uploadSource: source);
      } on GpsAccessException {
        rethrow;
      } catch (_) {
        // A failed summary does not invalidate the other summary.
        return null;
      }
    }

    final results = await Future.wait([
      fetch(),
      fetch(source: 'recovered_lora'),
    ], eagerError: true);
    await _checkSession(token);

    final rows = {
      for (final result in results.reversed)
        for (final row in _rows(result))
          if (row['id'] != null) row['id']: row,
    }.values.toList();
    rows.addAll(
      _rows(results.first)
          .where((row) => row['id'] == null && row['transfer'] is Map),
    );
    return (
      rows: await _enrichRows(rows, token),
      failedSummaries: results.where((result) => result == null).length,
    );
  }

  static Future<String> _sessionToken() async {
    final token = await AuthService.getToken();
    if (token == null || token.isEmpty) {
      throw const GpsAccessException('Please log in again.');
    }
    return token;
  }

  static Future<void> _checkSession(String token) async {
    if (await AuthService.getToken() != token) {
      throw const GpsAccessException('GPS access denied. Please log in again.');
    }
  }

  static Future<Map<String, dynamic>> _fetchLogs(
    int page,
    String token, {
    required bool summary,
    int? vehicleId,
    int? deviceRegistryId,
    String? uploadSource,
  }) async {
    await _checkSession(token);
    final response = await ApiReads.get(
      ApiConfig.apiUri(
        'gps/sync-logs',
        queryParameters: {
          'page': '$page',
          if (summary) 'summary': '1',
          'upload_source': ?uploadSource,
          if (vehicleId != null) 'vehicle_id': '$vehicleId',
          if (deviceRegistryId != null)
            'device_registry_id': '$deviceRegistryId',
        },
      ),
      headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
    );
    await _checkSession(token);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const GpsAccessException('GPS access denied. Please log in again.');
    }
    if (response.statusCode != 200) {
      throw Exception(
        'Unable to load GPS sync records (${response.statusCode}).',
      );
    }
    final body = jsonDecode(response.body);
    if (body is! Map<String, dynamic> || body['data'] is! List) {
      throw const FormatException('Invalid GPS sync response.');
    }
    if (summary && body['transfers'] is List) {
      final records = (body['data'] as List)
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      final reports = {
        for (final report in (body['transfers'] as List).whereType<Map>())
          if (report['device_registry_id'] != null)
            '${report['device_registry_id']}': report,
      };
      for (final record in records) {
        final transfer = reports.remove('${record['device_registry_id']}');
        if (transfer != null) record['transfer'] = transfer;
      }
      // A vehicle can have queued LoRa records before its first cloud upload.
      records.addAll([
        for (final report in reports.values)
          {
            'device_registry_id': report['device_registry_id'],
            'transfer': report,
          },
      ]);
      body['data'] = records;
    }
    return body;
  }

  static List<Map<String, dynamic>> _rows(Object? response) {
    final rows = response is Map ? response['data'] : response;
    if (rows is! List) return [];
    return rows.whereType<Map<String, dynamic>>().toList();
  }

  static Future<Object?> _optionalRead(
    Future<Object?> Function() read,
    String token,
  ) async {
    await _checkSession(token);
    Object? result;
    try {
      result = await read().timeout(const Duration(seconds: 5));
    } catch (_) {
      // The authorized GPS page is sufficient to render the receipts.
    }
    await _checkSession(token);
    return result;
  }

  static Future<List<Map<String, dynamic>>> _metadataPages(
    Future<Object?> Function(int page) load,
    String token,
  ) async {
    final rows = <Map<String, dynamic>>[];
    for (var page = 1; ; page++) {
      final result = await _optionalRead(() => load(page), token);
      final items = _rows(result);
      if (items.isEmpty) break;
      rows.addAll(items);
      final lastPage = result is Map
          ? int.tryParse('${result['last_page']}')
          : null;
      if (lastPage == null || page >= lastPage) break;
    }
    return rows;
  }

  static Future<List<Map<String, dynamic>>> _enrichRows(
    List<Map<String, dynamic>> rows,
    String token,
  ) async {
    if (rows.isEmpty) return rows;

    final needsRegistry = rows.any(
      (row) => row['device_registry_id'] != null || row['device'] is Map,
    );
    final [assignments, vehicleRows, deviceRows] = await Future.wait([
      _optionalRead(CoordinatorAssignmentService.getAssignments, token)
          .then(_rows),
      _metadataPages(
        (page) => VehicleService.getVehicles(page: page, perPage: 100),
        token,
      ),
      if (needsRegistry)
        _metadataPages((page) => DeviceService.getDevices(page: page), token)
      else
        Future.value(<Map<String, dynamic>>[]),
    ], eagerError: true);
    await _checkSession(token);

    final vehicles = {
      for (final vehicle in vehicleRows)
        if (vehicle['id'] != null) '${vehicle['id']}': vehicle,
    };
    final devices = {
      for (final device in deviceRows)
        if (device['id'] != null) 'id:${device['id']}': device,
      for (final device in deviceRows)
        if (device['device_id'] != null) 'name:${device['device_id']}': device,
    };
    return rows.map((row) {
      final record = Map<String, dynamic>.from(row);
      final linked = row['device'] is Map ? row['device'] as Map : const {};
      final registryId = row['device_registry_id'] ?? linked['id'];
      final linkedName = linked['device_id'] ?? row['device_id'];
      final hasDevice = registryId != null || linkedName != null;
      final currentDevice = registryId != null
          ? devices['id:$registryId']
          : devices['name:$linkedName'];
      final deviceName = linkedName ?? currentDevice?['device_id'];
      if (deviceName != null) {
        record['device'] = {...linked, 'device_id': deviceName};
      }
      final storedVehicleId = int.tryParse('${row['vehicle_id']}')?.toString();
      final currentVehicleId = currentDevice == null
          ? null
          : _vehicleId(currentDevice);
      final vehicleId = hasDevice ? currentVehicleId : storedVehicleId;
      final matching = assignments
          .where((a) => vehicleId != null && _vehicleId(a) == vehicleId)
          .toList();
      final assignedVehicles = matching
          .map((a) => a['vehicle'])
          .whereType<Map>();
      record['vehicle'] = assignedVehicles.isNotEmpty
          ? assignedVehicles.first
          : vehicles[vehicleId] ??
                currentDevice?['vehicle'] ??
                (hasDevice ? null : row['vehicle']);
      record['overview_vehicle_id'] = vehicleId;
      record['current_vehicle_id'] = currentVehicleId;
      // A receipt's stored ID is authoritative for its display, including
      // when the ID is missing. Registry metadata describes the current vehicle.
      record['recorded_vehicle'] = storedVehicleId == null
          ? null
          : vehicles[storedVehicleId] ??
                [row['recorded_vehicle'], row['vehicle']]
                    .whereType<Map>()
                    .where((vehicle) => '${vehicle['id']}' == storedVehicleId)
                    .firstOrNull;
      record['has_assignment'] =
          matching.isNotEmpty || row['has_assignment'] == true;
      final labels = {
        'campus_name': matching.map((a) => a['campus_name'] ?? a['campus']),
        'driver_name': matching.map((a) => _name(a['driver'])),
        'coordinator_name': matching.map((a) => a['coordinator_name']),
      };
      for (final entry in labels.entries) {
        final label = entry.value
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .join(', ');
        if (label.isNotEmpty) record[entry.key] = label;
      }
      return record;
    }).toList();
  }
}
