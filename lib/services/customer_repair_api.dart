
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class CustomerRepairApi {
  static const String _baseUrl =
      'http://192.168.1.67/securis_service_backend/api/index.php';

  static const String _customerAppKey =
      'securis_dev_2026_test_key_12345';

  static const Duration _timeout = Duration(seconds: 25);

  static Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-Customer-App-Key': _customerAppKey,
  };

  static Uri _uri(String route, [Map<String, String>? params]) {
    return Uri.parse(
      _baseUrl,
    ).replace(queryParameters: {'route': route, ...?params});
  }

  static Future<dynamic> _send(Future<http.Response> request) async {
    try {
      debugPrint('========== REPAIR API DEBUG ==========');
      debugPrint('API REQUEST STARTED');
      debugPrint('API BASE URL: $_baseUrl');
      debugPrint('CUSTOMER KEY LENGTH: ${_customerAppKey.length}');
      debugPrint(
        'HEADER EXISTS: ${_headers.containsKey('X-Customer-App-Key')}',
      );

      final response = await request.timeout(_timeout);

      debugPrint('API RESPONSE RECEIVED');
      debugPrint('Repair API Status: ${response.statusCode}');
      debugPrint('Repair API Body: ${response.body}');

      dynamic decoded;

      try {
        decoded = jsonDecode(response.body);
      } catch (e) {
        debugPrint('Repair API JSON Error: $e');
        throw Exception(
          'Invalid server response (${response.statusCode}).',
        );
      }

      if (decoded is! Map) {
        throw Exception('Unexpected API response format.');
      }

      final result = Map<String, dynamic>.from(decoded);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          result['message']?.toString() ??
              'API failed (${response.statusCode}).',
        );
      }

      if (result['success'] == false) {
        throw Exception(
          result['message']?.toString() ?? 'Request failed.',
        );
      }

      if (result.containsKey('data')) {
        return result['data'];
      }

      return result;
    } on Exception catch (e) {
      debugPrint('REPAIR API EXCEPTION: $e');
      rethrow;
    }
  }

  static Map<String, dynamic> _toMap(dynamic value) {
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }

    return <String, dynamic>{};
  }

  // =========================================================
  // CREATE REPAIR REQUEST
  // Added: latitude and longitude
  // =========================================================

  static Future<Map<String, dynamic>> createRequest({
    required String customerUid,
    required String customerName,
    required String deviceId,
    required String deviceName,
    required String issueType,
    required String description,
    required String contact,

    // NEW: Property location coordinates
    double? latitude,
    double? longitude,
  }) async {
    if (customerUid.trim().isEmpty) {
      throw Exception('Customer UID is missing.');
    }

    if (customerName.trim().isEmpty) {
      throw Exception('Customer name is missing.');
    }

    if (deviceName.trim().isEmpty) {
      throw Exception('Smart Lock name is missing.');
    }

    final requestBody = {
      'customer_uid': customerUid.trim(),
      'customer_name': customerName.trim(),
      'property': deviceName.trim(),
      'issue': issueType.trim(),

      'description': deviceId.trim().isEmpty
          ? description.trim()
          : 'Smart Lock Device ID: ${deviceId.trim()}\n'
          '${description.trim()}',

      'customer_phone': contact.trim(),
      'customer_email': '',
      'priority': 'Medium',

      // NEW: Send selected map coordinates
      'latitude': latitude,
      'longitude': longitude,
    };

    debugPrint('========== CREATE REPAIR REQUEST ==========');
    debugPrint('Customer UID: $customerUid');
    debugPrint('Device Name: $deviceName');
    debugPrint('Selected Latitude: $latitude');
    debugPrint('Selected Longitude: $longitude');
    debugPrint('Request Body: ${jsonEncode(requestBody)}');

    final response = await _send(
      http.post(
        _uri('customer/requests'),
        headers: _headers,
        body: jsonEncode(requestBody),
      ),
    );

    return _toMap(response);
  }

  static Future<List<Map<String, dynamic>>> getAllTickets({
    required String customerUid,
  }) async {
    final response = await _send(
      http.get(
        _uri('customer/requests', {'customer_uid': customerUid}),
        headers: _headers,
      ),
    );

    final data = _toMap(response);
    final list = data['tickets'];

    if (list is! List) {
      return [];
    }

    return list
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<Map<String, dynamic>> getTicket({
    required String customerUid,
    required String ticketCode,
  }) async {
    final response = await _send(
      http.get(
        _uri('customer/requests/$ticketCode', {
          'customer_uid': customerUid,
        }),
        headers: _headers,
      ),
    );

    final data = _toMap(response);
    final ticket = data['ticket'];

    if (ticket is Map) {
      return Map<String, dynamic>.from(ticket);
    }

    return data;
  }

  static Future<List<Map<String, dynamic>>> getVisits({
    required String customerUid,
    required String ticketCode,
  }) async {
    final response = await _send(
      http.get(
        _uri('customer/requests/$ticketCode/visits', {
          'customer_uid': customerUid,
        }),
        headers: _headers,
      ),
    );

    final data = _toMap(response);
    final list = data['visits'];

    if (list is! List) {
      return [];
    }

    return list
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<List<dynamic>> getPhotos({
    required String customerUid,
    required String ticketCode,
  }) async {
    final response = await _send(
      http.get(
        _uri('customer/requests/$ticketCode/photos', {
          'customer_uid': customerUid,
        }),
        headers: _headers,
      ),
    );

    final data = _toMap(response);
    final list = data['photos'];

    if (list is List) {
      return list;
    }

    return [];
  }

  static Future<List<Map<String, dynamic>>> getNotifications({
    required String customerUid,
  }) async {
    final response = await _send(
      http.get(
        _uri('customer/notifications', {'customer_uid': customerUid}),
        headers: _headers,
      ),
    );

    final data = _toMap(response);
    final list = data['notifications'];

    if (list is! List) {
      return [];
    }

    return list
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<void> markNotificationRead({
    required int notificationId,
    required String customerUid,
  }) async {
    if (customerUid.trim().isEmpty) {
      throw Exception('Customer UID is missing.');
    }

    await _send(
      http.patch(
        _uri('customer/notifications/$notificationId/read', {
          'customer_uid': customerUid.trim(),
        }),
        headers: _headers,
      ),
    );
  }

  static Future<void> registerDevice({
    required String customerUid,
    required String deviceToken,
    required String platform,
  }) async {
    await _send(
      http.post(
        _uri('customer/devices/register'),
        headers: _headers,
        body: jsonEncode({
          'customer_uid': customerUid,
          'device_token': deviceToken,
          'platform': platform,
        }),
      ),
    );
  }

  static Future<void> unregisterDevice({
    required String customerUid,
    required String deviceToken,
  }) async {
    await _send(
      http.delete(
        _uri('customer/devices'),
        headers: _headers,
        body: jsonEncode({
          'customer_uid': customerUid,
          'device_token': deviceToken,
        }),
      ),
    );
  }
}
