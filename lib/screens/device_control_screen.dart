import 'package:flutter/material.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';

// ============================================================
// THEME — same palette used across the app (Add Device wheel):
// light lavender background + indigo/teal/green/orange accents.
// ============================================================
const _kBg = Color(0xFFF3F5FA);
const _kIndigo = Color(0xFF6D5DF6);
const _kIndigoDark = Color(0xFF4C3FD6);
const _kTeal = Color(0xFF14B8A6);
const _kGreen = Color(0xFF22C55E);
const _kOrange = Color(0xFFFB923C);
const _kTextDark = Color(0xFF1B1D29);
const _kTextGrey = Color(0xFF6B7280);

class DeviceControlScreen extends StatefulWidget {
  final String devId;
  final String deviceName;

  const DeviceControlScreen({
    super.key,
    required this.devId,
    required this.deviceName,
  });

  @override
  State<DeviceControlScreen> createState() => _DeviceControlScreenState();
}

class _DeviceControlScreenState extends State<DeviceControlScreen> {
  Map<String, dynamic>? _deviceInfo;
  bool _loading = true;
  String? _wifiStrength;

  @override
  void initState() {
    super.initState();
    print("DeviceControl opened for device: ${widget.devId}");

    _initDevice();
  }

  Future<void> _initDevice() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
    });

    try {
      debugPrint('========== INIT DEVICE ==========');
      debugPrint('Device ID: ${widget.devId}');

      // 1. Initialize device
      await TuyaFlutterHaSdk.initDevice(
        devId: widget.devId,
      );

      debugPrint('initDevice SUCCESS');

      // 2. Query actual DPS
      final info = await TuyaFlutterHaSdk.queryDeviceInfo(
        devId: widget.devId,
        dps: [
          '66',
          '88',
          '45',
          '89',
          '47',
          '69',
          '212',
          '90',
          '72',
          '52',
          '74',
          '53',
          '10',
          '54',
          '98',
          '11',
          '13',
          '14',
          '59',
          '16',
          '17',
          '39',
          '18',
          '19',
          '5',
          '8',
          '9',
          '60',
          '61',
          '62',
          '63',
          '64',
          '86',
          '65',
          '87',
        ],
      );

      // IMPORTANT: check for null
      if (info == null) {
        throw Exception('queryDeviceInfo returned null');
      }

      debugPrint('========== DEVICE INFO ==========');
      debugPrint('Device ID : ${info['devId']}');
      debugPrint('Product ID: ${info['productId']}');
      debugPrint('Name      : ${info['name']}');
      debugPrint('Online    : ${info['online']}');
      debugPrint('Category  : ${info['category']}');

      // 3. Get DPS
      final dps = info['dps'];

      debugPrint('========== DEVICE DP VALUES ==========');

      if (dps is Map) {
        dps.forEach((key, value) {
          debugPrint('DP $key = $value');
        });
      } else {
        debugPrint('DPS is null or not a Map');
      }

      debugPrint('======================================');

      if (!mounted) return;

      // 4. Save device information
      setState(() {
        _deviceInfo = info;
        _loading = false;
      });

    } catch (e, stack) {
      debugPrint('========== INIT DEVICE ERROR ==========');
      debugPrint('ERROR: $e');
      debugPrint('STACK: $stack');

      if (!mounted) return;

      setState(() {
        _loading = false;
      });

      _showSnackBar(
        'Failed to init device: $e',
      );
    }
  }

  Future<void> _queryWifiStrength() async {
    try {
      final strength = await TuyaFlutterHaSdk.queryDeviceWiFiStrength(
        devId: widget.devId,
      );
      setState(() => _wifiStrength = strength);
    } catch (e) {
      _showSnackBar('WiFi query failed: $e');
    }
  }

  Future<void> _renameDevice() async {
    final controller = TextEditingController(text: widget.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        title: const Text('Rename Device'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'New Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _kIndigo,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;

    try {
      await TuyaFlutterHaSdk.renameDevice(devId: widget.devId, name: name);
      _showSnackBar('Device renamed');
    } catch (e) {
      _showSnackBar('Rename failed: $e');
    }
  }

  Future<void> _factoryReset() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        title: const Text('Factory Reset'),
        content: const Text(
            'This will restore the device to factory defaults. Continue?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await TuyaFlutterHaSdk.restoreFactoryDefaults(devId: widget.devId);
      _showSnackBar('Factory reset successful');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _showSnackBar('Factory reset failed: $e');
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // ---- Small helper for a consistently themed card ----
  Widget _themedCard({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: child,
    );
  }

  Widget _sectionTitle(String title, IconData icon, Color accent) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: accent.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: accent, size: 16),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: _kTextDark,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: _kTextDark),
        title: Text(
          widget.deviceName,
          style: const TextStyle(
            color: _kTextDark,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          PopupMenuButton(
            icon: const Icon(Icons.more_vert, color: _kTextDark),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            itemBuilder: (ctx) => [
              const PopupMenuItem(value: 'rename', child: Text('Rename')),
              const PopupMenuItem(
                  value: 'reset', child: Text('Factory Reset')),
            ],
            onSelected: (value) {
              if (value == 'rename') _renameDevice();
              if (value == 'reset') _factoryReset();
            },
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              _kBg,
              Colors.white,
              _kBg,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: _loading
            ? const Center(
          child: CircularProgressIndicator(color: _kIndigo),
        )
            : ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Device info card
            _themedCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(
                      'Device Info', Icons.info_outline, _kIndigo),
                  const Divider(color: Color(0xFFEDEBFB), height: 24),
                  _InfoRow(label: 'Device ID', value: widget.devId),
                  if (_deviceInfo != null) ...[
                    _InfoRow(
                      label: 'Online',
                      value: '${_deviceInfo!['isOnline'] ?? 'N/A'}',
                    ),
                    _InfoRow(
                      label: 'Category',
                      value: '${_deviceInfo!['category'] ?? 'N/A'}',
                    ),
                    _InfoRow(
                      label: 'Product ID',
                      value: '${_deviceInfo!['productId'] ?? 'N/A'}',
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 14),

            // DPS (Data Points) card
            if (_deviceInfo?['dps'] != null)
              _themedCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sectionTitle(
                      'Data Points (DPS)',
                      Icons.tune_rounded,
                      _kTeal,
                    ),
                    const Divider(
                        color: Color(0xFFEDEBFB), height: 24),
                    ...Map<String, dynamic>.from(
                      (_deviceInfo!['dps'] as Map).map(
                            (key, value) => MapEntry(
                          key.toString(),
                          value,
                        ),
                      ),
                    ).entries.map(
                          (entry) {
                        return _DpsControl(
                          dpId: entry.key,
                          value: entry.value,
                          devId: widget.devId,
                          onChanged: _initDevice,
                        );
                      },
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 14),

            // Actions
            _themedCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionTitle(
                    'Actions',
                    Icons.bolt_rounded,
                    _kOrange,
                  ),
                  const Divider(color: Color(0xFFEDEBFB), height: 24),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _kIndigo.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.wifi_rounded,
                          color: _kIndigo, size: 18),
                    ),
                    title: const Text(
                      'Check WiFi Strength',
                      style: TextStyle(
                        color: _kTextDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: _wifiStrength != null
                        ? Text(
                      'Signal: $_wifiStrength',
                      style: const TextStyle(color: _kTextGrey),
                    )
                        : null,
                    trailing: const Icon(Icons.chevron_right_rounded,
                        color: _kTextGrey),
                    onTap: _queryWifiStrength,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _kGreen.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.devices_rounded,
                          color: _kGreen, size: 18),
                    ),
                    title: const Text(
                      'Query Sub-Devices',
                      style: TextStyle(
                        color: _kTextDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded,
                        color: _kTextGrey),
                    onTap: () async {
                      try {
                        final subs = await TuyaFlutterHaSdk
                            .querySubDeviceList(devId: widget.devId);
                        _showSnackBar('Sub-devices: $subs');
                      } catch (e) {
                        _showSnackBar('Error: $e');
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: _kTextGrey,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: _kTextDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _DpsControl extends StatelessWidget {
  final String dpId;
  final dynamic value;
  final String devId;
  final VoidCallback onChanged;

  const _DpsControl({
    required this.dpId,
    required this.value,
    required this.devId,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (value is bool) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        activeColor: _kIndigo,
        title: Text(
          'DP $dpId',
          style: const TextStyle(color: _kTextDark, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          value ? 'ON' : 'OFF',
          style: const TextStyle(color: _kTextGrey),
        ),
        value: value,
        onChanged: (newVal) async {
          try {
            // Send DPS command to the device
            await TuyaFlutterHaSdk.controlMatter(
              devId: devId,
              dps: {dpId: newVal},
            );
            onChanged();
          } catch (e) {
            debugPrint('DP control error: $e');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Failed to set DP $dpId: $e')),
            );
          }
        },
      );
    }

    if (value is int || value is double) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          'DP $dpId',
          style: const TextStyle(color: _kTextDark, fontWeight: FontWeight.w600),
        ),
        trailing: Text(
          '$value',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: _kIndigo,
          ),
        ),
      );
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        'DP $dpId',
        style: const TextStyle(color: _kTextDark, fontWeight: FontWeight.w600),
      ),
      trailing: Text(
        '$value',
        style: const TextStyle(color: _kTextGrey),
      ),
    );
  }
}