
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'property_location_picker.dart';
import '../services/customer_repair_api.dart';

// ============================================================
// SECURIS GLOBAL THEME
// ============================================================

const Color kRepairBg = Color(0xFFF3F5FA);
const Color kRepairIndigo = Color(0xFF5B6CFF);
const Color kRepairIndigoDark = Color(0xFF3F4CE0);
const Color kRepairTeal = Color(0xFF16C6C6);
const Color kRepairGreen = Color(0xFF35C46B);
const Color kRepairOrange = Color(0xFFFF8A3D);
const Color kRepairText = Color(0xFF1B1D29);
const Color kRepairMuted = Color(0xFF9AA0B4);
const Color kRepairBorder = Color(0xFFE7EAF2);

// ============================================================
// DEVICE MODEL
// ============================================================

class RepairDevice {
  final String devId;
  final String name;

  const RepairDevice({
    required this.devId,
    required this.name,
  });
}

// ============================================================
// SERVICE & REPAIR SCREEN
// ============================================================

class ServiceRepairScreen extends StatefulWidget {
  final List<RepairDevice> devices;
  final String customerUid;

  const ServiceRepairScreen({
    super.key,
    required this.devices,
    required this.customerUid,
  });

  @override
  State<ServiceRepairScreen> createState() =>
      _ServiceRepairScreenState();
}

class _ServiceRepairScreenState extends State<ServiceRepairScreen> {
  static const String _storageKey =
      'local_smart_lock_repair_requests_v1';

  List<Map<String, dynamic>> _requests = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadRequests();
  }

  Future<void> _loadRequests() async {
    try {
      final tickets = await CustomerRepairApi.getAllTickets(
        customerUid: widget.customerUid,
      );

      if (!mounted) return;

      setState(() {
        _requests = tickets.map((ticket) {
          return <String, dynamic>{
            'ticketNumber': ticket['ticket_code'] ?? '',
            'backendTicketCode': ticket['ticket_code'] ?? '',
            'deviceName': ticket['property'] ?? '',
            'deviceId': '',
            'issueType': ticket['issue'] ?? '',
            'description': ticket['description'] ?? '',
            'contact': '',
            'status': ticket['status'] ?? 'Received',
            'createdAt': ticket['created_at'] ?? '',
            'scheduledAt': ticket['scheduled_at'] ?? '',
            'workNotes': ticket['work_notes'] ?? '',
            'resolution': ticket['resolution'] ?? '',
            'photos': ticket['photos'] ?? [],
          };
        }).toList();

        _loading = false;
      });
    } catch (e) {
      debugPrint('Customer tickets API error: $e');

      if (mounted) {
        setState(() => _loading = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load tickets: $e')),
        );
      }
    }
  }

  Future<void> _saveRequests() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      _storageKey,
      jsonEncode(_requests),
    );
  }

  Future<void> _raiseRequest() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => CreateRepairRequestScreen(
          devices: widget.devices,
          customerUid: widget.customerUid,
        ),
      ),
    );

    if (result == null || !mounted) return;

    await _loadRequests();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: kRepairIndigoDark,
        content: Text(
          'Repair request ${result['ticketNumber']} submitted successfully.',
        ),
      ),
    );
  }

  String _formatDate(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');

    if (date == null) return '';

    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');

    return '$day/$month/${date.year}';
  }

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'COMPLETED':
      case 'RESOLVED':
        return kRepairGreen;
      case 'IN_PROGRESS':
      case 'IN PROGRESS':
        return kRepairIndigo;
      case 'CANCELLED':
        return Colors.redAccent;
      default:
        return kRepairOrange;
    }
  }

  Future<void> _showDetails(Map<String, dynamic> request) async {
    final ticketCode = (
        request['backendTicketCode'] ??
            request['ticketNumber'] ??
            ''
    ).toString().trim();

    if (ticketCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ticket code is missing.'),
        ),
      );
      return;
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(
          color: kRepairIndigo,
        ),
      ),
    );

    Map<String, dynamic> ticket = {};
    List<Map<String, dynamic>> visits = [];
    List<dynamic> photos = [];

    try {
      final results = await Future.wait([
        CustomerRepairApi.getTicket(
          customerUid: widget.customerUid,
          ticketCode: ticketCode,
        ),
        CustomerRepairApi.getVisits(
          customerUid: widget.customerUid,
          ticketCode: ticketCode,
        ),
        CustomerRepairApi.getPhotos(
          customerUid: widget.customerUid,
          ticketCode: ticketCode,
        ),
      ]);

      ticket = results[0] as Map<String, dynamic>;
      visits = results[1] as List<Map<String, dynamic>>;
      photos = results[2] as List<dynamic>;
    } catch (e) {
      debugPrint('Ticket details API error: $e');

      if (!mounted) return;

      Navigator.of(context, rootNavigator: true).pop();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load ticket details: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (!mounted) return;

    Navigator.of(context, rootNavigator: true).pop();

    final details = <String, dynamic>{
      ...request,
      ...ticket,
      'ticketNumber': ticket['ticket_code'] ??
          ticket['ticket_number'] ??
          request['ticketNumber'],
      'status': ticket['status'] ?? request['status'],
      'deviceName': ticket['property'] ?? request['deviceName'],
      'issueType': ticket['issue'] ?? request['issueType'],
      'description': ticket['description'] ?? request['description'],
      'contact': ticket['customer_phone'] ?? request['contact'],
      'createdAt': ticket['created_at'] ?? request['createdAt'],
      'scheduledAt': ticket['scheduled_at'] ?? request['scheduledAt'],
      'workNotes': ticket['work_notes'] ?? request['workNotes'],
      'resolution': ticket['resolution'] ?? request['resolution'],
    };

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final status =
        (details['status'] ?? 'SUBMITTED').toString();

        return Container(
          constraints: BoxConstraints(
            maxHeight:
            MediaQuery.of(sheetContext).size.height * 0.88,
          ),
          decoration: const BoxDecoration(
            color: kRepairBg,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(28),
            ),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD6DAE5),
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [
                              kRepairIndigo,
                              kRepairIndigoDark,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: const Icon(
                          Icons.home_repair_service_rounded,
                          color: Colors.white,
                          size: 25,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                          CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Repair Request',
                              style: TextStyle(
                                color: kRepairText,
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              details['ticketNumber']?.toString() ?? '',
                              style: const TextStyle(
                                color: kRepairMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  _StatusChip(
                    status: status,
                    color: _statusColor(status),
                  ),

                  const SizedBox(height: 20),

                  _detailCard([
                    _detail(
                      Icons.lock_outline_rounded,
                      'Smart Lock',
                      details['deviceName'],
                    ),
                    _detail(
                      Icons.fingerprint_rounded,
                      'Device ID',
                      details['deviceId'],
                    ),
                    _detail(
                      Icons.report_problem_outlined,
                      'Problem',
                      details['issueType'],
                    ),
                    _detail(
                      Icons.description_outlined,
                      'Description',
                      details['description'],
                    ),
                    _detail(
                      Icons.phone_outlined,
                      'Contact',
                      details['contact'],
                    ),
                    _detail(
                      Icons.calendar_today_outlined,
                      'Created',
                      _formatDate(details['createdAt']),
                    ),
                    _detail(
                      Icons.event_outlined,
                      'Scheduled Visit',
                      _formatDate(details['scheduledAt']),
                    ),
                  ]),

                  const SizedBox(height: 16),

                  _buildInformationSection(
                    title: 'Technician Notes',
                    icon: Icons.engineering_rounded,
                    value: details['workNotes'],
                  ),

                  const SizedBox(height: 12),

                  _buildInformationSection(
                    title: 'Resolution',
                    icon: Icons.task_alt_rounded,
                    value: details['resolution'],
                  ),

                  const SizedBox(height: 20),

                  _buildVisitSection(visits),

                  const SizedBox(height: 20),

                  _buildPhotoSection(photos),

                  const SizedBox(height: 18),

                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: kRepairIndigo.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: kRepairIndigo.withOpacity(0.12),
                      ),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          color: kRepairIndigo,
                          size: 21,
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Pull down on the main screen to refresh '
                                'your latest repair request status.',
                            style: TextStyle(
                              color: kRepairText,
                              fontSize: 12,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _detailCard(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.035),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: children,
      ),
    );
  }

  Widget _buildInformationSection({
    required String title,
    required IconData icon,
    dynamic value,
  }) {
    final text = value?.toString().trim() ?? '';

    if (text.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: kRepairIndigo, size: 20),
              const SizedBox(width: 9),
              Text(
                title,
                style: const TextStyle(
                  color: kRepairText,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            text,
            style: const TextStyle(
              color: kRepairText,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisitSection(
      List<Map<String, dynamic>> visits,
      ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.engineering_rounded,
                color: kRepairIndigo,
                size: 21,
              ),
              SizedBox(width: 9),
              Text(
                'Technician Visits',
                style: TextStyle(
                  color: kRepairText,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (visits.isEmpty)
            const Text(
              'No technician visits recorded yet.',
              style: TextStyle(
                color: kRepairMuted,
                fontSize: 12,
              ),
            )
          else
            ...visits.map((visit) {
              final technician =
                  visit['technician_name'] ??
                      visit['technician'] ??
                      'Technician';

              final date =
                  visit['visit_date'] ??
                      visit['created_at'] ??
                      visit['scheduled_at'] ??
                      '';

              final notes =
                  visit['notes'] ??
                      visit['work_notes'] ??
                      visit['description'] ??
                      '';

              final visitStatus =
                  visit['status'] ?? '';

              return Container(
                margin: const EdgeInsets.only(bottom: 13),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: kRepairBg,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      technician.toString(),
                      style: const TextStyle(
                        color: kRepairText,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (date.toString().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        'Visit: ${_formatDate(date)}',
                        style: const TextStyle(
                          color: kRepairMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                    if (visitStatus.toString().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        'Status: ${visitStatus.toString()}',
                        style: const TextStyle(
                          color: kRepairIndigo,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    if (notes.toString().trim().isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Text(
                        notes.toString(),
                        style: const TextStyle(
                          color: kRepairText,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildPhotoSection(List<dynamic> photos) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.photo_library_outlined,
                color: kRepairIndigo,
                size: 21,
              ),
              SizedBox(width: 9),
              Text(
                'Technician Photos',
                style: TextStyle(
                  color: kRepairText,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (photos.isEmpty)
            const Text(
              'No photos uploaded yet.',
              style: TextStyle(
                color: kRepairMuted,
                fontSize: 12,
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: photos.map((photo) {
                String imageUrl = '';

                if (photo is String) {
                  imageUrl = photo;
                } else if (photo is Map) {
                  imageUrl = (
                      photo['photo_url'] ??
                          photo['image_url'] ??
                          photo['url'] ??
                          photo['file_url'] ??
                          ''
                  ).toString();
                }

                if (imageUrl.isEmpty) {
                  return const SizedBox.shrink();
                }

                return ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    imageUrl,
                    width: 105,
                    height: 105,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) {
                      return Container(
                        width: 105,
                        height: 105,
                        color: kRepairBg,
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.broken_image_outlined,
                          color: kRepairMuted,
                        ),
                      );
                    },
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;

                      return Container(
                        width: 105,
                        height: 105,
                        color: kRepairBg,
                        alignment: Alignment.center,
                        child: const CircularProgressIndicator(
                          color: kRepairIndigo,
                          strokeWidth: 2,
                        ),
                      );
                    },
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _detail(
      IconData icon,
      String label,
      dynamic value, {
        bool last = false,
      }) {
    final text = value?.toString() ?? '';

    if (text.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: kRepairIndigo.withOpacity(0.08),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              color: kRepairIndigo,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: kRepairMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  text,
                  style: const TextStyle(
                    color: kRepairText,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kRepairBg,
      appBar: AppBar(
        backgroundColor: kRepairBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: kRepairText,
            size: 20,
          ),
        ),
        titleSpacing: 0,
        title: const Text(
          'Service & Repair',
          style: TextStyle(
            color: kRepairText,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      floatingActionButton: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
            colors: [kRepairIndigo, kRepairIndigoDark],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            BoxShadow(
              color: kRepairIndigo.withOpacity(0.28),
              blurRadius: 16,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          onPressed: _raiseRequest,
          elevation: 0,
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_rounded),
          label: const Text(
            'Raise Request',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ),
      body: _loading
          ? const Center(
        child: CircularProgressIndicator(color: kRepairIndigo),
      )
          : RefreshIndicator(
        color: kRepairIndigo,
        onRefresh: _loadRequests,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
          children: [
            _buildSupportBanner(),
            const SizedBox(height: 25),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'My Repair Requests',
                        style: TextStyle(
                          color: kRepairText,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _requests.isEmpty
                            ? 'Track your service requests here'
                            : 'Your submitted service requests',
                        style: const TextStyle(
                          color: kRepairMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: kRepairIndigo.withOpacity(0.09),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${_requests.length}',
                    style: const TextStyle(
                      color: kRepairIndigo,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            if (_requests.isEmpty)
              _buildEmptyState()
            else
              ..._requests.map(_buildRequestCard),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.7),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    color: kRepairMuted,
                    size: 18,
                  ),
                  SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Repair requests are submitted to our Service Team. '
                          'Pull down to refresh the latest ticket status.',
                      style: TextStyle(
                        color: kRepairMuted,
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSupportBanner() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(25),
        gradient: const LinearGradient(
          colors: [kRepairIndigoDark, kRepairIndigo],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: kRepairIndigo.withOpacity(0.20),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -22,
            top: -25,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.07),
              ),
            ),
          ),
          Positioned(
            right: 28,
            bottom: -45,
            child: Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.06),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.18),
                    ),
                  ),
                  child: const Icon(
                    Icons.home_repair_service_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Smart Lock Support',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                const Text(
                  'Having trouble with your smart lock?\n'
                      'Report an issue and keep track of your request.',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12.5,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 17),
                Row(
                  children: [
                    _bannerFeature(
                      Icons.verified_user_outlined,
                      'Easy reporting',
                    ),
                    const SizedBox(width: 16),
                    _bannerFeature(
                      Icons.track_changes_rounded,
                      'Track requests',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bannerFeature(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Colors.white),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.035),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: kRepairIndigo.withOpacity(0.08),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.assignment_outlined,
              color: kRepairIndigo,
              size: 37,
            ),
          ),
          const SizedBox(height: 17),
          const Text(
            'No repair requests yet',
            style: TextStyle(
              color: kRepairText,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            'Your submitted requests will appear here.\n'
                'Tap Raise Request to get started.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: kRepairMuted,
              fontSize: 12,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 17),
          OutlinedButton.icon(
            onPressed: _raiseRequest,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Create a request'),
            style: OutlinedButton.styleFrom(
              foregroundColor: kRepairIndigo,
              side: const BorderSide(color: kRepairIndigo),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 17,
                vertical: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestCard(Map<String, dynamic> request) {
    final status = (request['status'] ?? 'SUBMITTED').toString();
    final statusColor = _statusColor(status);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.035),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _showDetails(request),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: kRepairIndigo.withOpacity(0.09),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.build_circle_outlined,
                    color: kRepairIndigo,
                    size: 27,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        request['ticketNumber']?.toString() ?? '',
                        style: const TextStyle(
                          color: kRepairText,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        request['deviceName']?.toString() ?? 'Smart Lock',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: kRepairMuted,
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        request['issueType']?.toString() ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: kRepairText,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _StatusChip(
                        status: status,
                        color: statusColor,
                      ),
                      if (_formatDate(request['createdAt']).isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _formatDate(request['createdAt']),
                          style: const TextStyle(
                            color: kRepairMuted,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 5),
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: Color(0xFFB3B7C6),
                    size: 23,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// STATUS CHIP
// ============================================================

class _StatusChip extends StatelessWidget {
  final String status;
  final Color color;

  const _StatusChip({
    required this.status,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            status.replaceAll('_', ' '),
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// CREATE REPAIR REQUEST SCREEN
// ============================================================

class CreateRepairRequestScreen extends StatefulWidget {
  final List<RepairDevice> devices;
  final String customerUid;

  const CreateRepairRequestScreen({
    super.key,
    required this.devices,
    required this.customerUid,
  });

  @override
  State<CreateRepairRequestScreen> createState() =>
      _CreateRepairRequestScreenState();
}

class _CreateRepairRequestScreenState
    extends State<CreateRepairRequestScreen> {
  final _formKey = GlobalKey<FormState>();
  bool _submitting = false;

  final _deviceNameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _contactController = TextEditingController();

  final List<String> _issues = const [
    'Lock is not locking/unlocking',
    'Battery / power issue',
    'Bluetooth / Wi-Fi connectivity',
    'Keypad / fingerprint issue',
    'Physical damage',
    'Other',
  ];

  String? _selectedDeviceId;
  String _selectedIssue = 'Lock is not locking/unlocking';

  // Property location coordinates
  double? _selectedLatitude;
  double? _selectedLongitude;

  @override
  void initState() {
    super.initState();

    if (widget.devices.isNotEmpty) {
      _selectedDeviceId = widget.devices.first.devId;
    }
  }

  @override
  void dispose() {
    _deviceNameController.dispose();
    _descriptionController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  String get _selectedDeviceName {
    for (final device in widget.devices) {
      if (device.devId == _selectedDeviceId) {
        return device.name;
      }
    }

    return _deviceNameController.text.trim();
  }

  // ============================================================
  // SELECT PROPERTY LOCATION
  // ============================================================

  Future<void> _selectPropertyLocation() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => PropertyLocationPicker(
          initialLatitude: _selectedLatitude,
          initialLongitude: _selectedLongitude,
        ),
      ),
    );

    if (result == null || !mounted) return;

    final latitude = result['latitude'];
    final longitude = result['longitude'];

    if (latitude is! num || longitude is! num) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not get selected location coordinates.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() {
      _selectedLatitude = latitude.toDouble();
      _selectedLongitude = longitude.toDouble();
    });

    debugPrint('Selected Latitude: $_selectedLatitude');
    debugPrint('Selected Longitude: $_selectedLongitude');
  }

  // ============================================================
  // SUBMIT REPAIR REQUEST
  // ============================================================

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_submitting) return;

    setState(() => _submitting = true);

    try {
      final now = DateTime.now();

      final apiResult = await CustomerRepairApi.createRequest(
        customerUid: widget.customerUid,
        customerName: widget.customerUid,
        deviceId: _selectedDeviceId ?? '',
        deviceName: _selectedDeviceName,
        issueType: _selectedIssue,
        description: _descriptionController.text.trim(),
        contact: _contactController.text.trim(),

        // Property location coordinates
        latitude: _selectedLatitude,
        longitude: _selectedLongitude,
      );

      debugPrint('Repair API Result: $apiResult');
      debugPrint('Submitted Latitude: $_selectedLatitude');
      debugPrint('Submitted Longitude: $_selectedLongitude');

      if (!mounted) return;

      final ticket = (apiResult['ticket_code'] ??
          apiResult['ticket_number'] ??
          apiResult['ticketNumber'])
          ?.toString();

      final status =
      (apiResult['status'] ?? 'SUBMITTED').toString();

      final trackingToken =
      (apiResult['tracking_token'] ?? '').toString();

      if (ticket == null || ticket.isEmpty) {
        throw Exception('Backend did not return a ticket code.');
      }

      if (trackingToken.isEmpty) {
        throw Exception('Backend did not return a tracking token.');
      }

      final request = <String, dynamic>{
        'ticketNumber': ticket,
        'backendTicketCode': ticket,
        'trackingToken': apiResult['tracking_token'] ?? '',
        'deviceId': _selectedDeviceId ?? '',
        'deviceName': _selectedDeviceName,
        'issueType': _selectedIssue,
        'description': _descriptionController.text.trim(),
        'contact': _contactController.text.trim(),
        'status': status,
        'createdAt': now.toIso8601String(),

        // Selected property coordinates
        'latitude': _selectedLatitude,
        'longitude': _selectedLongitude,
      };

      Navigator.pop(context, request);
    } catch (e, stackTrace) {
      debugPrint('Repair request submit error: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Request failed: ${e.toString()}'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  // ============================================================
  // INPUT DECORATION
  // ============================================================

  InputDecoration _inputDecoration({
    required String label,
    required IconData icon,
    String? hint,
    bool alignLabelWithHint = false,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: kRepairIndigo, size: 21),
      alignLabelWithHint: alignLabelWithHint,
      filled: true,
      fillColor: const Color(0xFFFAFBFE),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 15,
        vertical: 16,
      ),
      labelStyle: const TextStyle(
        color: kRepairMuted,
        fontSize: 13,
      ),
      floatingLabelStyle: const TextStyle(
        color: kRepairIndigo,
        fontSize: 13,
      ),
      hintStyle: const TextStyle(
        color: Color(0xFFB3B7C6),
        fontSize: 12,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: kRepairBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: kRepairBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(
          color: kRepairIndigo,
          width: 1.5,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(
          color: Colors.redAccent,
          width: 1.5,
        ),
      ),
    );
  }

  Widget _sectionTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: kRepairText,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(
            color: kRepairMuted,
            fontSize: 11.5,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // PROPERTY LOCATION CARD
  // ============================================================

  Widget _buildPropertyLocationCard() {
    final hasLocation =
        _selectedLatitude != null && _selectedLongitude != null;

    return _buildFormCard(
      children: [
        InkWell(
          onTap: _submitting ? null : _selectPropertyLocation,
          borderRadius: BorderRadius.circular(15),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xFFFAFBFE),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: hasLocation ? kRepairGreen : kRepairBorder,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  hasLocation
                      ? Icons.location_on_rounded
                      : Icons.location_on_outlined,
                  color: hasLocation ? kRepairGreen : kRepairIndigo,
                  size: 25,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasLocation
                            ? 'Location Selected'
                            : 'Select Property Location',
                        style: const TextStyle(
                          color: kRepairText,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        hasLocation
                            ? 'Latitude: ${_selectedLatitude!.toStringAsFixed(6)}\n'
                            'Longitude: ${_selectedLongitude!.toStringAsFixed(6)}'
                            : 'Tap here to select location on map',
                        style: const TextStyle(
                          color: kRepairMuted,
                          fontSize: 11,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  hasLocation
                      ? Icons.check_circle_rounded
                      : Icons.map_outlined,
                  color: hasLocation ? kRepairGreen : kRepairIndigo,
                  size: 23,
                ),
              ],
            ),
          ),
        ),
        if (hasLocation) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _submitting
                  ? null
                  : () {
                setState(() {
                  _selectedLatitude = null;
                  _selectedLongitude = null;
                });
              },
              icon: const Icon(Icons.close_rounded, size: 16),
              label: const Text('Remove location'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.redAccent,
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kRepairBg,
      appBar: AppBar(
        backgroundColor: kRepairBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: kRepairText,
            size: 20,
          ),
        ),
        titleSpacing: 0,
        title: const Text(
          'Raise Repair Request',
          style: TextStyle(
            color: kRepairText,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(17),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [kRepairIndigoDark, kRepairIndigo],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(21),
                  boxShadow: [
                    BoxShadow(
                      color: kRepairIndigo.withOpacity(0.16),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.support_agent_rounded,
                      color: Colors.white,
                      size: 37,
                    ),
                    SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'How can we help?',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'Tell us about your Smart Lock issue.',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              _sectionTitle(
                'Device Information',
                'Choose the lock that needs attention.',
              ),

              const SizedBox(height: 13),

              _buildFormCard(
                children: [
                  if (widget.devices.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: _selectedDeviceId,
                      isExpanded: true,
                      style: const TextStyle(
                        color: kRepairText,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      dropdownColor: Colors.white,
                      iconEnabledColor: kRepairIndigo,
                      decoration: _inputDecoration(
                        label: 'Select Smart Lock',
                        icon: Icons.lock_outline_rounded,
                      ),
                      items: widget.devices.map((device) {
                        return DropdownMenuItem<String>(
                          value: device.devId,
                          child: Text(
                            device.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: kRepairText,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() => _selectedDeviceId = value);
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Select a Smart Lock';
                        }
                        return null;
                      },
                    )
                  else
                    TextFormField(
                      controller: _deviceNameController,
                      style: const TextStyle(
                        color: kRepairText,
                        fontSize: 13,
                      ),
                      decoration: _inputDecoration(
                        label: 'Smart Lock name / location',
                        hint: 'e.g. Main Door Lock',
                        icon: Icons.lock_outline_rounded,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Enter the Smart Lock name';
                        }
                        return null;
                      },
                    ),

                  const SizedBox(height: 18),

                  DropdownButtonFormField<String>(
                    value: _selectedIssue,
                    isExpanded: true,
                    style: const TextStyle(
                      color: kRepairText,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                    dropdownColor: Colors.white,
                    iconEnabledColor: kRepairIndigo,
                    decoration: _inputDecoration(
                      label: 'Problem category',
                      icon: Icons.report_problem_outlined,
                    ),
                    items: _issues.map((issue) {
                      return DropdownMenuItem<String>(
                        value: issue,
                        child: Text(
                          issue,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: kRepairText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      );
                    }).toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _selectedIssue = value);
                      }
                    },
                  ),
                ],
              ),

              const SizedBox(height: 24),

              _sectionTitle(
                'Issue Details',
                'Describe the problem so the service team can understand it.',
              ),

              const SizedBox(height: 13),

              _buildFormCard(
                children: [
                  TextFormField(
                    controller: _descriptionController,
                    minLines: 4,
                    maxLines: 6,
                    maxLength: 1000,
                    style: const TextStyle(
                      color: kRepairText,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    decoration: _inputDecoration(
                      label: 'Describe the problem',
                      hint: 'Explain what is not working...',
                      icon: Icons.description_outlined,
                      alignLabelWithHint: true,
                    ),
                    validator: (value) {
                      if (value == null || value.trim().length < 8) {
                        return 'Enter at least 8 characters';
                      }
                      return null;
                    },
                  ),

                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _contactController,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(
                      color: kRepairText,
                      fontSize: 13,
                    ),
                    decoration: _inputDecoration(
                      label: 'Contact number (optional)',
                      hint: 'Enter your phone number',
                      icon: Icons.phone_outlined,
                    ),
                  ),
                ],
              ),

              // ==================================================
              // NEW: PROPERTY LOCATION SECTION
              // ==================================================

              const SizedBox(height: 24),

              _sectionTitle(
                'Property Location',
                'Select the location where your Smart Lock is installed.',
              ),

              const SizedBox(height: 13),

              _buildPropertyLocationCard(),

              // ==================================================
              // END PROPERTY LOCATION SECTION
              // ==================================================

              const SizedBox(height: 24),

              Container(
                height: 54,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: const LinearGradient(
                    colors: [kRepairIndigo, kRepairIndigoDark],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: kRepairIndigo.withOpacity(0.22),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ElevatedButton.icon(
                  onPressed: _submitting ? null : _submit,
                  icon: const Icon(Icons.send_rounded, size: 19),
                  label: Text(
                    _submitting
                        ? 'Submitting...'
                        : 'Submit Repair Request',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    foregroundColor: Colors.white,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 14),

              const Text(
                'Your repair request will be submitted to the Service Team '
                    'and you can track its status here.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: kRepairMuted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFormCard({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(21),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.035),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }
}
