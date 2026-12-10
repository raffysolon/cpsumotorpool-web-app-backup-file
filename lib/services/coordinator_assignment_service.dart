import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cpsumotorpooladmin/pages/services/auth_service.dart';
import 'api_config.dart';
import 'api_reads.dart';

class CoordinatorAssignmentService {
  static String get baseUrl => ApiConfig.apiBaseUrl;
  static final _revision = ValueNotifier<int>(0);
  static Future<http.Response>? _assignmentRead;
  static Future<void>? _priorRead;

  static ValueListenable<int> get changes => _revision;

  static Future<Map<String, String>> _headers() async {
    final token = await AuthService.getToken();
    if (token == null || token.isEmpty) {
      throw Exception('Authentication token not found');
    }

    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  static Future<dynamic> _parseResponse(http.Response response) async {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    }

    throw Exception(
      'Request failed (${response.statusCode}): ${response.body}',
    );
  }

  static Future<dynamic> getAssignments({bool afterChanges = false}) async {
    final priorRead = _priorRead;
    if (afterChanges && priorRead != null) await priorRead;
    final request = ApiReads.get(
      ApiConfig.apiUri('coordinator-assignments'),
      headers: await _headers(),
    );
    _assignmentRead = request;
    try {
      return _parseResponse(await request);
    } finally {
      if (identical(_assignmentRead, request)) _assignmentRead = null;
    }
  }

  static void invalidateAssignments() {
    // A refresh after a write must not join a read that started before it.
    final pending = _assignmentRead;
    if (pending != null) {
      late final Future<void> barrier;
      barrier = pending
          .then<void>((_) {}, onError: (Object _, StackTrace _) {})
          .whenComplete(() {
            if (identical(_priorRead, barrier)) _priorRead = null;
          });
      _priorRead = barrier;
    }
    _revision.value++;
  }

  static Future<dynamic> _completeChange(http.Response response) async {
    final result = await _parseResponse(response);
    invalidateAssignments();
    return result;
  }

  static Future<dynamic> createAssignment({
    required String campusName,
    required String coordinatorName,
    required int driverId,
    required int vehicleId,
  }) async {
    final response = await http.post(
      ApiConfig.apiUri('coordinator-assignments'),
      headers: await _headers(),
      body: jsonEncode({
        'campus_name': campusName,
        'coordinator_name': coordinatorName,
        'driver_id': driverId,
        'vehicle_id': vehicleId,
      }),
    );

    return _completeChange(response);
  }

  static Future<dynamic> updateAssignment(
    int id, {
    required String campusName,
    required String coordinatorName,
    required int driverId,
    required int vehicleId,
  }) async {
    final response = await http.put(
      ApiConfig.apiUri('coordinator-assignments/$id'),
      headers: await _headers(),
      body: jsonEncode({
        'campus_name': campusName,
        'coordinator_name': coordinatorName,
        'driver_id': driverId,
        'vehicle_id': vehicleId,
      }),
    );

    return _completeChange(response);
  }

  static Future<dynamic> deleteAssignment(int id) async {
    final response = await http.delete(
      ApiConfig.apiUri('coordinator-assignments/$id'),
      headers: await _headers(),
    );

    return _completeChange(response);
  }
}
