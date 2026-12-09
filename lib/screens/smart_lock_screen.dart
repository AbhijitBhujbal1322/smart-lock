import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';

/// Dedicated lock control screen.
class SmartLockScreen extends StatefulWidget {
  final String devId;
  final String deviceName;
  final int? homeId;

  const SmartLockScreen({
    super.key,
    required this.devId,
    required this.deviceName,
    this.homeId,
  });

  @override
  State<SmartLockScreen> createState() => _SmartLockScreenState();
}

class _SmartLockScreenState extends State<SmartLockScreen>
    with SingleTickerProviderStateMixin,  WidgetsBindingObserver {
  static const _lockExtras =
  MethodChannel('xrda3_smart_lock/lock_extras');

  Map<String, dynamic>? _deviceInfo;
  Map<String, dynamic> _dps = {};
  bool _loading = true;
  bool _actionLoading = false;
  Timer? _refreshTimer;
  Timer? _bleCheckTimer;
  bool _isDialogOpen = false;
  DateTime? _lastDoorbellTime;
  // Recent lock events (alarms, unlock events) from DP updates
  final List<_LockEvent> _recentEvents = [];
  StreamSubscription? _dpEventSub;
  StreamSubscription? _nativeDpSub; // native watchDevice events

  // Unlock history from cloud
  List<Map<String, dynamic>> _unlockHistory = [];
  bool _historyLoading = false;

  // store live events
  Set<String> _eventKeys = {};
  // BLE connection status
  bool _bleConnected = false;

  // Remote unlock request listener
  StreamSubscription? _remoteUnlockSub;
  bool _remoteUnlockEnabled = false;
  int _remoteUnlockCountdown = 0;
  Timer? _countdownTimer;
  bool _isRemoteDialogOpen = false;

  // Animation
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  // Doorbell debounce — prevent multiple launches
  DateTime? _lastDoorbellLaunch;

  // Grace period: suppress DP-18 auto-relock updates right after user unlock
  DateTime? _unlockGraceUntil;

  @override
  void initState() {
    super.initState();

    // ================= EXISTING CODE =================
    WidgetsBinding.instance.addObserver(this);

    _registerRemoteUnlockListener();

    // ================= NEW ANIMATION CODE =================
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(
      begin: 0.95,
      end: 1.05,
    ).animate(
      CurvedAnimation(
        parent: _pulseController,
        curve: Curves.easeInOut,
      ),
    );

    // ================= EXISTING CODE =================
    const EventChannel dpEventChannel =
    EventChannel('tuya_flutter_ha_sdk/pairingEvents');

    _dpEventSub = dpEventChannel.receiveBroadcastStream().listen((event) {
      debugPrint("PairingChannel Event: $event");

      if (event is String && event.startsWith("onDpUpdate:")) {
        final jsonStr = event.replaceFirst("onDpUpdate:", "");

        try {
          final Map<String, dynamic> dpData =
          Map<String, dynamic>.from(jsonDecode(jsonStr));

          _onDpData(dpData);
        } catch (e) {
          debugPrint("Failed to parse DP update: $e");
        }
      }
    }, onError: (error) {
      debugPrint("DP event stream error: $error");
    });

    // Native kadun thet DP events (manual lock / unlock / alarm).
    // Plugin cha event channel band jhala tari he chalu rahte.
    const EventChannel nativeDpChannel =
    EventChannel('xrda3_smart_lock/dp_events');

    _nativeDpSub = nativeDpChannel.receiveBroadcastStream().listen((event) {
      if (event is! Map) return;
      if (event['devId']?.toString() != widget.devId) return;
      debugPrint('NativeDp Event: $event');
      try {
        final dpData = Map<String, dynamic>.from(
          jsonDecode(event['dps']?.toString() ?? '{}') as Map,
        );
        _onDpData(dpData);
      } catch (e) {
        debugPrint('Native DP parse error: $e');
      }
    }, onError: (error) {
      debugPrint('Native DP stream error: $error');
    });

    _initAndLoad();
  }

  /// DP update handle karto (plugin channel ani native channel donhi kadun).
  void _onDpData(Map<String, dynamic> dpData) {
    if (!mounted) return;

    // 🔒 Grace period logic
    if (_unlockGraceUntil != null &&
        DateTime.now().isBefore(_unlockGraceUntil!)) {
      for (final dpKey in _lockStateDps) {
        if (dpData.containsKey(dpKey)) {
          final raw = dpData[dpKey];
          final state = raw?.toString().toLowerCase().trim();

          // DP 47: false = locked
          final isLocking = dpKey == '47'
              ? (raw == false || state == 'false')
              : ((raw == true) ||
              state == 'closed' ||
              state == 'true' ||
              state == '1');

          if (isLocking && dpData.containsKey('9')) {
            dpData.remove(dpKey);
            debugPrint("Received Lock Event: $dpData");
          }
        }
      }
      if (dpData.isEmpty) return;
    }

    if (!mounted) return;

    // 🔥 AUTO CLOSE POPUP
    if (dpData.containsKey('9')) {
      int countdown = int.tryParse(dpData['9'].toString()) ?? 0;

      debugPrint("Countdown value: $countdown");

      if (countdown == 0) {
        if (mounted &&
            _isDialogOpen &&
            Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
          _isDialogOpen = false;
          debugPrint("Popup closed (timeout)");
        }
      }
    }

    // 🔔 DOORBELL LOGIC
    final raw = dpData['19'];
    final isDoorbell = raw == true ||
        raw?.toString().toLowerCase() == 'true' ||
        raw?.toString() == '1';

    if (isDoorbell) {
      final now = DateTime.now();

      if (_lastDoorbellTime != null &&
          now.difference(_lastDoorbellTime!) <
              const Duration(seconds: 5)) {
        debugPrint("⏱ Ignored duplicate doorbell event");
        return;
      }

      _lastDoorbellTime = now;

      debugPrint('🔔 Doorbell pressed');

      if (!mounted) return;

      _showSimpleDoorbellDialog();
    }

    // 🔔 DP 53 = doorbell (ya lock chya schema pramane) -> video call
    final bell53 = dpData['53'];
    if (bell53 == true || bell53?.toString() == 'true') {
      debugPrint('🔔 Doorbell (DP 53) pressed — launching video call');
      _launchDoorbellCall();
    }

    // 📹 CAMERA LOGIC
    if (dpData.containsKey('212') &&
        dpData['212'] != null &&
        dpData['212'].toString().isNotEmpty) {
      debugPrint('📹 Lock camera event (DP 212)');
      _launchDoorbellCall();
    }

    setState(() {
      _dps.addAll(dpData);
      _processLockEvents(dpData);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      if (!_isVideoLock) _connectBle();
      _checkBleStatus();
      _refreshStatus();
    }
  }




  Future<void> _initAndLoad() async {
    setState(() => _loading = true);

    try {
      if (widget.homeId != null) {
        await TuyaFlutterHaSdk.getHomeDevices(homeId: widget.homeId!);
      }
      // Native SDK cache madhe DeviceBean nasel tar BLE / events / remote chalat nahit
      await _ensureDeviceLoaded(force: true);
      await _loadLockType();
      await TuyaFlutterHaSdk.initDevice(devId: widget.devId);
      try {
        await _lockExtras.invokeMethod('watchDevice', {'devId': widget.devId});
        debugPrint('watchDevice registered');
      } catch (e) {
        debugPrint('watchDevice error: $e');
      }
      await _refreshStatus();
      await _checkBleStatus();
      // Video lock: events / commands cloud (MQTT) varun yetat, BLE nako.
      // Standard (BLE) lock sathi BLE connect.
      if (!_isVideoLock) _connectBle();

      // MQTT (cloud) sthiti log kar — live events sathi he true asla pahije
      Future.delayed(const Duration(seconds: 10), _logMqttStatus);
      Future.delayed(const Duration(seconds: 30), _logMqttStatus);
      _loadUnlockHistory();
      _registerRemoteUnlockListener();
      _checkRemoteUnlockEnabled();
    } catch (e) {
      debugPrint("initDevice error: $e");
    }

    if (!mounted) return;
    setState(() => _loading = false);

    _bleCheckTimer?.cancel();
    _bleCheckTimer = Timer.periodic(
      const Duration(seconds: 5),
          (_) => _checkBleStatus(),
    );

    // Poll lock status every 5 seconds so manual/physical unlocks
    // show up in the UI even without a live push event.
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
          (_) => _refreshStatus(),
    );
  }

  /// Register a listener for incoming remote unlock requests from the lock.
  Future<void> _registerRemoteUnlockListener() async {
    try {
      await _lockExtras.invokeMethod(
          'registerRemoteUnlockListener', {'devId': widget.devId});
      debugPrint('Remote unlock listener registered');
    } catch (e) {
      debugPrint('registerRemoteUnlockListener error: $e');
    }

    // Listen for remote unlock events
    _remoteUnlockSub?.cancel();
    const remoteChannel =
    EventChannel('xrda3_smart_lock/remote_unlock_events');
    _remoteUnlockSub =
        remoteChannel.receiveBroadcastStream().listen((event) {
          if (event is Map && event['event'] == 'remote_unlock_request') {
            final countdown = event['countdown'] as int? ?? 30;
            debugPrint('Remote unlock request! Countdown: ${countdown}s');
            if (mounted) {
              _showRemoteUnlockDialog(countdown);
            }
          }
        });
  }

  /// Check if remote unlock is enabled on this lock.
  Future<void> _checkRemoteUnlockEnabled() async {
    try {
      final enabled = await _lockExtras.invokeMethod<bool>(
        'fetchRemoteUnlockEnabled',
        {'devId': widget.devId},
      ) ??
          false;
      if (mounted) setState(() => _remoteUnlockEnabled = enabled);
    } catch (e) {
      debugPrint('checkRemoteUnlockEnabled error: $e');
    }
  }

  /// Show dialog when lock sends a remote unlock request.
  void _showRemoteUnlockDialog(int seconds) {
    if (_isRemoteDialogOpen) return;

    _isRemoteDialogOpen = true;
    _remoteUnlockCountdown = seconds;
    _countdownTimer?.cancel();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Remote Unlock Request'),
          content: StatefulBuilder(
            builder: (dialogContext, setState) {
              _countdownTimer ??=
                  Timer.periodic(const Duration(seconds: 1), (timer) {
                    if (_remoteUnlockCountdown <= 0) {
                      timer.cancel();
                      _countdownTimer = null;

                      _closeDialog(dialogContext);
                      return;
                    }

                    setState(() => _remoteUnlockCountdown--);
                  });

              return Text(
                'Approve unlock? ($_remoteUnlockCountdown s)',
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await _handleDialogAction(false, dialogContext);
              },
              child: const Text("Deny"),
            ),
            FilledButton(
              onPressed: () async {
                await _handleDialogAction(true, dialogContext);
              },
              child: const Text("Approve"),
            ),
          ],
        );
      },
    ).then((_) {
      _cleanupDialog();
    });
  }
  void _cleanupDialog() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _isRemoteDialogOpen = false;
  }
// for handling duplicate live events
  String _eventKey(_LockEvent e) {
    return "${e.title}_${e.time.toIso8601String()}";
  }
  void _closeDialog(BuildContext ctx) {
    if (_isRemoteDialogOpen) {
      _isRemoteDialogOpen = false;
      Navigator.of(ctx, rootNavigator: true).pop();
    }
  }
  Future<void> _handleDialogAction(bool allow, BuildContext ctx) async {
    _cleanupDialog();

    _closeDialog(ctx);

    await _replyRemoteUnlock(allow);
  }

  void _showSimpleDoorbellDialog() {
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text("Doorbell"),
          content: const Text("Someone is at the door"),
          actions: [
            TextButton(
              onPressed: () {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context);
                }
              },
              child: const Text("OK"),
            ),
          ],
        );
      },
    );
  }

  /// Reply to a remote unlock request.
  Future<void> _replyRemoteUnlock(bool allow) async {
    if (!mounted) return;
    setState(() => _actionLoading = true);
    try {
      await _lockExtras.invokeMethod('replyRemoteUnlock', {
        'devId': widget.devId,
        'allow': allow,
      });
      _showSnackBar(allow ? 'Unlock approved!' : 'Unlock denied');
      if (mounted && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
      if (allow) {
        final dpKey = _lockDpKey;
        setState(() {
          _dps[dpKey] = dpKey == '47' ? false : 'opened';
        });
        _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));
      }
    } catch (e) {
      _showSnackBar('Reply failed: $e');
    }
    if (!mounted) return;
    if (mounted) setState(() => _actionLoading = false);
  }

  Future<void> _refreshStatus() async {
    // During unlock grace period, preserve ALL lock-state DPs
    // so the UI doesn't snap back to "locked" from server data.
    final bool inGracePeriod = _unlockGraceUntil != null &&
        DateTime.now().isBefore(_unlockGraceUntil!);
    final Map<String, dynamic> savedLockDps = {};
    if (inGracePeriod) {
      for (final dp in _lockStateDps) {
        if (_dps.containsKey(dp)) savedLockDps[dp] = _dps[dp];
      }
    }

    try {
      if (widget.homeId != null) {
        final devices =
        await TuyaFlutterHaSdk.getHomeDevices(homeId: widget.homeId!);
        if (devices != null) {
          final devList = List<Map<String, dynamic>>.from(
            devices.map((d) => Map<String, dynamic>.from(d as Map)),
          );
          final match = devList.where((d) => d['devId'] == widget.devId);
          if (match.isNotEmpty && mounted) {
            final info = match.first;
            setState(() {
              _deviceInfo = info;
              if (info['dps'] != null) {
                _dps = Map<String, dynamic>.from(info['dps'] as Map);
              }
              // Restore lock DPs during grace period to keep "unlocked" state
              if (inGracePeriod) {
                savedLockDps.forEach((k, v) => _dps[k] = v);
              }
            });
            return;
          }
        }
      }

      final info = await TuyaFlutterHaSdk.queryDeviceInfo(
        devId: widget.devId,
        dps: [],
      );
      if (info != null && mounted) {
        setState(() {
          _deviceInfo = info;
          _dps = Map<String, dynamic>.from(info['dps'] ?? {});
          if (inGracePeriod) {
            savedLockDps.forEach((k, v) => _dps[k] = v);
          }
        });
      }
    } catch (e) {
      debugPrint('Refresh lock status error: $e');
    }
  }

  /// Native SDK madhe DeviceBean load kar (home detail ghete).
  Future<bool> _ensureDeviceLoaded({bool force = false}) async {
    try {
      final ok = await _lockExtras.invokeMethod<bool>('ensureDeviceLoaded', {
        'devId': widget.devId,
        if (widget.homeId != null) 'homeId': widget.homeId,
        // force = true: nehmi getHomeDetail -> SDK ya device che cloud (MQTT) events aikto
        'force': force,
      }).timeout(const Duration(seconds: 20));
      debugPrint('ensureDeviceLoaded: $ok');
      return ok == true;
    } catch (e) {
      debugPrint('ensureDeviceLoaded error: $e');
      return false;
    }
  }

  /// Lock screen ughdtach BLE connect karto, mhanje Lock button
  /// dablyavar command lagech jate (Smart Life asach karto).
  // Lock cha prakar: "video" / "standard" / "unknown"
  String _lockType = 'unknown';
  String _lockCategory = '';

  Future<void> _loadLockType() async {
    try {
      final info = await _lockExtras.invokeMethod<Map>(
        'getLockType',
        {'devId': widget.devId},
      );
      if (info != null && mounted) {
        setState(() {
          _lockType = info['type']?.toString() ?? 'unknown';
          _lockCategory = info['category']?.toString() ?? '';
        });
      }
      debugPrint('Lock type: $_lockType (category: $_lockCategory)');
    } catch (e) {
      debugPrint('getLockType error: $e');
    }
  }

  bool get _isVideoLock => _lockType == 'video';

  Future<void> _logMqttStatus() async {
    try {
      final ok = await _lockExtras.invokeMethod<bool>('mqttStatus');
      debugPrint('MQTT (cloud) connected = $ok');
    } catch (e) {
      debugPrint('mqttStatus error: $e');
    }
  }

  bool _bleConnecting = false;
  DateTime? _lastBleConnectAttempt;

  Future<void> _connectBle() async {
    if (_bleConnecting || _bleConnected) return;
    // Loop tali: 10 second madhe ekdach prayatna
    final now = DateTime.now();
    if (_lastBleConnectAttempt != null &&
        now.difference(_lastBleConnectAttempt!) < const Duration(seconds: 10)) {
      return;
    }
    _lastBleConnectAttempt = now;
    _bleConnecting = true;
    try {
      final ok = await _lockExtras
          .invokeMethod<bool>('bleConnect', {'devId': widget.devId})
          .timeout(const Duration(seconds: 35));
      debugPrint('bleConnect result: $ok');
    } catch (e) {
      debugPrint('bleConnect error: $e');
    }
    _bleConnecting = false;
    await _checkBleStatus();
  }

  Future<void> _checkBleStatus() async {
    try {
      final connected = await _lockExtras.invokeMethod<bool>(
        'isBLEConnected',
        {'devId': widget.devId},
      );
      final newVal = connected ?? false;
      // Only rebuild if the value actually changed — prevents flicker
      if (mounted && newVal != _bleConnected) {
        setState(() => _bleConnected = newVal);
      }
      // Standard lock: BLE tutla tar parat connect kar (video lock la nahi)
      if (!newVal && !_bleConnecting && mounted && !_isVideoLock) {
        _connectBle();
      }
    } catch (_) {}
  }

  Future<void> _loadUnlockHistory() async {
    setState(() => _historyLoading = true);
    try {
      final result = await _lockExtras.invokeMethod<Map>(
        'getUnlockRecordsBLE',
        {'devId': widget.devId, 'offset': 0, 'limit': 20},
      );
      if (result != null && mounted) {
        final records = (result['records'] as List?)
            ?.map((r) => Map<String, dynamic>.from(r as Map))
            .toList() ??
            [];
        setState(() => _unlockHistory = records);
      }
    } catch (e) {
      debugPrint("Unlock history error: $e");
    }
    if (mounted) setState(() => _historyLoading = false);
  }

  // ═══════════════════════════════════════════════════════════
  // UNIVERSAL TUYA LOCK DP MAP
  // Supports all known DP versions from oldest to newest.
  // ═══════════════════════════════════════════════════════════

  // Lock state DPs — priority order (first non-empty wins)
  // DP 47: bool  — most common (true=locked, false=unlocked)
  // DP 18: mixed — older models ("closed"/"opened", bool, or "1"/"0")
  // DP 2:  bool  — some basic locks (true=locked)
  // DP 15: bool  — some ZigBee locks
  // DP 36: bool  — some cat-eye locks
  static const _lockStateDps = ['47', '18', '2', '15', '36'];

  // Unlock method DPs
  // DP 1:  unlock record (finger/password/card/key/remote/face)
  // DP 10: unlock record in some newer models
  // DP 5:  unlock method on some models
  static const _unlockMethodDps = ['1', '10', '5'];

  // Alarm DP
  // DP 8:  alarm events (wrong_finger, pry, etc.)
  // DP 21: alarm on some models
  static const _alarmDps = ['8', '21'];

  // Battery DP
  // DP 45: battery percentage (most common)
  // DP 12: battery on some models
  static const _batteryDps = ['45', '12'];

  // Other feature DPs
  // DP 11: volume          DP 17: child lock
  // DP 19: auto-lock       DP 39: lock mode
  // DP 52: anti-lock       DP 53: do-not-disturb
  // DP 63: lock times      DP 98: manual lock

  /// Auto-detect which DP key this lock uses for its lock state.
  String get _lockDpKey {
    for (final dp in _lockStateDps) {
      if (_dps.containsKey(dp)) {
        final val = _dps[dp];
        // Skip empty strings and null — means this lock doesn't use this DP
        if (val == null) continue;
        if (val is String && val.trim().isEmpty) continue;
        return dp;
      }
    }
    return '47'; // safe default
  }

  /// All lock-state DP keys that have actual values in this device.
  /// Used for grace-period protection so no lock DP can sneak through.
  List<String> get _activeLockDps {
    return _lockStateDps.where((dp) {
      if (!_dps.containsKey(dp)) return false;
      final val = _dps[dp];
      if (val == null) return false;
      if (val is String && val.trim().isEmpty) return false;
      return true;
    }).toList();
  }

  // ── Lock State (universal) ──
  bool? get _isLocked {
    final key = _lockDpKey;
    final raw = _dps[key];
    if (raw == null) return null;

    if (raw is bool) {
      // Tuya doc: DP 47 lock_motor_state -> true = door open (unlocked),
      // false = closed (locked)
      if (key == '47') return !raw;
      return raw;
    }

    final state = raw.toString().toLowerCase().trim();
    if (state.isEmpty) return null;
    if (state == 'closed' || state == 'true' || state == '1') return true;
    if (state == 'opened' || state == 'false' || state == '0') return false;
    return null;
  }

  /// Read battery from whichever DP reports it.
  int? get _batteryLevel {
    for (final dp in _batteryDps) {
      final val = _dps[dp];
      if (val is int) return val;
      if (val is double) return val.toInt();
      final parsed = int.tryParse(val?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// Read the last unlock method from whichever DP reports it.
  String get _lastUnlockMethod {
    for (final dp in _unlockMethodDps) {
      final val = _dps[dp];
      if (val != null && val.toString().isNotEmpty) {
        return _unlockMethodName(val.toString());
      }
    }
    return 'Unknown';
  }

  /// Read the latest alarm from whichever DP reports it.
  String? get _currentAlarm {
    for (final dp in _alarmDps) {
      final val = _dps[dp];
      if (val != null && val.toString().isNotEmpty && val != false) {
        return _alarmTitle(val.toString());
      }
    }
    return null;
  }

  String _unlockMethodName(String val) {
    switch (val) {
      case '1': return 'Fingerprint';
      case '2': return 'Password';
      case '3': return 'Card';
      case '4': return 'Key';
      case '5': return 'Remote';
      case '6': return 'Face';
      case '7': return 'Eye';
      case '8': return 'Palm';
      case '9': return 'Finger Vein';
      default: return 'Method $val';
    }
  }

  bool get _isOnline => _deviceInfo?['isOnline'] == true;

  // ── Event Processing (universal DP support) ──
  void _processLockEvents(Map<String, dynamic> dpData) {
    final nowRaw = DateTime.now();

    // ✅ Use second precision (important)
    final now = DateTime(
      nowRaw.year,
      nowRaw.month,
      nowRaw.day,
      nowRaw.hour,
      nowRaw.minute,
      nowRaw.second,
    );

    bool hasLockStateEvent = false;

    void addEvent(_LockEvent event) {
      final key = _eventKey(event);

      if (!_eventKeys.contains(key)) {
        _eventKeys.add(key);
        _recentEvents.insert(0, event);
      }
    }

    // ==============================
    // 🔴 ALARM EVENTS
    // ==============================
    for (final dp in _alarmDps) {
      if (dpData.containsKey(dp)) {
        final val = dpData[dp];
        if (val != null && val != false && val.toString().isNotEmpty) {
          final event = _LockEvent(
            time: now,
            type: _LockEventType.alarm,
            title: _alarmTitle(val.toString()),
            detail: val.toString(),
          );

          addEvent(event);
        }
      }
    }

    // ==============================
    // 🔐 LOCK STATE EVENTS
    // ==============================
    for (final dp in _lockStateDps) {
      if (dpData.containsKey(dp) && !hasLockStateEvent) {
        final raw = dpData[dp];
        if (raw == null) continue;

        final state = raw.toString().toLowerCase().trim();
        if (state.isEmpty) continue;

        // DP 47: false = locked, true = unlocked
        final isLocked = dp == '47'
            ? (raw == false || state == 'false')
            : ((raw == true) ||
            state == 'closed' ||
            state == 'true' ||
            state == '1');

        final event = _LockEvent(
          time: now,
          type: isLocked
              ? _LockEventType.locked
              : _LockEventType.unlocked,
          title: isLocked ? 'Door Locked' : 'Door Unlocked',
          detail: 'DP $dp: $state',
        );

        addEvent(event);
        hasLockStateEvent = true;
      }
    }

    // ==============================
    // 🔓 UNLOCK METHOD EVENTS
    // ==============================
    if (!hasLockStateEvent) {
      for (final dp in _unlockMethodDps) {
        if (dpData.containsKey(dp)) {
          final method = dpData[dp].toString();
          if (method.isNotEmpty) {
            final event = _LockEvent(
              time: now,
              type: _LockEventType.unlocked,
              title: 'Unlocked via ${_unlockMethodName(method)}',
              detail: method,
            );

            addEvent(event);
            break;
          }
        }
      }
    }

    // ✅ Limit list size
    if (_recentEvents.length > 20) {
      _recentEvents.removeRange(20, _recentEvents.length);
    }
  }

  String _alarmTitle(String alarm) {
    switch (alarm) {
      case 'wrong_finger': return 'Wrong Fingerprint';
      case 'wrong_password': return 'Wrong Password';
      case 'wrong_card': return 'Wrong Card';
      case 'wrong_face': return 'Wrong Face';
      case 'tongue_bad': return 'Bolt Stuck';
      case 'too_hot': return 'High Temperature';
      case 'unclosed_time': return 'Door Unclosed Timeout';
      case 'tongue_not_out': return 'Bolt Not Ejected';
      case 'pry': return 'Anti-Pry Alert';
      case 'key_in': return 'Key Inserted';
      case 'low_battery': return 'Low Battery';
      case 'power_off': return 'Battery Exhausted';
      case 'shock': return 'Vibration Detected';
      case 'defense': return 'Defense Mode';
      case 'stay_alarm': return 'Stay Alarm';
      case 'doorbell': return 'Doorbell';
      default: return 'Alert: $alarm';
    }
  }

  // ── Matter Detection ──
  Future<bool> _isMatterDevice() async {
    try {
      final isMatter = await TuyaFlutterHaSdk.checkIsMatter(
        devId: widget.devId,
      );
      debugPrint('Matter check: $isMatter');
      return isMatter == true;
    } catch (e) {
      debugPrint('Matter check failed (assuming non-Matter): $e');
      return false;
    }
  }

  // ── BLE Lock Controls ──
  Future<void> _unlockBLE() async {
    setState(() => _actionLoading = true);
    try {
      if (widget.homeId != null) {
        await TuyaFlutterHaSdk.getHomeDevices(homeId: widget.homeId!);
      }

      // Check if this is a Matter device — use different unlock method
      final isMatter = await _isMatterDevice();
      if (isMatter) {
        await TuyaFlutterHaSdk.controlMatter(
          devId: widget.devId,
          dps: {'1': true},
        );
      } else {
        // Try our robust unlock first (syncs member data + V3 fallback)
        // Falls back to SDK's built-in unlock if robust fails
        try {
          await _lockExtras.invokeMethod('robustBleUnlock', {'devId': widget.devId});
        } catch (robustErr) {
          debugPrint('Robust unlock failed ($robustErr), trying SDK unlock');
          await TuyaFlutterHaSdk.unlockBLELock(devId: widget.devId);
        }
      }
      _showSnackBar('Lock opened via ${isMatter ? "Matter" : "BLE"}');

      // Set optimistic unlocked state immediately in the UI
      final dpKey = _lockDpKey;
      setState(() {
        if (dpKey == '47') {
          _dps['47'] = false; // DP 47: false = unlocked
        } else {
          _dps['18'] = 'opened';
        }
      });

      // Grace period: ignore auto-relock DP updates for 30 seconds
      // so the UI stays "unlocked" until the user manually taps Lock.
      _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));

      _checkBleStatus();
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('Empty key') || errStr.contains('SecretKeySpec')) {
        _showSnackBar('BLE security error — verify SHA256 on Tuya platform.');
      } else {
        _showSnackBar('BLE unlock failed: $e');
      }
    }
    if (mounted) setState(() => _actionLoading = false);
  }

  // Future<void> _lockBLE() async {
  //   _unlockGraceUntil = null;
  //   setState(() => _actionLoading = true);
  //   debugPrint('=== LOCK ATTEMPT START ===');
  //
  //   // Strategy 1: Publish DP 47=true via WiFi lock instance (uses LAN like Smart Life)
  //   try {
  //     debugPrint('Trying publishDpViaWifiLock (DP 47=true, LAN)...');
  //     await _lockExtras.invokeMethod('publishDpViaWifiLock', {
  //       'devId': widget.devId,
  //       'dpId': '47',
  //       'dpValue': true,
  //     });
  //     debugPrint('publishDpViaWifiLock SUCCESS!');
  //     _showSnackBar('Door locked!');
  //     setState(() => _dps['47'] = true);
  //     if (mounted) setState(() => _actionLoading = false);
  //     return;
  //   } catch (e) {
  //     debugPrint('publishDpViaWifiLock FAILED: $e');
  //   }
  //
  //   // Strategy 2: Publish DP 8=true via WiFi lock instance (manual_lock)
  //   try {
  //     debugPrint('Trying publishDpViaWifiLock (DP 8=true, LAN)...');
  //     await _lockExtras.invokeMethod('publishDpViaWifiLock', {
  //       'devId': widget.devId,
  //       'dpId': '8',
  //       'dpValue': true,
  //     });
  //     debugPrint('publishDpViaWifiLock DP8 SUCCESS!');
  //     _showSnackBar('Door locked!');
  //     setState(() => _dps['47'] = true);
  //     if (mounted) setState(() => _actionLoading = false);
  //     return;
  //   } catch (e1) {
  //     debugPrint('publishDpViaWifiLock DP8 FAILED: $e1');
  //   }
  //
  //   // Strategy 3: BLE manual lock with auto-connect
  //   try {
  //     debugPrint('Trying bleManualLock (native with auto-connect)...');
  //     await _lockExtras.invokeMethod('bleManualLock', {
  //       'devId': widget.devId,
  //     }).timeout(const Duration(seconds: 15));
  //     debugPrint('bleManualLock SUCCESS!');
  //     _showSnackBar('Door locked!');
  //     setState(() => _dps['47'] = true);
  //     if (mounted) setState(() => _actionLoading = false);
  //     return;
  //   } catch (e2) {
  //     debugPrint('bleManualLock FAILED: $e2');
  //   }
  //
  //   // Strategy 4: remoteSwitchLock(false)
  //   try {
  //     debugPrint('Trying remoteSwitchLock(false)...');
  //     await _lockExtras.invokeMethod('remoteSwitchLock', {
  //       'devId': widget.devId,
  //       'open': false,
  //     }).timeout(const Duration(seconds: 15));
  //     debugPrint('remoteSwitchLock(lock) SUCCESS!');
  //     _showSnackBar('Door locked remotely!');
  //     setState(() => _dps['47'] = true);
  //     if (mounted) setState(() => _actionLoading = false);
  //     return;
  //   } catch (e3) {
  //     debugPrint('remoteSwitchLock(lock) FAILED: $e3');
  //   }
  //
  //   debugPrint('=== ALL LOCK STRATEGIES FAILED ===');
  //   if (mounted) {
  //     setState(() => _actionLoading = false);
  //     showDialog(
  //       context: context,
  //       builder: (ctx) => AlertDialog(
  //         icon: const Icon(Icons.info_outline, size: 36, color: Colors.orange),
  //         title: const Text('Remote Lock Not Supported'),
  //         content: const Text(
  //           'This lock does not support remote locking from the app '
  //           '(security feature to prevent lockouts).\n\n'
  //           'Your lock will auto-relock after a few seconds. '
  //           'You can also lock it manually using the lock\'s keypad or handle.',
  //         ),
  //         actions: [
  //           FilledButton(
  //             onPressed: () => Navigator.pop(ctx),
  //             child: const Text('OK'),
  //           ),
  //         ],
  //       ),
  //     );
  //   }
  // }

  Future<void> _lockBLE() async {
    _unlockGraceUntil = null;
    setState(() => _actionLoading = true);
    debugPrint('=== LOCK ATTEMPT START ===');

    final loaded = await _ensureDeviceLoaded();
    if (!loaded) {
      debugPrint('LOCK: DeviceBean still null — lock may not respond');
    }

    try {
      // Native: 1) manual_lock DP  2) BLE manual lock  3) remoteSwitchLock
      // Native madhe ekun ~30s timeout ahe, mhanun Dart la 35s.
      final via = await _lockExtras
          .invokeMethod<String>('smartLock', {'devId': widget.devId})
          .timeout(const Duration(seconds: 50));

      debugPrint('=== LOCK SUCCESS via $via ===');
      _showSnackBar(via == 'already_locked'
          ? 'Door is already locked'
          : via == 'video_sent'
          ? 'Lock command sent'
          : 'Door locked');

      // Optimistic state thevla nahi — lock kadun khara state refresh kar
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) _refreshStatus();
      });
      _checkBleStatus();
    } on PlatformException catch (e) {
      debugPrint('=== LOCK FAILED: ${e.code} ${e.message} ===');
      _showLockFailedDialog(e.message);
    } on TimeoutException {
      debugPrint('=== LOCK FAILED: Dart timeout ===');
      _showLockFailedDialog(null);
    } catch (e) {
      debugPrint('=== LOCK FAILED: $e ===');
      _showLockFailedDialog(e.toString());
    }

    if (mounted) setState(() => _actionLoading = false);
  }

  void _showLockFailedDialog(String? details) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.lock_outline, size: 36, color: Colors.orange),
        title: const Text('Could not lock'),
        content: Text(
          'The lock did not respond.\n\n'
              '• Stay near the lock and touch the keypad to wake it\n'
              '• Close the Smart Life app if it is open (only one app can connect over Bluetooth)\n'
              '• Check that Bluetooth and Location are on'
              '${details != null && details.isNotEmpty ? '\n\nDetails: $details' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _lockBLE();
            },
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // ── WiFi Cloud Unlock ──
  //
  // IMPORTANT: Tuya WiFi locks use a REQUEST-REPLY pattern, not direct DP writes.
  // DP 47 is READ-ONLY — it reports lock state but cannot be written to.
  //
  // Flow: User presses button on lock → lock sends remote unlock request →
  // app receives it via RemoteUnlockListener → app replies allow/deny.
  //
  // If no pending request exists, we try replyRemoteUnlock first (in case
  // there's one queued), then fall back to BLE if available.
  Future<void> _wifiCloudUnlock() async {
    if (!_isOnline) {
      _showSnackBar('Device is offline.');
      return;
    }
    setState(() => _actionLoading = true);

    // Strategy 0: Video/camera lock API (IVideoLockManager.remoteLock) —
    // fakt video lock sathi (Smart Life hach API vaparto).
    if (_isVideoLock) {
      try {
        final via = await _lockExtras.invokeMethod<String>('videoRemoteLock', {
          'devId': widget.devId,
          'open': true,
        }).timeout(const Duration(seconds: 20));
        debugPrint('videoRemoteLock(open) SUCCESS via $via');
        _showSnackBar(via == 'video_sent' ? 'Unlock command sent' : 'Unlocked');
        _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) _refreshStatus();
        });
        if (mounted) setState(() => _actionLoading = false);
        return;
      } on PlatformException catch (e) {
        if (e.code != 'NOT_VIDEO_LOCK') {
          // Video lock var fallback (remoteSwitchLock / publishDp) KARU NAKO:
          // te lock la don vela unlock karte.
          debugPrint('videoRemoteLock(open) failed: ${e.code} ${e.message}');
          _showSnackBar('Unlock failed: ${e.message}');
          if (mounted) setState(() => _actionLoading = false);
          return;
        }
        debugPrint('Not a video lock — using standard unlock flow');
      } catch (e) {
        debugPrint('videoRemoteLock(open) error: $e');
        _showSnackBar('Unlock failed. Please try again.');
        if (mounted) setState(() => _actionLoading = false);
        return;
      }
    }

    // Strategy 1: remoteSwitchLock — the proper Tuya BLE Lock V2 API
    // for remote unlock via cloud/LAN (same as Smart Life app)
    try {
      await _lockExtras.invokeMethod('remoteSwitchLock', {
        'devId': widget.devId,
        'open': true,
      });
      _showSnackBar('Remote unlock success!');
      final dpKey = _lockDpKey;
      setState(() {
        _dps[dpKey] = dpKey == '47' ? false : 'opened';
      });
      _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));
      if (mounted) setState(() => _actionLoading = false);
      return;
    } catch (e) {
      debugPrint('remoteSwitchLock failed: $e — trying DP publish...');
    }

    // Strategy 2: Direct DP publish (DP 47 is rw on this lock)
    try {
      await _lockExtras.invokeMethod('publishDp', {
        'devId': widget.devId,
        'dpId': _lockDpKey,
        'dpValue': _lockDpKey == '47' ? false : 'opened',
      });
      _showSnackBar('WiFi unlock sent via DP!');
      final dpKey = _lockDpKey;
      setState(() {
        _dps[dpKey] = dpKey == '47' ? false : 'opened';
      });
      _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));
      if (mounted) setState(() => _actionLoading = false);
      return;
    } catch (e2) {
      debugPrint('DP publish also failed: $e2');
    }

    // Strategy 3: Reply to pending remote unlock request
    try {
      await _lockExtras.invokeMethod('replyRemoteUnlock', {
        'devId': widget.devId,
        'allow': true,
      });
      _showSnackBar('Remote unlock approved!');
      final dpKey = _lockDpKey;
      setState(() {
        _dps[dpKey] = dpKey == '47' ? false : 'opened';
      });
      _unlockGraceUntil = DateTime.now().add(const Duration(seconds: 5));
    } catch (e3) {
      debugPrint('All unlock strategies failed: $e3');
      _showSnackBar('WiFi unlock failed. Check logcat for details.');
    }
    if (mounted) setState(() => _actionLoading = false);
  }

  /// Dump device schema to see which DPs are rw/ro/wr.
  // ── Doorbell & Video Lock Camera Events ──

  /// Handle doorbell ring (DP 53 = true).
  /// Often arrives together with DP 212 (video), but DP 53 may come first.
  void _handleDoorbellEvent(Map<String, dynamic> dpData) {
    debugPrint('🔔 Doorbell ring detected! Launching video call...');
    // Launch native doorbell call Activity with live P2P video
    _launchDoorbellCall();
  }

  /// Launch the native Android DoorbellCallActivity for full video call experience.
  Future<void> _launchDoorbellCall() async {
    // Debounce: prevent multiple launches within 10 seconds
    if (_lastDoorbellLaunch != null &&
        DateTime.now().difference(_lastDoorbellLaunch!).inSeconds < 10) {
      debugPrint('Doorbell launch debounced');
      return;
    }
    _lastDoorbellLaunch = DateTime.now();

    try {
      await _lockExtras.invokeMethod('launchDoorbellCall', {
        'devId': widget.devId,
        'deviceName': widget.deviceName,
        'isLock': true,
      });
      debugPrint('DoorbellCallActivity launched');
    } catch (e) {
      debugPrint('Failed to launch doorbell call: $e');
      // Fallback: show simple dialog
      _showDoorbellDialog(null, null);
    }
  }

  /// Handle DP 212 video event — decode hex JSON, extract snapshot + video URLs.
  void _handleVideoEvent(String hexOrJson) {
    try {
      // DP 212 comes as hex-encoded JSON string
      String jsonStr;
      if (hexOrJson.startsWith('{')) {
        jsonStr = hexOrJson; // already decoded
      } else {
        // Decode hex to ASCII
        final bytes = <int>[];
        for (var i = 0; i < hexOrJson.length - 1; i += 2) {
          bytes.add(int.parse(hexOrJson.substring(i, i + 2), radix: 16));
        }
        jsonStr = String.fromCharCodes(bytes);
      }

      final Map<String, dynamic> videoData = jsonDecode(jsonStr);
      debugPrint(' Lock video event: ${videoData['cmd']}');

      final files = videoData['files'] as List<dynamic>? ?? [];
      String? snapshotUrl;
      String? videoUrl;
      String? snapshotBucket;
      String? snapshotPath;
      String? videoBucket;
      String? videoPath;

      for (final file in files) {
        if (file is List && file.length >= 2) {
          final bucket = file[0].toString();
          final path = file[1].toString();

          if (path.endsWith('.jpg') || path.endsWith('.jpeg') || path.endsWith('.png')) {
            snapshotBucket = bucket;
            snapshotPath = path;
            // Build URL — Tuya lock camera uses their CDN
            snapshotUrl = 'https://$bucket.oss-ap-south-1.aliyuncs.com$path';
          } else if (path.endsWith('.mjpeg') || path.endsWith('.mp4')) {
            videoBucket = bucket;
            videoPath = path;
            videoUrl = 'https://$bucket.oss-ap-south-1.aliyuncs.com$path';
          }
        }
      }

      debugPrint('📸 Snapshot: $snapshotUrl');
      debugPrint('🎥 Video: $videoUrl');

      _showDoorbellDialog(snapshotUrl, videoUrl);
    } catch (e) {
      debugPrint('Failed to parse DP 212 video event: $e');
      _showDoorbellDialog(null, null);
    }
  }

  /// Show doorbell alert with optional snapshot and video.
  void _showDoorbellDialog(String? snapshotUrl, String? videoUrl) {
    if (!mounted || _isDialogOpen) return;

    _isDialogOpen = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.doorbell, size: 48, color: Colors.orange),
        title: const Text('Doorbell Ring!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Someone is at the door'),

            if (snapshotUrl != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  snapshotUrl,
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ],

            if (videoUrl != null) ...[
              const SizedBox(height: 8),
              const Text('Video clip available'),
            ],
          ],
        ),

        actions: [
          // ❌ Reject
          TextButton(
            onPressed: () async {
              await _replyRemoteUnlock(false);

              if (!mounted) return;

              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop();
              }
            },
            child: const Text('Reject'),
          ),

          // ✅ Approve (UNLOCK)
          FilledButton.icon(
            onPressed: () async {
              await _replyRemoteUnlock(false);

              if (!mounted) return;

              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop();
              }
            },
            icon: const Icon(Icons.lock_open),
            label: const Text('Approve'),
          ),
        ],
      ),
    ).then((_) {
      _isDialogOpen = false;
    });
  }

  Future<void> _dumpDeviceSchema() async {
    try {
      final schema = await _lockExtras.invokeMethod<List>(
        'getDeviceSchema',
        {'devId': widget.devId},
      );
      if (schema != null && mounted) {
        final lines = schema.map((s) {
          final m = Map<String, dynamic>.from(s);
          return 'DP ${m['dpId']}: ${m['code']} [${m['mode']}] (${m['type']})';
        }).join('\n');
        debugPrint('=== DEVICE SCHEMA ===\n$lines');
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Device DP Schema'),
            content: SingleChildScrollView(
              child: Text(lines, style: const TextStyle(fontSize: 12)),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      debugPrint('Schema dump error: $e');
    }
  }

  Future<void> _wifiCloudLock() async {
    if (!_isOnline) {
      _showSnackBar('Device is offline.');
      return;
    }

    setState(() => _actionLoading = true);

    try {
      debugPrint("🔐 STEP 1: Sending LOCK request...");

      final result = await _lockExtras.invokeMethod('remoteSwitchLock', {
        'devId': widget.devId,
        'open': false, // false = LOCK
      });

      debugPrint("✅ STEP 2: LOCK API RESPONSE: $result");

      _showSnackBar('Lock request sent...');
    } catch (e) {
      debugPrint('❌ ERROR: Lock trigger failed: $e');
      _showSnackBar('Lock failed.');
    }

    if (mounted) {
      setState(() => _actionLoading = false);
    }
  }

  Future<void> _wifiRemoteDeny() async {
    if (!_isOnline) return;
    setState(() => _actionLoading = true);
    try {
      await TuyaFlutterHaSdk.replyRequestUnlock(
          devId: widget.devId, open: false);
      _showSnackBar('Remote unlock denied');
    } catch (e) {
      _showSnackBar('Failed: $e');
    }
    if (mounted) setState(() => _actionLoading = false);
  }

  // ── Dynamic Password (OTP) ──
  Future<void> _getDynamicPassword() async {
    setState(() => _actionLoading = true);
    String? password;
    String source = '';

    debugPrint('=== GENERATE PASSWORD START ===');

    // Strategy 1: WiFi dynamic password via our native channel (most reliable)
    try {
      debugPrint('Trying WiFi dynamic password (native)...');
      final wifiPwd = await _lockExtras.invokeMethod<String>(
          'getDynamicPasswordWiFi', {'devId': widget.devId});
      if (wifiPwd != null && wifiPwd.isNotEmpty) {
        password = wifiPwd;
        source = 'WiFi';
        debugPrint('WiFi dynamic password SUCCESS: $password');
      }
    } catch (e) {
      debugPrint("WiFi dynamic password (native) failed: $e");
    }

    // Strategy 2: WiFi dynamic password via SDK Flutter plugin
    if (password == null || password.isEmpty) {
      try {
        debugPrint('Trying WiFi dynamic password (SDK plugin)...');
        final wifiPwd = await TuyaFlutterHaSdk.dynamicWifiLockPassword(
            devId: widget.devId);
        if (wifiPwd != null && wifiPwd.toString().isNotEmpty) {
          password = wifiPwd.toString();
          source = 'WiFi';
          debugPrint('WiFi dynamic password (SDK) SUCCESS: $password');
        }
      } catch (e) {
        debugPrint("WiFi dynamic password (SDK) failed: $e");
      }
    }

    // Strategy 3: BLE dynamic password (needs BLE connection)
    if (password == null || password.isEmpty) {
      try {
        debugPrint('Trying BLE dynamic password...');
        password = await _lockExtras.invokeMethod<String>(
            'getDynamicPasswordBLE', {'devId': widget.devId});
        if (password != null && password.isNotEmpty) {
          source = 'BLE';
          debugPrint('BLE dynamic password SUCCESS: $password');
        }
      } catch (e) {
        debugPrint("BLE dynamic password failed: $e");
      }
    }

    // Strategy 4: Offline single-use password
    if (password == null || password.isEmpty) {
      try {
        debugPrint('Trying offline single-use password...');
        final result = await _lockExtras.invokeMethod<Map>(
          'createOfflinePasswordBLE',
          {
            'devId': widget.devId,
            'name': 'Quick OTP',
            'type': 'single',
          },
        );
        if (result != null && result['password'] != null) {
          password = result['password'].toString();
          source = 'Offline';
          debugPrint('Offline password SUCCESS: $password');
        }
      } catch (e) {
        debugPrint("Offline password failed: $e");
      }
    }

    debugPrint('=== GENERATE PASSWORD END: ${password != null ? "got $source" : "ALL FAILED"} ===');

    if (mounted) setState(() => _actionLoading = false);

    if (password != null && password.isNotEmpty && mounted) {
      _showPasswordDialog(
        title: source == 'Offline' ? 'One-Time Password' : 'Dynamic Password (OTP)',
        password: password,
        subtitle: source == 'Offline'
            ? 'Single use only. Enter on lock keypad.'
            : 'Enter on lock keypad. Valid 5 min. (via $source)',
      );
    } else if (mounted) {
      _showSnackBar('Could not generate password. Check lock connection.');
    }
  }

  // ── Offline Temp Password (Single-use) ──
  Future<void> _getOfflineSinglePassword() async {
    setState(() => _actionLoading = true);
    try {
      final result = await _lockExtras.invokeMethod<Map>(
        'createOfflinePasswordBLE',
        {
          'devId': widget.devId,
          'name': 'One-Time Code',
          'type': 'single',
        },
      );
      if (mounted) setState(() => _actionLoading = false);

      if (result != null && result['password'] != null && mounted) {
        _showPasswordDialog(
          title: 'One-Time Password',
          password: result['password'].toString(),
          subtitle: 'Single use only. Share with a guest for one-time access.',
        );
      } else if (mounted) {
        _showSnackBar('Could not generate one-time password.');
      }
    } catch (e) {
      if (mounted) setState(() => _actionLoading = false);
      _showSnackBar('One-time password failed: $e');
    }
  }

  // ── Timed Temp Password (Reusable until expiry) ──
  Future<void> _getTimedTempPassword() async {
    // Let user pick duration
    final hours = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Password Valid For'),
        children: [
          for (final entry in {1: '1 Hour', 6: '6 Hours', 24: '24 Hours', 72: '3 Days'}.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (hours == null) return;

    setState(() => _actionLoading = true);
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final result = await _lockExtras.invokeMethod<Map>(
        'createOfflinePasswordBLE',
        {
          'devId': widget.devId,
          'name': 'Temp ${hours}h',
          'type': 'multiple',
          'effectiveTime': now,
          'invalidTime': now + (hours * 60 * 60 * 1000),
        },
      );
      if (mounted) setState(() => _actionLoading = false);

      if (result != null && result['password'] != null && mounted) {
        _showPasswordDialog(
          title: 'Timed Password (${hours}h)',
          password: result['password'].toString(),
          subtitle: 'Reusable for $hours hours. Share for guest access.',
        );
      } else if (mounted) {
        _showSnackBar('Could not generate timed password.');
      }
    } catch (e) {
      if (mounted) setState(() => _actionLoading = false);
      _showSnackBar('Timed password failed: $e');
    }
  }

  void _showPasswordDialog({
    required String title,
    required String password,
    required String subtitle,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(subtitle),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: SelectableText(
                      password,
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                        letterSpacing: 4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: password));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Copied!')),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }


  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _refreshTimer?.cancel();
    _bleCheckTimer?.cancel();
    _dpEventSub?.cancel();
    _nativeDpSub?.cancel();
    _remoteUnlockSub?.cancel();
    _countdownTimer?.cancel();

    // ✅ Added animation controller dispose
    _pulseController.stop();
    _pulseController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final locked = _isLocked;
    final iconUrl = _deviceInfo?['iconUrl']?.toString();

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        centerTitle: true,
        backgroundColor: Colors.white,
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
          ),
        ),

        title: TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 700),
          tween: Tween(begin: 0.8, end: 1),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) {
            return Transform.scale(
              scale: scale,
              child: Text(
                widget.deviceName,
                style: const TextStyle(
                  color: Colors.black87,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            );
          },
        ),

        actions: [
          // Animated Bluetooth Indicator
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Center(
              child: TweenAnimationBuilder<double>(
                duration: const Duration(seconds: 1),
                tween: Tween(begin: 0.8, end: 1.2),
                curve: Curves.easeInOut,
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xffEEEDFE),
                      ),
                      child: Icon(
                        Icons.bluetooth,
                        size: 20,
                        color: _bleConnected
                            ? const Color(0xff0F6E56)
                            : Colors.grey,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),

          // Animated Refresh Button
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: GestureDetector(
              onTap: _loading
                  ? null
                  : () {
                _refreshStatus();
                _checkBleStatus();
                _loadUnlockHistory();
              },
              child: TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 600),
                tween: Tween(begin: 0.8, end: 1),
                curve: Curves.easeOutBack,
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xffEEEDFE),
                      ),
                      child: _loading
                          ? const SizedBox(
                        width: 18,
                        height: 18,
                        child:
                        CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xff534AB7),
                        ),
                      )
                          : const Icon(
                        Icons.refresh,
                        color: Color(0xff534AB7),
                        size: 20,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),

      backgroundColor: Colors.white,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
        onRefresh: () async {
          await _refreshStatus();
          _checkBleStatus();
          _loadUnlockHistory();
        },

        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // ── Status Card ──
            _buildStatusCard(cs, locked, iconUrl),

            const SizedBox(height: 16),

            // ── UPDATED Animated Quick Actions ──
            Row(
              children: [
                // Unlock Button
                Expanded(
                  child: GestureDetector(
                    onTap: _actionLoading ? null : _unlockBLE,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      height: 58,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        color: Colors.white,
                        border: Border.all(color: const Color(0xffEDEDF2)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.06),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: _actionLoading
                            ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xff0F6E56),
                          ),
                        )
                            : const Row(
                          mainAxisAlignment:
                          MainAxisAlignment.center,
                          children: [
                            Icon(Icons.lock_open,
                                color: Color(0xff0F6E56), size: 20),
                            SizedBox(width: 8),
                            Text(
                              "Unlock",
                              style: TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 12),

                // Lock Button
                Expanded(
                  child: GestureDetector(
                    onTap: _actionLoading ? null : _lockBLE,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      height: 58,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        color: Colors.white,
                        border: Border.all(color: const Color(0xffEDEDF2)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.06),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisAlignment:
                        MainAxisAlignment.center,
                        children: [
                          Icon(Icons.lock,
                              color: Color(0xff993C1D), size: 20),
                          SizedBox(width: 8),
                          Text(
                            "Lock",
                            style: TextStyle(
                              color: Colors.black87,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // ── OTP & Passwords Section ──
            _buildOtpCard(cs),

            const SizedBox(height: 16),

            // ── WiFi Remote Unlock ──
            _buildWifiCard(cs),

            const SizedBox(height: 16),

            // ── Unlock History ──
            _buildHistoryCard(cs),

            const SizedBox(height: 16),

            // ── Recent Events ──
            _buildEventsCard(cs),

            const SizedBox(height: 16),

            // ── Lock Details ──
            _buildDetailsCard(cs, locked),
          ],
        ),
      ),
    );
  }

  // ── Status Card ──
  Widget _buildStatusCard(ColorScheme cs, bool? locked, String? iconUrl) {
    final bool isLocked = locked == true;

    return GestureDetector(
      onTap: _actionLoading
          ? null
          : () {
        if (isLocked) {
          _unlockBLE();
        } else {
          _lockBLE();
        }
      },
      child: AnimatedBuilder(
        animation: _pulseAnimation,
        builder: (context, child) {
          return Transform.scale(
            scale: _actionLoading ? 1.0 : _pulseAnimation.value,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeInOut,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                color: Colors.white,
                border: Border.all(color: const Color(0xffEDEDF2)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isLocked
                          ? const Color(0xffE1F5EE)
                          : const Color(0xffFAECE7),
                    ),
                    child: Icon(
                      isLocked ? Icons.lock : Icons.lock_open,
                      size: 55,
                      color: isLocked
                          ? const Color(0xff0F6E56)
                          : const Color(0xff993C1D),
                    ),
                  ),

                  const SizedBox(height: 18),

                  Text(
                    isLocked ? "LOCKED" : "UNLOCKED",
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                      letterSpacing: 1.5,
                    ),
                  ),

                  const SizedBox(height: 10),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _statusDot(
                          _isOnline ? const Color(0xff0F6E56) : Colors.grey),
                      const SizedBox(width: 6),
                      Text(
                        _isOnline ? "Online" : "Offline",
                        style: const TextStyle(color: Colors.black54),
                      ),
                      const SizedBox(width: 18),
                      _statusDot(
                          _bleConnected ? const Color(0xff185FA5) : Colors.grey),
                      const SizedBox(width: 6),
                      Text(
                        _bleConnected ? "BLE On" : "BLE Off",
                        style: const TextStyle(color: Colors.black54),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  _actionLoading
                      ? const CircularProgressIndicator(
                    color: Color(0xff534AB7),
                    strokeWidth: 2,
                  )
                      : Text(
                    isLocked
                        ? "Hold to Unlock 🔓"
                        : "Hold to Lock 🔒",
                    style: const TextStyle(
                      color: Colors.black54,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── OTP & Password Card ──
  Widget _buildOtpCard(ColorScheme cs) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        color: Colors.white,
        border: Border.all(color: const Color(0xffEDEDF2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xffEEEDFE),
                ),
                child: const Icon(
                  Icons.vpn_key_rounded,
                  color: Color(0xff534AB7),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  "Passwords & OTP",
                  style: TextStyle(
                    color: Colors.black87,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Generate OTP Button
          GestureDetector(
            onTap: _actionLoading ? null : _getDynamicPassword,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: const Color(0xffE1F5EE),
              ),
              child: Center(
                child: _actionLoading
                    ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xff0F6E56),
                  ),
                )
                    : const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.password,
                        color: Color(0xff0F6E56), size: 20),
                    SizedBox(width: 8),
                    Text(
                      "Generate OTP",
                      style: TextStyle(
                        color: Color(0xff0F6E56),
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 14),

          // One-Time + Timed Buttons
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: _actionLoading ? null : _getOfflineSinglePassword,
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: Colors.white,
                      border: Border.all(
                        color: const Color(0xffEDEDF2),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.looks_one,
                            color: Colors.black54, size: 18),
                        SizedBox(width: 8),
                        Text(
                          "One-Time",
                          style: TextStyle(
                            color: Colors.black87,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 10),

              Expanded(
                child: GestureDetector(
                  onTap: _actionLoading ? null : _getTimedTempPassword,
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: Colors.white,
                      border: Border.all(
                        color: const Color(0xffEDEDF2),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.timer,
                            color: Colors.black54, size: 18),
                        SizedBox(width: 8),
                        Text(
                          "Timed",
                          style: TextStyle(
                            color: Colors.black87,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Bottom Info
          Text(
            "OTP: 5-min code • One-Time: single use • Timed: reusable for set hours",
            style: TextStyle(
              color: Colors.black54,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // ── WiFi Cloud Control Card ──
  Widget _buildWifiCard(ColorScheme cs) {
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 700),
      tween: Tween(begin: 0.92, end: 1.0),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: Colors.white,
              border: Border.all(color: const Color(0xffEDEDF2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),

            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    TweenAnimationBuilder<double>(
                      duration: const Duration(seconds: 2),
                      tween: Tween(begin: 0.9, end: 1.1),
                      curve: Curves.easeInOut,
                      builder: (context, value, child) {
                        return Transform.scale(
                          scale: value,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xffE6F1FB),
                            ),
                            child: Icon(
                              Icons.wifi,
                              color: _isOnline
                                  ? const Color(0xff185FA5)
                                  : Colors.black45,
                              size: 22,
                            ),
                          ),
                        );
                      },
                    ),

                    const SizedBox(width: 12),

                    const Expanded(
                      child: Text(
                        "WiFi Cloud Control",
                        style: TextStyle(
                          color: Colors.black87,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),

                    // GestureDetector(
                    //   onTap: _dumpDeviceSchema,
                    //   child: AnimatedContainer(
                    //     duration:
                    //     const Duration(milliseconds: 300),
                    //     padding: const EdgeInsets.symmetric(
                    //         horizontal: 12, vertical: 8),
                    //     decoration: BoxDecoration(
                    //       borderRadius:
                    //       BorderRadius.circular(14),
                    //       color: Colors.white.withOpacity(0.08),
                    //     ),
                    //     child: const Text(
                    //       "Debug",
                    //       style: TextStyle(
                    //         color: Colors.white70,
                    //         fontSize: 12,
                    //         fontWeight: FontWeight.w600,
                    //       ),
                    //     ),
                    //   ),
                    // ),
                  ],
                ),

                const SizedBox(height: 16),

                Text(
                  "Control lock via WiFi / LAN. Direct command first, then remote approval if needed.",
                  style: TextStyle(
                    color: Colors.black54,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),

                const SizedBox(height: 18),

                // Buttons
                Row(
                  children: [
                    // Unlock
                    Expanded(
                      child: GestureDetector(
                        onTap: (_actionLoading || !_isOnline)
                            ? null
                            : _wifiCloudUnlock,
                        child: TweenAnimationBuilder<double>(
                          duration:
                          const Duration(milliseconds: 600),
                          tween: Tween(begin: 0.95, end: 1),
                          curve: Curves.easeOutBack,
                          builder:
                              (context, value, child) {
                            return Transform.scale(
                              scale: value,
                              child: AnimatedContainer(
                                duration:
                                const Duration(
                                    milliseconds: 300),
                                height: 54,
                                decoration: BoxDecoration(
                                  borderRadius:
                                  BorderRadius.circular(
                                      18),
                                  color: (_actionLoading ||
                                      !_isOnline)
                                      ? const Color(0xffEDEDF2)
                                      : const Color(0xffE1F5EE),
                                ),
                                child: Center(
                                  child: _actionLoading
                                      ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child:
                                    CircularProgressIndicator(
                                      strokeWidth:
                                      2,
                                      color: Color(0xff0F6E56),
                                    ),
                                  )
                                      : Row(
                                    mainAxisAlignment:
                                    MainAxisAlignment
                                        .center,
                                    children: [
                                      Icon(
                                        Icons
                                            .lock_open,
                                        color: _isOnline
                                            ? const Color(0xff0F6E56)
                                            : Colors.black38,
                                        size: 20,
                                      ),
                                      const SizedBox(
                                          width:
                                          8),
                                      Text(
                                        "Unlock",
                                        style:
                                        TextStyle(
                                          color: _isOnline
                                              ? Colors.black87
                                              : Colors.black38,
                                          fontWeight:
                                          FontWeight.bold,
                                          fontSize:
                                          16,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),

                    const SizedBox(width: 12),

                    // Lock
                    Expanded(
                      child: GestureDetector(
                        onTap: (_actionLoading || !_isOnline)
                            ? null
                            : _lockBLE,
                        child: TweenAnimationBuilder<double>(
                          duration:
                          const Duration(milliseconds: 600),
                          tween: Tween(begin: 0.95, end: 1),
                          curve: Curves.easeOutBack,
                          builder:
                              (context, value, child) {
                            return Transform.scale(
                              scale: value,
                              child: AnimatedContainer(
                                duration:
                                const Duration(
                                    milliseconds: 300),
                                height: 54,
                                decoration: BoxDecoration(
                                  borderRadius:
                                  BorderRadius.circular(
                                      18),
                                  color: (_actionLoading ||
                                      !_isOnline)
                                      ? const Color(0xffEDEDF2)
                                      : const Color(0xffFAECE7),
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                  MainAxisAlignment
                                      .center,
                                  children: [
                                    Icon(Icons.lock,
                                        color: _isOnline
                                            ? const Color(0xff993C1D)
                                            : Colors.black38,
                                        size: 20),
                                    const SizedBox(width: 8),
                                    Text(
                                      "Lock",
                                      style: TextStyle(
                                        color: _isOnline
                                            ? Colors.black87
                                            : Colors.black38,
                                        fontWeight:
                                        FontWeight
                                            .bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),

                if (!_isOnline)
                  Padding(
                    padding:
                    const EdgeInsets.only(top: 14),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.wifi_off,
                          color: Color(0xff993C1D),
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          "Device Offline - WiFi unavailable",
                          style: TextStyle(
                            color:
                            const Color(0xff993C1D),
                            fontSize: 13,
                            fontWeight:
                            FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }


  // ── Unlock History Card ──
  Widget _buildHistoryCard(ColorScheme cs) {
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 700),
      tween: Tween(begin: 0.94, end: 1),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: Colors.white,
              border: Border.all(color: const Color(0xffEDEDF2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),

            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xffFAEEDA),
                      ),
                      child: const Icon(
                        Icons.history,
                        color: Color(0xff854F0B),
                        size: 22,
                      ),
                    ),

                    const SizedBox(width: 12),

                    const Expanded(
                      child: Text(
                        "Unlock History",
                        style: TextStyle(
                          color: Colors.black87,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),

                    _historyLoading
                        ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xff534AB7),
                      ),
                    )
                        : GestureDetector(
                      onTap: _loadUnlockHistory,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius:
                          BorderRadius.circular(14),
                          color: const Color(0xffEEEDFE),
                        ),
                        child: const Text(
                          "Refresh",
                          style: TextStyle(
                            color: Color(0xff534AB7),
                            fontWeight:
                            FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                if (_unlockHistory.isEmpty)
                  Center(
                    child: Padding(
                      padding:
                      const EdgeInsets.symmetric(
                          vertical: 14),
                      child: Text(
                        "No unlock records yet.",
                        style: TextStyle(
                          color: Colors.black54,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),

                ...(_unlockHistory
                    .take(10)
                    .map((r) => _buildHistoryTile(r, cs))),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHistoryTile(
      Map<String, dynamic> record,
      ColorScheme cs,
      ) {
    final unlockType =
        record['unlockType']?.toString() ?? '';

    final unlockName =
        record['unlockName']?.toString() ?? '';

    final userName =
        record['userName']?.toString() ?? '';

    final createTime =
        record['createTime'] as int? ?? 0;

    final time =
    DateTime.fromMillisecondsSinceEpoch(
        createTime * 1000);

    final timeStr =
        '${time.month}/${time.day} '
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';

    IconData icon;

    switch (unlockType) {
      case '1':
        icon = Icons.fingerprint;
        break;
      case '2':
        icon = Icons.dialpad;
        break;
      case '3':
        icon = Icons.credit_card;
        break;
      case '4':
        icon = Icons.key;
        break;
      case '5':
        icon = Icons.wifi;
        break;
      case '6':
        icon = Icons.face;
        break;
      default:
        icon = Icons.lock_open;
    }

    final label = unlockName.isNotEmpty
        ? unlockName
        : _unlockMethodName(unlockType);

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 500),
      tween: Tween(begin: 0.96, end: 1),
      curve: Curves.easeOut,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: Container(
            margin:
            const EdgeInsets.only(bottom: 10),
            padding:
            const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12),
            decoration: BoxDecoration(
              borderRadius:
              BorderRadius.circular(18),
              color: Colors.white,
              border: Border.all(
                color: const Color(0xffEDEDF2),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding:
                  const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xffE6F1FB),
                  ),
                  child: Icon(
                    icon,
                    color: const Color(0xff185FA5),
                    size: 20,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,
                    children: [
                      // Animated Name
                      TweenAnimationBuilder<double>(
                        duration: const Duration(
                            milliseconds: 700),
                        tween:
                        Tween(begin: 0, end: 1),
                        builder: (context,
                            opacity,
                            child) {
                          return Opacity(
                            opacity: opacity,
                            child: Text(
                              label,
                              style:
                              const TextStyle(
                                color:
                                Colors.black87,
                                fontWeight:
                                FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          );
                        },
                      ),

                      if (userName.isNotEmpty)
                        Text(
                          userName,
                          style:
                          const TextStyle(
                            color:
                            Colors.black54,
                            fontWeight:
                            FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                    ],
                  ),
                ),

                Text(
                  timeStr,
                  style: TextStyle(
                    color: Colors.black45,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Events Card (real-time DP updates) ──
  Widget _buildEventsCard(ColorScheme cs) {
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 700),
      tween: Tween(begin: 0.94, end: 1),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: Colors.white,
              border: Border.all(color: const Color(0xffEDEDF2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),

            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xffFBEAF0),
                      ),
                      child: const Icon(
                        Icons.notifications_active,
                        color: Color(0xff993556),
                        size: 22,
                      ),
                    ),

                    const SizedBox(width: 12),

                    const Expanded(
                      child: Text(
                        "Live Events",
                        style: TextStyle(
                          color: Colors.black87,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),

                    if (_recentEvents.isNotEmpty)
                      GestureDetector(
                        onTap: () =>
                            setState(() => _recentEvents.clear()),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius:
                            BorderRadius.circular(14),
                            color: Colors.white,
                            border: Border.all(color: const Color(0xffEDEDF2)),
                          ),
                          child: const Text(
                            "Clear",
                            style: TextStyle(
                              color: Colors.black54,
                              fontWeight:
                              FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 16),

                // Current Alarm
                if (_currentAlarm != null)
                  _buildEventTile(
                    _LockEvent(
                      time: DateTime.now(),
                      type: _LockEventType.alarm,
                      title: _currentAlarm!,
                      detail: '',
                    ),
                    isCurrent: true,
                  ),

                // Empty State
                if (_recentEvents.isEmpty &&
                    _currentAlarm == null)
                  Center(
                    child: Padding(
                      padding:
                      const EdgeInsets.symmetric(
                          vertical: 14),
                      child: Text(
                        "Events appear here in real-time.",
                        style: TextStyle(
                          color: Colors.black54,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),

                // Event List
                ...(_recentEvents
                    .take(10)
                    .map((e) => _buildEventTile(e))),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Lock Details Card ──
  Widget _buildDetailsCard(ColorScheme cs, bool? locked) {
    final mac = _deviceInfo?['mac']?.toString();

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 700),
      tween: Tween(begin: 0.94, end: 1),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: Colors.white,
              border: Border.all(color: const Color(0xffEDEDF2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),

            child: Column(
              crossAxisAlignment:
              CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding:
                      const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xffEDEDF2),
                      ),
                      child: const Icon(
                        Icons.info_outline,
                        color: Colors.black54,
                        size: 22,
                      ),
                    ),

                    const SizedBox(width: 12),

                    const Expanded(
                      child: Text(
                        "Lock Details",
                        style: TextStyle(
                          color: Colors.black87,
                          fontSize: 20,
                          fontWeight:
                          FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 18),

                _infoRow(
                  "Name",
                  widget.deviceName,
                ),

                _infoRow(
                  "State",
                  locked == true
                      ? "Closed"
                      : locked == false
                      ? "Open"
                      : "Unknown",
                ),

                _infoRow(
                  "Lock Type",
                  _lockType == 'video'
                      ? "Video lock${_lockCategory.isNotEmpty ? ' ($_lockCategory)' : ''}"
                      : _lockType == 'standard'
                      ? "Standard lock${_lockCategory.isNotEmpty ? ' ($_lockCategory)' : ''}"
                      : "Unknown",
                ),

                _infoRow(
                  "Last Unlock",
                  _lastUnlockMethod,
                ),

                if (_batteryLevel != null)
                  _infoRow(
                    "Battery",
                    "$_batteryLevel%",
                  ),

                _infoRow(
                  "Volume",
                  _dps['11']
                      ?.toString() ??
                      _dps['13']
                          ?.toString() ??
                      "Unknown",
                ),

                _infoRow(
                  "Child Lock",
                  (_dps['17'] ==
                      true ||
                      _dps['40'] ==
                          true)
                      ? "On"
                      : "Off",
                ),

                _infoRow(
                  "Auto Lock",
                  (_dps['19'] ==
                      true ||
                      _dps['46'] ==
                          true)
                      ? "On"
                      : "Off",
                ),

                if (mac != null &&
                    mac.isNotEmpty)
                  _infoRow(
                    "MAC",
                    mac,
                  ),

                _infoRow(
                  "Cloud",
                  _deviceInfo?[
                  'isCloudOnline'] ==
                      true
                      ? "Connected"
                      : "Disconnected",
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Helpers ──
  Widget _statusDot(Color color) {
    return Container(
      width: 8, height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  IconData _lockIcon(bool? locked) {
    if (locked == true) return Icons.lock;
    if (locked == false) return Icons.lock_open;
    return Icons.lock_outline;
  }

  Color? _statusColor(ColorScheme cs, bool? locked) {
    if (!_isOnline) return cs.onSurfaceVariant;
    if (locked == true) return cs.onPrimaryContainer;
    return cs.onErrorContainer;
  }

  Widget _infoRow(
      String label,
      String value,
      ) {
    return TweenAnimationBuilder<double>(
      duration:
      const Duration(milliseconds: 500),
      tween: Tween(begin: 0, end: 1),
      builder: (context, opacity, child) {
        return Opacity(
          opacity: opacity,
          child: Container(
            margin:
            const EdgeInsets.only(bottom: 10),
            padding:
            const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              borderRadius:
              BorderRadius.circular(18),
              color: Colors.white,
              border: Border.all(
                color: const Color(0xffEDEDF2),
              ),
            ),

            child: Row(
              children: [
                SizedBox(
                  width: 95,
                  child: Text(
                    label,
                    style:
                    TextStyle(
                      color: Colors.black54,
                      fontWeight:
                      FontWeight
                          .w600,
                      fontSize: 14,
                    ),
                  ),
                ),

                Expanded(
                  child: Text(
                    value,
                    textAlign:
                    TextAlign.right,
                    style:
                    const TextStyle(
                      color:
                      Colors.black87,
                      fontWeight:
                      FontWeight
                          .bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEventTile(
      _LockEvent event, {
        bool isCurrent = false,
      }) {
    final cs = Theme.of(context).colorScheme;

    IconData icon;
    Color iconColor;
    Color chipColor;

    switch (event.type) {
      case _LockEventType.alarm:
        icon = Icons.warning_amber_rounded;
        iconColor = const Color(0xff993556);
        chipColor = const Color(0xffFBEAF0);
        break;

      case _LockEventType.unlocked:
        icon = Icons.lock_open;
        iconColor = const Color(0xff854F0B);
        chipColor = const Color(0xffFAEEDA);
        break;

      case _LockEventType.locked:
        icon = Icons.lock;
        iconColor = const Color(0xff0F6E56);
        chipColor = const Color(0xffE1F5EE);
        break;
    }

    final timeStr = isCurrent
        ? 'Current'
        : '${event.time.hour.toString().padLeft(2, '0')}:'
        '${event.time.minute.toString().padLeft(2, '0')}:'
        '${event.time.second.toString().padLeft(2, '0')}';

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 500),
      tween: Tween(begin: 0.96, end: 1),
      curve: Curves.easeOut,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              borderRadius:
              BorderRadius.circular(18),
              color: Colors.white,
              border: Border.all(
                color: const Color(0xffEDEDF2),
              ),
            ),

            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: chipColor,
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: iconColor,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: TweenAnimationBuilder<double>(
                    duration: const Duration(
                        milliseconds: 700),
                    tween: Tween(begin: 0, end: 1),
                    builder:
                        (context, opacity, child) {
                      return Opacity(
                        opacity: opacity,
                        child: Text(
                          event.title,
                          style: TextStyle(
                            color: event.type ==
                                _LockEventType
                                    .alarm
                                ? const Color(0xff993556)
                                : Colors.black87,
                            fontWeight: isCurrent
                                ? FontWeight.bold
                                : FontWeight.w500,
                            fontSize: 15,
                          ),
                        ),
                      );
                    },
                  ),
                ),

                Text(
                  timeStr,
                  style: TextStyle(
                    color: Colors.black45,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _LockEventType { alarm, unlocked, locked }

class _LockEvent {
  final DateTime time;
  final _LockEventType type;
  final String title;
  final String detail;

  _LockEvent({
    required this.time,
    required this.type,
    required this.title,
    required this.detail,
  });
}