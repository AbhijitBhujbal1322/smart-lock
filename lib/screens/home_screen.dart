import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';
import 'device_control_screen.dart';
import 'device_pairing_screen.dart';
import 'login_screen.dart';
import 'smart_lock_screen.dart';

class DeviceTypeOption {
  final String key;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> gradient;

  const DeviceTypeOption({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
  });
}

const List<DeviceTypeOption> kDeviceTypes = [
  DeviceTypeOption(
    key: "smart_lock",
    title: "Smart Lock",
    subtitle: "Add Security Locks",
    icon: Icons.lock_outline,
    gradient: [Color(0xFF6D5DF6), Color(0xFF8B5CF6)],
  ),
  DeviceTypeOption(
    key: "video_door_phone",
    title: "Video Door Phone",
    subtitle: "Add Door Phones\n& Intercoms",
    icon: Icons.videocam_outlined,
    gradient: [Color(0xFF14B8A6), Color(0xFF0D9488)],
  ),
  DeviceTypeOption(
    key: "sensors",
    title: "Sensors",
    subtitle: "Add Door, Motion,\nSmoke & More",
    icon: Icons.sensors_rounded,
    gradient: [Color(0xFF22C55E), Color(0xFF16A34A)],
  ),
  DeviceTypeOption(
    key: "cameras",
    title: "Cameras",
    subtitle: "Add IP Cameras\n& Wi-Fi Cameras",
    icon: Icons.videocam_rounded,
    gradient: [Color(0xFFFB923C), Color(0xFFF97316)],
  ),
];

const kWheelIndigo = Color(0xFF6D5DF6);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  dynamic _userInfo;
  List<Map<String, dynamic>> _devices = [];
  int? _homeId;
  bool _loading = true;

  bool isLocked = true;
  double dragPosition = 0;
  double maxDragPosition = 0;
  int _selectedIndex = 0;

  late AnimationController _glowController;
  late Animation<double> _glowAnimation;

  double _wheelRotation = 0;
  double? _wheelLastTouchAngle;
  late final AnimationController _wheelSnapController;
  Animation<double>? _wheelSnapAnimation;
  bool _wheelSelectionInProgress = false;
  bool _navigatingToPairing = false;

  // getHomeList yashasvi jhala ka? Network error aala tar he false rahte,
  // ani ashya veli NAVIN home banvaycha nahi.
  bool _homeListLoaded = false;

  static const _wheelSweep = math.pi / 2;

  static const _wheelBaseCenterAngles = [
    -math.pi / 2,
    0.0,
    math.pi / 2,
    math.pi,
  ];

  @override
  void initState() {
    super.initState();
    _loadData();

    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    _glowAnimation = Tween<double>(begin: 0, end: 1).animate(_glowController);

    _wheelSnapController =
    AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..addListener(() {
      if (_wheelSnapAnimation != null) {
        setState(() {
          _wheelRotation = _wheelSnapAnimation!.value;
        });
      }
    });
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);

    try {
      final user = await TuyaFlutterHaSdk.getCurrentUser();
      final homes = await TuyaFlutterHaSdk.getHomeList();
      _homeListLoaded = true;

      int? homeId;
      List<Map<String, dynamic>> devices = [];

      if (homes.isNotEmpty) {
        homeId = homes.first['homeId'] as int? ?? homes.first['id'] as int?;

        if (homeId != null) {
          devices = await TuyaFlutterHaSdk.getHomeDevices(homeId: homeId);
        }
      }

      if (!mounted) return;

      setState(() {
        _userInfo = user;
        _homeId = homeId;
        _devices = devices;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Load error: $e');

      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await TuyaFlutterHaSdk.userLogout();

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    } catch (e) {
      _showSnackBar('Sign out failed: $e');
    }
  }

  Future<void> _removeDevice(String devId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Device'),
        content: const Text('Remove this device from your home?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await TuyaFlutterHaSdk.removeDevice(devId: devId);

      _showSnackBar('Device removed');
      _loadData();
    } catch (e) {
      _showSnackBar('Failed to remove: $e');
    }
  }

  // DPs that indicate this device is a lock
  static const _lockStateDps = ['47', '18', '2', '15', '36'];

  bool _isLockCategory(String? category, [Map? dps]) {
    final cat = category?.toLowerCase() ?? '';

    if (cat == 'ms' || cat == 'jtmspro' || cat.contains('lock')) {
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

  bool _isPureCameraDevice(String? category, Map? dps) {
    final cat = category?.toLowerCase() ?? '';

    if (cat == 'sp' || cat == 'dgnbj') {
      return true;
    }

    if (dps != null && dps.containsKey('212')) {
      final hasLockDp = _lockStateDps.any((k) => dps.containsKey(k));

      return !hasLockDp;
    }

    return false;
  }

  IconData _deviceIcon(String? category) {
    final cat = category?.toLowerCase() ?? '';

    if (_isLockCategory(category)) {
      return Icons.lock_outline;
    }

    switch (cat) {
      case 'dj':
        return Icons.lightbulb_outline;

      case 'cz':
        return Icons.power_outlined;

      case 'kg':
        return Icons.toggle_on_outlined;

      case 'cl':
        return Icons.curtains;

      case 'wk':
        return Icons.thermostat;

      case 'sp':
        return Icons.videocam_outlined;

      default:
        return Icons.devices_other;
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ============================================================
  // ADD DEVICE FLOW
  // ============================================================

  Future<void> _onWheelDeviceSelected(DeviceTypeOption selectedType) async {
    if (_navigatingToPairing) return;

    _navigatingToPairing = true;

    int? homeId = _homeId;

    // Home list network error mule aali nasel tar aadhi parat try kar.
    // Asa na kelyas pratyek network error la NAVIN home banta,
    // ani device dusrya home madhe pair hoto (My Devices madhe disat nahi).
    if (homeId == null && !_homeListLoaded) {
      try {
        final homes = await TuyaFlutterHaSdk.getHomeList();
        _homeListLoaded = true;
        if (homes.isNotEmpty) {
          homeId = homes.first['homeId'] as int? ?? homes.first['id'] as int?;
          if (mounted) setState(() => _homeId = homeId);
        }
      } catch (e) {
        debugPrint('getHomeList retry failed: $e');
        _showSnackBar('Network error. Please check internet and try again.');
        _navigatingToPairing = false;
        return;
      }
    }

    if (homeId == null) {
      try {
        _showSnackBar('Setting up your home…');

        homeId = await TuyaFlutterHaSdk.createHome(
          name: 'My Home',
          longitude: 0.0,
          latitude: 0.0,
          geoName: '',
          rooms: ['Default Room'],
        );

        if (mounted) {
          setState(() => _homeId = homeId);
        }
      } catch (e) {
        debugPrint('Create home error: $e');

        _showSnackBar('Could not create home: $e');

        _navigatingToPairing = false;
        return;
      }
    }

    if (!mounted) {
      _navigatingToPairing = false;
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DevicePairingScreen(homeId: homeId!)),
    );

    _navigatingToPairing = false;

    if (!mounted) return;

    // Pairing screen band jhalyavar wheel screen pan band kar
    // ani thet home page (My Devices list) var parat ja.
    // HomeScreenPage madhe _addDevice() nantar _loadRealDevices()
    // chalto, tyamule navin device list madhe lagech disel.
    Navigator.pop(context, true);
  }

  // ============================================================
  // WHEEL GESTURE HANDLING
  // ============================================================

  void _wheelOnPanStart(DragStartDetails details, Offset center) {
    _wheelSnapController.stop();

    _wheelLastTouchAngle = math.atan2(
      details.localPosition.dy - center.dy,
      details.localPosition.dx - center.dx,
    );
  }

  static const double _wheelRotationSensitivity = 0.5;

  void _wheelOnPanUpdate(DragUpdateDetails details, Offset center) {
    final angleNow = math.atan2(
      details.localPosition.dy - center.dy,
      details.localPosition.dx - center.dx,
    );

    if (_wheelLastTouchAngle != null) {
      var delta = angleNow - _wheelLastTouchAngle!;

      if (delta > math.pi) {
        delta -= 2 * math.pi;
      }

      if (delta < -math.pi) {
        delta += 2 * math.pi;
      }

      setState(() {
        _wheelRotation += delta * _wheelRotationSensitivity;
      });
    }

    _wheelLastTouchAngle = angleNow;
  }

  void _wheelOnPanEnd(DragEndDetails details) {
    _wheelLastTouchAngle = null;

    final index = _wheelSegmentIndexAtTop();

    _wheelConfirmSelection(index);
  }

  int _wheelSegmentIndexAtTop() {
    final target = _wheelNormalize(-math.pi / 2 - _wheelRotation);

    var best = 0;
    var bestDiff = double.infinity;

    for (var i = 0; i < _wheelBaseCenterAngles.length; i++) {
      final diff = _wheelAngleDiff(target, _wheelBaseCenterAngles[i]);

      if (diff < bestDiff) {
        bestDiff = diff;
        best = i;
      }
    }

    return best;
  }

  double _wheelRotationToBringToTop(int index) {
    return -math.pi / 2 - _wheelBaseCenterAngles[index];
  }

  double _wheelNormalize(double a) {
    while (a > math.pi) {
      a -= 2 * math.pi;
    }

    while (a < -math.pi) {
      a += 2 * math.pi;
    }

    return a;
  }

  double _wheelAngleDiff(double a, double b) {
    var d = (a - b).abs();

    if (d > math.pi) {
      d = 2 * math.pi - d;
    }

    return d;
  }

  void _wheelConfirmSelection(int index) {
    if (_wheelSelectionInProgress) return;

    _wheelSelectionInProgress = true;

    _wheelSnapController.stop();

    final target = _wheelRotationToBringToTop(index);

    _wheelSnapAnimation = Tween<double>(begin: _wheelRotation, end: target)
        .animate(
      CurvedAnimation(
        parent: _wheelSnapController,
        curve: Curves.easeOutBack,
      ),
    );

    _wheelSnapController.forward(from: 0);

    final type = kDeviceTypes[index];

    Future.delayed(_wheelSnapController.duration!, () {
      if (!mounted) return;

      _wheelSelectionInProgress = false;

      _onWheelDeviceSelected(type);
    });
  }

  void _wheelSelectDirectly(int index) {
    _wheelConfirmSelection(index);
  }

  void _wheelHandleTap(Offset localPosition, Offset center) {
    final angle = _wheelNormalize(
      math.atan2(localPosition.dy - center.dy, localPosition.dx - center.dx) -
          _wheelRotation,
    );

    var best = 0;
    var bestDiff = double.infinity;

    for (var i = 0; i < _wheelBaseCenterAngles.length; i++) {
      final diff = _wheelAngleDiff(angle, _wheelBaseCenterAngles[i]);

      if (diff < bestDiff) {
        bestDiff = diff;
        best = i;
      }
    }

    _wheelConfirmSelection(best);
  }

  List<Widget> _wheelBuildSegments(double wheelSize) {
    final radius = wheelSize / 2;

    final midR = radius * 0.62;

    final labelWidth = radius * 0.72;

    final widgets = <Widget>[];

    for (var i = 0; i < kDeviceTypes.length; i++) {
      final type = kDeviceTypes[i];

      final centerAngle = _wheelBaseCenterAngles[i] + _wheelRotation;

      final dx = radius + midR * math.cos(centerAngle);

      final dy = radius + midR * math.sin(centerAngle);

      widgets.add(
        Positioned(
          left: dx - labelWidth / 2,
          top: dy - labelWidth * 0.55,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _wheelSelectDirectly(i),
            child: SizedBox(
              width: labelWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(type.icon, color: Colors.white, size: wheelSize * 0.075),

                  SizedBox(height: wheelSize * 0.012),

                  Text(
                    type.title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: wheelSize * 0.045,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  SizedBox(height: wheelSize * 0.006),

                  Text(
                    type.subtitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.85),
                      fontSize: wheelSize * 0.032,
                      height: 1.25,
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

  // ============================================================
  // FULL WIDTH WHEEL SECTION
  // ============================================================

  Widget _buildDeviceWheelSection(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;

    // Wheel uses full available width.
    final wheelSize = screenWidth;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F2FB),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.15),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          const Text(
            "Add Device",
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: Color(0xFF1B1D29),
            ),
          ),

          const SizedBox(height: 8),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 44),
            child: Text(
              "Rotate the wheel to choose\n"
                  "the type of device you want to add",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),

          const SizedBox(height: 20),

          SizedBox(
            width: wheelSize,
            height: wheelSize,
            child: Builder(
              builder: (context) {
                final center = Offset(wheelSize / 2, wheelSize / 2);

                return GestureDetector(
                  onPanStart: (d) => _wheelOnPanStart(d, center),

                  onPanUpdate: (d) => _wheelOnPanUpdate(d, center),

                  onPanEnd: _wheelOnPanEnd,

                  onTapUp: (d) => _wheelHandleTap(d.localPosition, center),

                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: Size(wheelSize, wheelSize),
                        painter: _WheelPainter(rotation: _wheelRotation),
                      ),

                      ..._wheelBuildSegments(wheelSize),

                      Positioned(
                        top: -6,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: kWheelIndigo, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.15),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                      ),

                      Container(
                        width: wheelSize * 0.27,
                        height: wheelSize * 0.27,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.12),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Container(
                            width: wheelSize * 0.16,
                            height: wheelSize * 0.16,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [kWheelIndigo, Color(0xFF4C3FD6)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: const Icon(
                              Icons.shield_rounded,
                              color: Colors.white,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          const SizedBox(height: 16),

          Icon(Icons.back_hand_outlined, color: Colors.grey.shade400, size: 26),

          const SizedBox(height: 6),

          Text(
            "Rotate the wheel\n"
                "and release to select",
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.grey.shade500,
              fontSize: 12,
              height: 1.35,
            ),
          ),

          const SizedBox(height: 18),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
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
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: kWheelIndigo.withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lightbulb_outline_rounded,
                      color: kWheelIndigo,
                      size: 18,
                    ),
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: Text(
                      "You can always add more "
                          "devices later from here.",
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F2FB),
      body: Container(
        color: const Color(0xFFF3F2FB),
        child: SafeArea(
          child: _loading
              ? const Center(
            child: CircularProgressIndicator(
              color: kWheelIndigo,
            ),
          )
              : RefreshIndicator(
            color: kWheelIndigo,
            backgroundColor: Colors.white,
            onRefresh: _loadData,
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _buildDeviceWheelSection(context),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _glowController.dispose();
    _wheelSnapController.dispose();

    super.dispose();
  }
}

// ============================================================
// WHEEL PAINTER — 4 solid pie quadrants
// ============================================================

class _WheelPainter extends CustomPainter {
  final double rotation;

  const _WheelPainter({required this.rotation});

  static const _sweep = math.pi / 2;

  static const _baseCenterAngles = [-math.pi / 2, 0.0, math.pi / 2, math.pi];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    final radius = size.width / 2;

    for (var i = 0; i < kDeviceTypes.length; i++) {
      final startAngle = _baseCenterAngles[i] - _sweep / 2 + rotation;

      final type = kDeviceTypes[i];

      final paint = Paint()
        ..style = PaintingStyle.fill
        ..shader = LinearGradient(
          colors: type.gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(Rect.fromCircle(center: center, radius: radius));

      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..lineTo(
          center.dx + radius * math.cos(startAngle),
          center.dy + radius * math.sin(startAngle),
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: radius),
          startAngle,
          _sweep,
          false,
        )
        ..close();

      canvas.drawPath(path, paint);
    }

    final linePaint = Paint()
      ..color = const Color(0xFFF3F2FB)
      ..strokeWidth = 4;

    for (var i = 0; i < kDeviceTypes.length; i++) {
      final angle = _baseCenterAngles[i] - _sweep / 2 + rotation;

      canvas.drawLine(
        center,
        Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        ),
        linePaint,
      );
    }

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white.withOpacity(0.6);

    canvas.drawCircle(center, radius - 1, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _WheelPainter oldDelegate) =>
      oldDelegate.rotation != rotation;
}