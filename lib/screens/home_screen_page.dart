import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';
import 'package:tuyawork/screens/service_repair_screen.dart';
import '../services/auth_storage.dart';
import 'customer_notifications_screen.dart';
import 'home_screen.dart';
import 'device_control_screen.dart';
import 'smart_lock_screen.dart';

// ============================================================
// COLORS
// ============================================================

const kBg = Color(0xFFF3F5FA);
const kIndigo = Color(0xFF5B6CFF);
const kIndigoDark = Color(0xFF3F4CE0);
const kTeal = Color(0xFF16C6C6);
const kGreen = Color(0xFF35C46B);
const kOrange = Color(0xFFFF8A3D);

// ============================================================
// MAIN SCREEN
// ============================================================

class HomeScreenPage extends StatefulWidget {
  const HomeScreenPage({super.key});

  @override
  State<HomeScreenPage> createState() => _HomeScreenPageState();
}

class _HomeScreenPageState extends State<HomeScreenPage>
    with SingleTickerProviderStateMixin {
  double _rotation = 0;
  int _bottomNavIndex = 0;

  // Logged-in username
  String _username = 'User';

  // Suruvatila empty list — dummy devices nahit.
  // Real devices fakt Tuya SDK madhun load hotil.
  List<_DeviceInfo> _devices = [];

  int? _homeId;
  bool _loadingDevices = false;

  @override
  void initState() {
    super.initState();

    _loadUsername();
    _loadRealDevices();
  }

  // ==========================================================
  // LOAD USERNAME
  // ==========================================================

  Future<void> _loadUsername() async {
    try {
      final username = await AuthStorage.instance.getUsername();

      if (mounted &&
          username != null &&
          username.trim().isNotEmpty) {
        setState(() {
          _username = username.trim();
        });
      }
    } catch (e) {
      debugPrint(
        'HomeScreenPage: load username error: $e',
      );
    }
  }

  // ==========================================================
  // LOAD REAL DEVICES
  // ==========================================================

  Future<void> _loadRealDevices() async {
    if (!mounted) return;

    setState(() => _loadingDevices = true);

    List<_DeviceInfo> loaded = [];
    bool failed = false;

    try {
      final homes = await TuyaFlutterHaSdk.getHomeList();
      debugPrint('HomeScreenPage: homes = ${homes.length}');

      // Ekapeksha jast home asu shaktat (network error mule HomeScreen ne
      // navin home banavle asel). Mhanun SAGLYA homes madhle devices ghe.
      final seen = <String>{};
      int? firstHomeId;
      int? homeWithDevices;

      for (final h in homes) {
        final homeId = h['homeId'] as int? ?? h['id'] as int?;
        if (homeId == null) continue;
        firstHomeId ??= homeId;

        final raw = await TuyaFlutterHaSdk.getHomeDevices(homeId: homeId);
        debugPrint('HomeScreenPage: home $homeId -> ${raw.length} devices');

        if (raw.isNotEmpty) homeWithDevices ??= homeId;

        for (final d in raw) {
          final info = _mapToDeviceInfo(d);
          if (info.devId.isEmpty || seen.add(info.devId)) {
            loaded.add(info);
          }
        }
      }

      // Lock screen sathi device asleli home prefer kar
      _homeId = homeWithDevices ?? firstHomeId;
    } catch (e) {
      failed = true;
      debugPrint('HomeScreenPage: load devices error: $e');
    } finally {
      if (mounted) {
        setState(() {
          // Network error aala tar juni list pusu nakos
          if (!failed) _devices = loaded;
          _loadingDevices = false;
        });
      }
    }
  }

  // ==========================================================
  // MAP TUYA DEVICE
  // ==========================================================

  _DeviceInfo _mapToDeviceInfo(
      Map<String, dynamic> d) {
    final name =
        d['name']?.toString() ?? 'Device';

    final isOnline =
        d['isOnline'] == true;

    final category =
    (d['category']?.toString() ??
        d['productId']?.toString() ??
        '')
        .toLowerCase();

    IconData icon;
    Color accent;

    if (category == 'ms' ||
        category == 'jtmspro' ||
        category.contains('lock')) {
      icon = Icons.lock_outline;
      accent = kIndigo;
    } else if (category == 'sp') {
      icon = Icons.videocam_outlined;
      accent = kTeal;
    } else if (category == 'mcs' ||
        category == 'pir' ||
        category.contains('sensor')) {
      icon = Icons.sensor_door_outlined;
      accent = kGreen;
    } else {
      icon = Icons.devices_other_outlined;
      accent = kOrange;
    }

    return _DeviceInfo(
      title: name,
      subtitle: category.isEmpty
          ? "Device"
          : category.toUpperCase(),
      icon: icon,
      accent: accent,
      statusLabel:
      isOnline ? "Online" : "Offline",
      statusIcon: isOnline
          ? Icons.circle
          : Icons.circle_outlined,
      statusColor:
      isOnline ? kGreen : Colors.grey,
      devId: d['devId']?.toString() ??
          d['id']?.toString() ??
          '',
      category: category,
      dps: d['dps'] as Map?,
    );
  }

  // ==========================================================
  // ADD DEVICE
  // ==========================================================

  Future<void> _addDevice() async {
    // HomeScreen (home_screen.dart) madhe _buildDeviceWheelSection ahe:
    // wheel var tap / rotate -> wheel firta -> DevicePairingScreen (scanning).
    // Home nasel tar HomeScreen swata createHome karte, tyamule ithe garaj nahi.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const HomeScreen(),
      ),
    );

    // Parat aalyavar navin paired device list madhe disel.
    // Pairing nantar cloud la device update vhayla thoda vel lagto,
    // mhanun list rikami aali tar 2s ani 5s nantar parat try kar.
    await _loadRealDevices();
    for (final wait in const [2, 5]) {
      if (!mounted || _devices.isNotEmpty) break;
      await Future.delayed(Duration(seconds: wait));
      await _loadRealDevices();
    }
  }

  // ==========================================================
  // OPEN HOME SCREEN
  // ==========================================================

  Future<void> _openHomeScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const HomeScreen(),
      ),
    );

    _loadRealDevices();
  }


  Future<void> _openServiceRepair() async {
    debugPrint('SERVICE REPAIR BUTTON CLICKED');
    final lockDevices = _devices
        .where(
          (device) =>
      device.devId.isNotEmpty &&
          _isLockCategory(
            device.category,
            device.dps,
          ),
    )
        .map(
          (device) => RepairDevice(
        devId: device.devId,
        name: device.title,
      ),
    )
        .toList();
    final username = await AuthStorage.instance.getUsername();
    debugPrint('LOGIN USERNAME: $username');
    if (!mounted) return;

    if (username == null || username.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please login again.')),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceRepairScreen(
          devices: lockDevices,
          customerUid: username.trim(),
        ),
      ),
    );
  }


  // ==========================================================
// OPEN CUSTOMER NOTIFICATIONS
// ==========================================================

  Future<void> _openNotifications() async {
    final username = await AuthStorage.instance.getUsername();

    debugPrint('LOGIN USERNAME: $username');

    if (!mounted) return;

    if (username == null || username.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please login again.'),
        ),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CustomerNotificationsScreen(
          customerUid: username.trim(),
        ),
      ),
    );
  }


  // ==========================================================
  // DEVICE TYPE DETECTION
  // ==========================================================

  static const _lockStateDps = [
    '47',
    '18',
    '2',
    '15',
    '36',
  ];

  bool _isLockCategory(
      String? category, [
        Map? dps,
      ]) {
    final cat =
        category?.toLowerCase() ?? '';

    if (cat == 'ms' ||
        cat == 'jtmspro' ||
        cat.contains('lock')) {
      return true;
    }

    if (dps != null) {
      for (final key in _lockStateDps) {
        if (dps.containsKey(key)) {
          return true;
        }
      }
    }

    return false;
  }

  bool _isPureCameraDevice(
      String? category,
      Map? dps,
      ) {
    final cat =
        category?.toLowerCase() ?? '';

    if (cat == 'sp' ||
        cat == 'dgnbj') {
      return true;
    }

    if (dps != null &&
        dps.containsKey('212')) {
      final hasLockDp =
      _lockStateDps.any(
            (k) => dps.containsKey(k),
      );

      return !hasLockDp;
    }

    return false;
  }

  // ==========================================================
  // SNACKBAR
  // ==========================================================

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  // ==========================================================
// REMOVE DEVICE
// ==========================================================

  Future<void> _removeDevice(_DeviceInfo info) async {
    if (info.devId.isEmpty) {
      _showSnackBar('Device ID not found');
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Device'),
        content: Text(
          'Are you sure you want to remove "${info.title}" from your home?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await TuyaFlutterHaSdk.removeDevice(
        devId: info.devId,
      );

      debugPrint('Device removed successfully: ${info.devId}');

      if (!mounted) return;

      _showSnackBar('${info.title} removed successfully');

      await _loadRealDevices();
    } catch (e) {
      debugPrint('Remove device error: $e');

      if (!mounted) return;

      _showSnackBar('Failed to remove device: $e');
    }
  }

  // ==========================================================
  // DEVICE CARD TAP
  // ==========================================================

  Future<void> _onDeviceCardTap(
      _DeviceInfo info) async {
    if (info.devId.isEmpty) return;

    final dps = info.dps;

    String? realCategory;

    try {
      const lockExtras =
      MethodChannel(
        'xrda3_smart_lock/lock_extras',
      );

      realCategory =
      await lockExtras.invokeMethod<String>(
        'getDeviceCategory',
        {
          'devId': info.devId,
        },
      );
    } catch (e) {
      debugPrint(
        'getDeviceCategory failed: $e',
      );
    }

    final effectiveCategory =
    (realCategory != null &&
        realCategory.isNotEmpty)
        ? realCategory
        : info.category;

    final isLock =
    _isLockCategory(
      effectiveCategory,
      dps,
    );

    final isPureCamera =
        !isLock &&
            _isPureCameraDevice(
              effectiveCategory,
              dps,
            );

    // ========================================================
    // PURE CAMERA
    // ========================================================

    if (isPureCamera) {
      try {
        const lockExtras =
        MethodChannel(
          'xrda3_smart_lock/lock_extras',
        );

        await lockExtras.invokeMethod(
          'launchDoorbellCall',
          {
            'devId': info.devId,
            'mode': 'live',
            'deviceName': info.title,
          },
        );
      } catch (e) {
        _showSnackBar(
          'Could not open live view: $e',
        );
      }

      return;
    }

    // ========================================================
    // OPEN DEVICE SCREEN
    // ========================================================

    final screen = isLock
        ? SmartLockScreen(
      devId: info.devId,
      deviceName: info.title,
      homeId: _homeId,
    )
        : DeviceControlScreen(
      devId: info.devId,
      deviceName: info.title,
    );

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => screen,
      ),
    );

    _loadRealDevices();
  }

  // ==========================================================
  // BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics:
                const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  24,
                ),
                child: Column(
                  crossAxisAlignment:
                  CrossAxisAlignment.start,
                  children: [
                    _TopBar(
                      onAddTap: _addDevice,
                      onNotificationTap: _openNotifications,
                    ),

                    const SizedBox(height: 18),

                    // Dynamic username
                    _GreetingCard(
                      username: _username,
                    ),

                    const SizedBox(height: 18),

                    GestureDetector(
                      onTap: _openServiceRepair,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.04),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            // Service & Repair icon
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: kIndigo.withOpacity(0.10),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: const Icon(
                                Icons.home_repair_service_outlined,
                                color: kIndigo,
                                size: 24,
                              ),
                            ),

                            const SizedBox(width: 12),

                            // Title and subtitle
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Service & Repair',
                                    style: TextStyle(
                                      color: Color(0xFF1B1D29),
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),

                                  SizedBox(height: 4),

                                  Text(
                                    'Report a lock issue and view repair requests',
                                    style: TextStyle(
                                      color: Color(0xFF9AA0B4),
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(width: 8),

                            // Right arrow
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              color: Color(0xFF9AA0B4),
                              size: 16,
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    _SectionHeader(
                      title: "My Devices",
                      onTap: () {},
                    ),

                    const SizedBox(height: 12),

                    _DevicesRow(
                      rotation: _rotation,
                      onRotate: (delta) {
                        setState(() {
                          _rotation += delta;
                        });
                      },
                      onSegmentTap: (_) =>
                          _openHomeScreen(),
                      onDeviceTap:
                      _onDeviceCardTap,
                      devices: _devices,
                      isLoading: _loadingDevices,
                      onAddDevice: _addDevice,
                      onRemoveDevice: _removeDevice,
                    ),
                  ],
                ),
              ),
            ),

            // ==================================================
            // BOTTOM NAVIGATION
            // ==================================================

            _BottomNavBar(
              currentIndex: _bottomNavIndex,
              onTap: (i) {
                setState(() {
                  _bottomNavIndex = i;
                });

                if (i == 1) {
                  _openHomeScreen();
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// TOP BAR
// ============================================================

class _TopBar extends StatelessWidget {
  final VoidCallback onAddTap;
  final VoidCallback onNotificationTap;

  const _TopBar({
    required this.onAddTap,
    required this.onNotificationTap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment:
      MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius:
                BorderRadius.circular(10),
                gradient:
                const LinearGradient(
                  colors: [
                    kIndigo,
                    kIndigoDark,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: const Icon(
                Icons.shield_rounded,
                color: Colors.white,
                size: 19,
              ),
            ),

            const SizedBox(width: 8),

            const Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                Text(
                  "SECURIS",
                  style: TextStyle(
                    color: Color(0xFF1B1D29),
                    fontSize: 15,
                    fontWeight:
                    FontWeight.w800,
                    letterSpacing: 1.1,
                    height: 1,
                  ),
                ),
                Text(
                  "GLOBAL",
                  style: TextStyle(
                    color: Color(0xFF9AA0B4),
                    fontSize: 9,
                    fontWeight:
                    FontWeight.w600,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ],
        ),

        Row(
          children: [
            _CircleIconButton(
              icon: Icons.notifications_none_rounded,
              badgeCount: 3,
              onTap: onNotificationTap,
            ),

            const SizedBox(width: 10),

            _CircleIconButton(
              icon: Icons.add_rounded,
              filled: true,
              onTap: onAddTap,
            ),
          ],
        ),
      ],
    );
  }
}

// ============================================================
// CIRCLE ICON BUTTON
// ============================================================

class _CircleIconButton
    extends StatelessWidget {
  final IconData icon;
  final int? badgeCount;
  final bool filled;
  final VoidCallback onTap;

  const _CircleIconButton({
    required this.icon,
    required this.onTap,
    this.badgeCount,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: filled
                  ? kIndigo
                  : Colors.white,
              boxShadow: [
                BoxShadow(
                  color:
                  Colors.black.withOpacity(
                    0.06,
                  ),
                  blurRadius: 10,
                  offset:
                  const Offset(0, 3),
                ),
              ],
            ),
            child: Icon(
              icon,
              color: filled
                  ? Colors.white
                  : const Color(
                0xFF3A3F52,
              ),
              size: 22,
            ),
          ),

          if (badgeCount != null)
            Positioned(
              right: 0,
              top: 0,
              child: Container(
                padding:
                const EdgeInsets.all(3),
                decoration:
                const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.redAccent,
                ),
                constraints:
                const BoxConstraints(
                  minWidth: 16,
                  minHeight: 16,
                ),
                child: Text(
                  "$badgeCount",
                  textAlign:
                  TextAlign.center,
                  style:
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight:
                    FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================
// GREETING CARD
// ============================================================

class _GreetingCard
    extends StatelessWidget {
  final String username;

  const _GreetingCard({
    required this.username,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius:
        BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color:
            kIndigo.withOpacity(0.18),
            blurRadius: 22,
            offset:
            const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            height: 150,
            padding:
            const EdgeInsets.fromLTRB(
              18,
              18,
              18,
              30,
            ),
            decoration: BoxDecoration(
              borderRadius:
              const BorderRadius.vertical(
                top: Radius.circular(26),
              ),
              gradient:
              const LinearGradient(
                colors: [
                  kIndigoDark,
                  kIndigo,
                ],
                begin:
                Alignment.topLeft,
                end:
                Alignment.bottomRight,
              ),
              image:
              DecorationImage(
                image:
                const NetworkImage(
                  "https://images.unsplash.com/photo-1600585154340-be6161a56a0c?w=800&q=60",
                ),
                fit: BoxFit.cover,
                colorFilter:
                ColorFilter.mode(
                  kIndigoDark.withOpacity(
                    0.55,
                  ),
                  BlendMode.darken,
                ),
                onError: (_, __) {},
              ),
            ),

            // ==================================================
            // DYNAMIC USERNAME
            // ==================================================

            child: Align(
              alignment:
              Alignment.centerLeft,
              child: Column(
                crossAxisAlignment:
                CrossAxisAlignment.start,
                mainAxisAlignment:
                MainAxisAlignment.center,
                children: [
                  Text(
                    "Good Morning, $username 👋",
                    style:
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight:
                      FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 4),

                  const Text(
                    "Welcome to your smart home",
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ),

          Transform.translate(
            offset:
            const Offset(0, -18),
            child: Container(
              margin:
              const EdgeInsets.symmetric(
                horizontal: 14,
              ),
              padding:
              const EdgeInsets.symmetric(
                vertical: 14,
              ),
              decoration:
              BoxDecoration(
                color: Colors.white,
                borderRadius:
                BorderRadius.circular(
                  18,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black
                        .withOpacity(0.05),
                    blurRadius: 12,
                    offset:
                    const Offset(0, 4),
                  ),
                ],
              ),
              child: const Row(
                mainAxisAlignment:
                MainAxisAlignment
                    .spaceAround,
                children: [
                  _WeatherItem(
                    icon:
                    Icons.wb_cloudy_rounded,
                    iconColor:
                    Color(0xFFFFB020),
                    value: "28°C",
                    label:
                    "Partly Cloudy",
                  ),

                  _VDivider(),

                  _WeatherItem(
                    icon:
                    Icons.air_rounded,
                    iconColor:
                    kGreen,
                    value: "Excellent",
                    label:
                    "Outdoor PM2.5",
                  ),

                  _VDivider(),

                  _WeatherItem(
                    icon:
                    Icons.water_drop_rounded,
                    iconColor:
                    kIndigo,
                    value: "60%",
                    label:
                    "Humidity",
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// VERTICAL DIVIDER
// ============================================================

class _VDivider
    extends StatelessWidget {
  const _VDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 32,
      color: const Color(
        0xFFEDEEF3,
      ),
    );
  }
}

// ============================================================
// WEATHER ITEM
// ============================================================

class _WeatherItem
    extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String value;
  final String label;

  const _WeatherItem({
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(
          icon,
          color: iconColor,
          size: 20,
        ),

        const SizedBox(height: 6),

        Text(
          value,
          style:
          const TextStyle(
            color:
            Color(0xFF1B1D29),
            fontWeight:
            FontWeight.bold,
            fontSize: 12.5,
          ),
        ),

        const SizedBox(height: 2),

        Text(
          label,
          style:
          const TextStyle(
            color:
            Color(0xFF9AA0B4),
            fontSize: 9.5,
          ),
        ),
      ],
    );
  }
}

// ============================================================
// SECTION HEADER
// ============================================================

class _SectionHeader
    extends StatelessWidget {
  final String title;
  final VoidCallback onTap;

  const _SectionHeader({
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisAlignment:
        MainAxisAlignment.end,
        children: [
          Text(
            title,
            style:
            const TextStyle(
              color:
              Color(0xFF1B1D29),
              fontSize: 16.5,
              fontWeight:
              FontWeight.bold,
            ),
          ),

          const SizedBox(width: 4),

          const Icon(
            Icons.chevron_right_rounded,
            color:
            Color(0xFFB3B7C6),
            size: 22,
          ),
        ],
      ),
    );
  }
}

// ============================================================
// DEVICES ROW
// ============================================================

class _DevicesRow
    extends StatelessWidget {
  final double rotation;
  final ValueChanged<double> onRotate;
  final ValueChanged<int> onSegmentTap;
  final ValueChanged<_DeviceInfo>
  onDeviceTap;
  final List<_DeviceInfo> devices;
  final bool isLoading;
  final VoidCallback onAddDevice;
  final ValueChanged<_DeviceInfo> onRemoveDevice;

  const _DevicesRow({
    required this.rotation,
    required this.onRotate,
    required this.onSegmentTap,
    required this.onDeviceTap,
    required this.devices,
    required this.isLoading,
    required this.onAddDevice,
    required this.onRemoveDevice,
  });

  @override
  Widget build(BuildContext context) {
    const kPageLeftPadding = 16.0;
    const kExtraLeftPull = 20.0;
    const kLeftShift =
        kPageLeftPadding +
            kExtraLeftPull;
    const kRadialWidth = 150.0;
    const kRadialHeight = 380.0;

    return Row(
      crossAxisAlignment:
      CrossAxisAlignment.start,
      children: [
        Transform.translate(
          offset:
          const Offset(-kLeftShift, 0),
          child: SizedBox(
            width:
            kRadialWidth +
                kLeftShift,
            height: kRadialHeight,
            child:
            _RadialDeviceMenu(
              rotation: rotation,
              onRotate: onRotate,
              onSegmentTap:
              onSegmentTap,
            ),
          ),
        ),

        const SizedBox(width: 6),

        Expanded(
          child: _buildDeviceList(),
        ),
      ],
    );
  }
}

extension on _DevicesRow {
  Widget _buildDeviceList() {
    // Pahilya load la devices nastana loader
    if (isLoading && devices.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: kIndigo,
            ),
          ),
        ),
      );
    }

    // Ekhi device pair/connected nahi
    if (devices.isEmpty) {
      return _EmptyDevicesCard(onAddDevice: onAddDevice);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < devices.length; i++) ...[
          _DeviceCard(
            info: devices[i],
            onTap: () => onDeviceTap(devices[i]),
            onRemove: () => onRemoveDevice(devices[i]),
          ),
          if (i != devices.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }
}

// ============================================================
// EMPTY DEVICES CARD
// ============================================================

class _EmptyDevicesCard extends StatelessWidget {
  final VoidCallback onAddDevice;

  const _EmptyDevicesCard({required this.onAddDevice});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: kIndigo.withOpacity(0.10),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.link_off_rounded,
              color: kIndigo,
              size: 26,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'No devices paired',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF1B1D29),
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'No device is connected yet. Tap below to pair your first device.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF9AA0B4),
              fontSize: 10.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: kIndigo,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onAddDevice,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'Add Device',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// RADIAL SEGMENT
// ============================================================

class _RadialSegment {
  final String label;
  final IconData icon;
  final Color color;

  const _RadialSegment(
      this.label,
      this.icon,
      this.color,
      );
}

const _radialSegments = [
  _RadialSegment(
    "Smart Lock",
    Icons.lock_outline,
    kIndigo,
  ),
  _RadialSegment(
    "Video Door Phone",
    Icons.videocam_outlined,
    kTeal,
  ),
  _RadialSegment(
    "Sensors",
    Icons.sensors,
    kGreen,
  ),
  _RadialSegment(
    "Cameras",
    Icons.camera_alt_outlined,
    kOrange,
  ),
];

// ============================================================
// RADIAL DEVICE MENU
// ============================================================

class _RadialDeviceMenu
    extends StatelessWidget {
  final double rotation;
  final ValueChanged<double> onRotate;
  final ValueChanged<int> onSegmentTap;

  const _RadialDeviceMenu({
    required this.rotation,
    required this.onRotate,
    required this.onSegmentTap,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder:
          (context, constraints) {
        final w =
            constraints.maxWidth;

        final h =
        constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 300.0;

        final centerX = w * 0.08;
        final centerY = h / 2;

        final outerRadius =
        math.min(
          h / 2 - 6,
          w * 1.05,
        );

        final innerRadius =
            outerRadius * 0.42;

        final center = Offset(
          centerX,
          centerY,
        );

        return GestureDetector(
          onPanUpdate: (details) {
            onRotate(
              details.delta.dy / 120,
            );
          },
          child: Stack(
            clipBehavior:
            Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter:
                  _RadialMenuPainter(
                    segments:
                    _radialSegments,
                    center: center,
                    outerRadius:
                    outerRadius,
                    innerRadius:
                    innerRadius,
                    rotation:
                    rotation,
                  ),
                ),
              ),

              ..._buildSegmentLabels(
                center,
                outerRadius,
                innerRadius,
              ),

              Positioned(
                left: centerX -
                    innerRadius *
                        0.82,
                top: centerY -
                    innerRadius *
                        0.82,
                child: Container(
                  width:
                  innerRadius *
                      1.64,
                  height:
                  innerRadius *
                      1.64,
                  decoration:
                  BoxDecoration(
                    shape:
                    BoxShape.circle,
                    color:
                    Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors
                            .black
                            .withOpacity(
                          0.10,
                        ),
                        blurRadius: 16,
                        offset:
                        const Offset(
                          0,
                          4,
                        ),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Container(
                      width:
                      innerRadius *
                          0.75,
                      height:
                      innerRadius *
                          0.75,
                      decoration:
                      const BoxDecoration(
                        shape:
                        BoxShape.circle,
                        gradient:
                        LinearGradient(
                          colors: [
                            kIndigo,
                            kIndigoDark,
                          ],
                          begin:
                          Alignment
                              .topLeft,
                          end:
                          Alignment
                              .bottomRight,
                        ),
                      ),
                      child:
                      const Icon(
                        Icons
                            .shield_rounded,
                        color:
                        Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildSegmentLabels(
      Offset center,
      double outerRadius,
      double innerRadius,
      ) {
    final widgets =
    <Widget>[];

    final midR =
        (outerRadius +
            innerRadius) /
            2;

    final sweep =
        math.pi /
            _radialSegments
                .length;

    final labelWidth =
    math.min(
      96.0,
      math.max(
        78.0,
        outerRadius * 0.55,
      ),
    );

    const labelHeight = 72.0;

    for (var i = 0;
    i < _radialSegments.length;
    i++) {
      final segment =
      _radialSegments[i];

      final startAngle =
          -math.pi / 2 +
              sweep * i +
              rotation;

      final midAngle =
          startAngle +
              sweep / 2;

      final dx =
          center.dx +
              midR *
                  math.cos(
                    midAngle,
                  );

      final dy =
          center.dy +
              midR *
                  math.sin(
                    midAngle,
                  );

      widgets.add(
        Positioned(
          left:
          dx -
              labelWidth / 2,
          top:
          dy -
              labelHeight / 2,
          child:
          GestureDetector(
            behavior:
            HitTestBehavior
                .translucent,
            onTap: () =>
                onSegmentTap(i),
            child: SizedBox(
              width:
              labelWidth,
              height:
              labelHeight,
              child: Column(
                mainAxisAlignment:
                MainAxisAlignment
                    .center,
                mainAxisSize:
                MainAxisSize.min,
                children: [
                  Icon(
                    segment.icon,
                    color:
                    Colors.white,
                    size: 21,
                  ),

                  const SizedBox(
                    height: 4,
                  ),

                  Text(
                    segment.label,
                    textAlign:
                    TextAlign
                        .center,
                    maxLines: 2,
                    overflow:
                    TextOverflow
                        .ellipsis,
                    style:
                    const TextStyle(
                      color:
                      Colors.white,
                      fontSize:
                      12.5,
                      fontWeight:
                      FontWeight
                          .w700,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return widgets;
  }
}

// ============================================================
// RADIAL MENU PAINTER
// ============================================================

class _RadialMenuPainter
    extends CustomPainter {
  final List<_RadialSegment>
  segments;
  final Offset center;
  final double outerRadius;
  final double innerRadius;
  final double rotation;

  _RadialMenuPainter({
    required this.segments,
    required this.center,
    required this.outerRadius,
    required this.innerRadius,
    required this.rotation,
  });

  @override
  void paint(
      Canvas canvas,
      Size size,
      ) {
    final ringRadius =
        (outerRadius +
            innerRadius) /
            2;

    final strokeWidth =
        outerRadius -
            innerRadius;

    final sweep =
        math.pi /
            segments.length;

    const gap = 0.035;

    for (var i = 0;
    i < segments.length;
    i++) {
      final startAngle =
          -math.pi / 2 +
              sweep * i +
              rotation +
              gap / 2;

      final paint = Paint()
        ..style =
            PaintingStyle.stroke
        ..strokeWidth =
            strokeWidth
        ..strokeCap =
            StrokeCap.butt
        ..color =
            segments[i].color;

      canvas.drawArc(
        Rect.fromCircle(
          center: center,
          radius: ringRadius,
        ),
        startAngle,
        sweep - gap,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(
      covariant _RadialMenuPainter
      oldDelegate,
      ) {
    return oldDelegate.rotation !=
        rotation ||
        oldDelegate.center !=
            center ||
        oldDelegate.outerRadius !=
            outerRadius;
  }
}

// ============================================================
// DEVICE INFO
// ============================================================

class _DeviceInfo {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final String statusLabel;
  final IconData statusIcon;
  final Color statusColor;
  final String devId;
  final String? category;
  final Map? dps;

  const _DeviceInfo({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.statusLabel,
    required this.statusIcon,
    required this.statusColor,
    this.devId = '',
    this.category,
    this.dps,
  });
}
// ============================================================
// DEVICE CARD
// ============================================================

class _DeviceCard extends StatelessWidget {
  final _DeviceInfo info;
  final VoidCallback? onTap;
  final VoidCallback onRemove;

  const _DeviceCard({
    required this.info,
    this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // DEVICE ICON
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: info.accent.withOpacity(0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                info.icon,
                color: info.accent,
                size: 21,
              ),
            ),

            const SizedBox(width: 8),

            // DEVICE INFORMATION
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // FULL DEVICE NAME
                  Text(
                    info.title,
                    maxLines: 3,
                    softWrap: true,
                    overflow: TextOverflow.visible,
                    style: const TextStyle(
                      color: Color(0xFF1B1D29),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      height: 1.2,
                    ),
                  ),

                  const SizedBox(height: 3),

                  Text(
                    info.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF9AA0B4),
                      fontSize: 10,
                    ),
                  ),

                  const SizedBox(height: 6),

                  // DEVICE STATUS
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: info.statusColor.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          info.statusIcon,
                          size: 9,
                          color: info.statusColor,
                        ),

                        const SizedBox(width: 4),

                        Flexible(
                          child: Text(
                            info.statusLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: info.statusColor,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // THREE DOT SETTINGS MENU
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: 40,
              ),
              tooltip: 'Device options',
              icon: const Icon(
                Icons.more_vert_rounded,
                color: Color(0xFF7B8194),
                size: 21,
              ),
              onSelected: (value) {
                if (value == 'remove') {
                  onRemove();
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem<String>(
                  value: 'remove',
                  child: Row(
                    children: [
                      Icon(
                        Icons.delete_outline,
                        color: Colors.red,
                        size: 20,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Remove Device',
                        style: TextStyle(
                          color: Colors.red,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// SMART SCENE CARD
// ============================================================

class _SceneCard
    extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sub;
  final Color color;

  const _SceneCard({
    required this.icon,
    required this.label,
    required this.sub,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
      const EdgeInsets.all(14),
      decoration:
      BoxDecoration(
        color: Colors.white,
        borderRadius:
        BorderRadius.circular(
          18,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black
                .withOpacity(0.04),
            blurRadius: 10,
            offset:
            const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration:
            BoxDecoration(
              color: color.withOpacity(
                0.12,
              ),
              borderRadius:
              BorderRadius.circular(
                12,
              ),
            ),
            child: Icon(
              icon,
              color: color,
              size: 20,
            ),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment
                  .start,
              children: [
                Text(
                  label,
                  style:
                  const TextStyle(
                    color: Color(
                      0xFF1B1D29,
                    ),
                    fontWeight:
                    FontWeight.bold,
                    fontSize: 12.5,
                  ),
                ),

                Text(
                  sub,
                  style:
                  const TextStyle(
                    color: Color(
                      0xFF9AA0B4,
                    ),
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// BOTTOM NAV BAR
// ============================================================

class _BottomNavBar
    extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _BottomNavBar({
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
      const EdgeInsets.fromLTRB(
        20,
        10,
        20,
        14,
      ),
      decoration:
      BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black
                .withOpacity(0.05),
            blurRadius: 14,
            offset:
            const Offset(0, -4),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment:
        MainAxisAlignment
            .spaceBetween,
        children: [
          _NavItem(
            icon:
            Icons.home_rounded,
            label: "Home",
            selected:
            currentIndex == 0,
            onTap: () => onTap(0),
          ),

          _NavItem(
            icon:
            Icons.widgets_outlined,
            label: "Devices",
            selected:
            currentIndex == 1,
            onTap: () => onTap(1),
          ),

          GestureDetector(
            onTap: () => onTap(2),
            child: Container(
              width: 52,
              height: 52,
              decoration:
              const BoxDecoration(
                shape:
                BoxShape.circle,
                gradient:
                LinearGradient(
                  colors: [
                    kIndigo,
                    kIndigoDark,
                  ],
                  begin:
                  Alignment
                      .topLeft,
                  end:
                  Alignment
                      .bottomRight,
                ),
              ),
              child:
              const Icon(
                Icons.shield_rounded,
                color:
                Colors.white,
                size: 24,
              ),
            ),
          ),

          _NavItem(
            icon: Icons
                .auto_awesome_outlined,
            label: "Smart",
            selected:
            currentIndex == 3,
            onTap: () => onTap(3),
          ),

          _NavItem(
            icon: Icons
                .person_outline_rounded,
            label: "Me",
            selected:
            currentIndex == 4,
            onTap: () => onTap(4),
          ),
        ],
      ),
    );
  }
}

class _NavItem
    extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? kIndigo
        : const Color(
      0xFFB3B7C6,
    );

    return GestureDetector(
      onTap: onTap,
      behavior:
      HitTestBehavior.opaque,
      child: Column(
        mainAxisSize:
        MainAxisSize.min,
        children: [
          Icon(
            icon,
            color: color,
            size: 22,
          ),

          const SizedBox(
            height: 3,
          ),

          Text(
            label,
            style:
            TextStyle(
              color: color,
              fontSize: 10,
              fontWeight:
              FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}