import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';
import 'package:wifi_scan/wifi_scan.dart';

import 'QrScannerScreen.dart';

// ── NEW: Theme colors matching the "Add Device" wheel screen ──
class _PairTheme {
  static const bgTop = Color(0xFFF6F3FF);
  static const bgMid = Color(0xFFFFFFFF);
  static const bgBottom = Color(0xFFF1EEFF);

  static const purple = Color(0xFF7C4DFF);
  static const purpleDark = Color(0xFF5B34E0);
  static const teal = Color(0xFF00BFA6);

  static const textDark = Color(0xFF1A1A2E);
  static const textGrey = Color(0xFF6B7280);

  static const chipBg = Color(0xFFF0EBFF);
  static const chipBorder = Color(0x337C4DFF);
}

class DevicePairingScreen extends StatefulWidget {
  final int homeId;
  const DevicePairingScreen({super.key, required this.homeId, String? initialMode});

  @override
  State<DevicePairingScreen> createState() => _DevicePairingScreenState();
}

class _DevicePairingScreenState extends State<DevicePairingScreen>
    with TickerProviderStateMixin {
  // ── State ──
  _PairingPhase _phase = _PairingPhase.scanning;
  Map<String, dynamic>? _discoveredDevice;
  // ── WiFi fields ──
  String _status = 'Searching for nearby devices…';
  bool _pairing = false;
  StreamSubscription? _pairingEventSub;

  final _ssidController = TextEditingController();
  final _wifiPwdController = TextEditingController();
  bool _obscureWifiPwd = true;

  // for Qr code
  String? scannedUuid;
  String? scannedProductId;

  bool _qrQuickMode = false;

  // ── Radar animation ──
  late AnimationController _radarController;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  // ── Saved WiFi prefs ──
  static const _prefSsid = 'pairing_wifi_ssid';
  static const _prefPwd = 'pairing_wifi_pwd';

  @override
  void initState() {
    super.initState();
    debugPrint('[PAIRING_SCREEN] initState CALLED, homeId=${widget.homeId}');

    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();
    _pulseAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeOut),
    );

    _listenPairingEvents();
    _initAndScan();
  }

  Future<void> _initAndScan() async {
    debugPrint('[PAIRING_SCREEN] _initAndScan START');
    await _loadSavedWifi();
    debugPrint('[PAIRING_SCREEN] wifi loaded, waiting 500ms then scanning');
    await Future.delayed(const Duration(milliseconds: 500));

    debugPrint('[PAIRING_SCREEN] about to call _startBleScan, mounted=$mounted');
    if (mounted) _startBleScan();
  }

  @override
  void dispose() {
    debugPrint('[PAIRING_SCREEN] dispose CALLED — screen is being removed!');
    _radarController.dispose();
    _pulseController.dispose();
    _pairingEventSub?.cancel();
    _ssidController.dispose();
    _wifiPwdController.dispose();
    if (_pairing) TuyaFlutterHaSdk.stopConfigWiFi();
    super.dispose();
  }

  void _listenPairingEvents() {
    _pairingEventSub = TuyaFlutterHaSdk.pairingEvents.listen((event) {
      debugPrint('Pairing event: $event');
      final eventType = event['event']?.toString() ?? '';

      if (eventType == 'onPairingSuccess') {
        final devId = event['deviceId'] ?? event['devId'] ?? '';
        setState(() {
          _phase = _PairingPhase.success;
          _status = 'Paired successfully!';
          _pairing = false;
        });
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) Navigator.pop(context, devId);
        });
      } else if (eventType == 'onPairingError' ||
          eventType == 'onConfigError') {
        setState(() {
          _phase = _PairingPhase.error;
          _status = event['message']?.toString() ?? 'Pairing failed';
          _pairing = false;
        });
      } else if (eventType == 'onConfigSent') {
        setState(() => _status = 'Config sent, connecting to WiFi…');
      }
    }, onError: (e) {
      debugPrint('Pairing event error: $e');
    });
  }

  Future<void> _loadSavedWifi() async {
    try {
      final ssid = await TuyaFlutterHaSdk.getSSID();
      if (ssid is String && ssid.isNotEmpty) {
        _ssidController.text = ssid;
      }
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSsid = prefs.getString(_prefSsid);
      final savedPwd = prefs.getString(_prefPwd);
      if (savedPwd != null && savedPwd.isNotEmpty) {
        _wifiPwdController.text = savedPwd;
      }
      if (_ssidController.text.isEmpty && savedSsid != null) {
        _ssidController.text = savedSsid;
      }
    } catch (_) {}
  }

  Future<void> _saveWifiCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSsid, _ssidController.text);
      await prefs.setString(_prefPwd, _wifiPwdController.text);
    } catch (_) {}
  }

  Future<void> _startBleScan({bool autoPair = false}) async {
    setState(() {
      _discoveredDevice = null;

      if (!_qrQuickMode) {
        _phase = _PairingPhase.scanning;
        _status = 'Searching for nearby devices…';
      }
    });

    try {
      Map<String, dynamic>? foundDevice;

      final endTime = DateTime.now().add(const Duration(seconds: 60));

      final scanStart = DateTime.now();

      debugPrint('[BLE] Discovery START');

      while (DateTime.now().isBefore(endTime)) {
        final device = await TuyaFlutterHaSdk.discoverDeviceInfo();

        if (device == null) {
          debugPrint('[BLE] No device returned');
          continue;
        }

        debugPrint('[BLE] Device discovered: $device');

        foundDevice = device;
        break;
      }

      debugPrint(
        '[BLE] Discovery TIME: '
            '${DateTime.now().difference(scanStart).inMilliseconds}ms',
      );

      if (foundDevice == null) {
        if (!mounted) return;

        setState(() {
          _phase = _PairingPhase.error;
          _status = 'No device found. Put device in pairing mode.';
        });
        return;
      }

      if (!mounted) return;

      setState(() {
        _qrQuickMode = false;
        _discoveredDevice = foundDevice;
        _phase = _PairingPhase.found;
        _status =
        'Found: ${foundDevice?['name'] ?? foundDevice?['uuid'] ?? 'Device'}';
      });
      if (autoPair) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          _pairCombo();
        }
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _phase = _PairingPhase.error;
        _status = 'Scan failed';
      });
    }
  }

  void _showWifiDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: StatefulBuilder(
          builder: (ctx, setSheetState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 10),

              TextField(
                controller: _ssidController,
                decoration: const InputDecoration(
                  labelText: 'WiFi Network',
                  prefixIcon: Icon(Icons.wifi),
                ),
              ),

              const SizedBox(height: 12),

              TextField(
                controller: _wifiPwdController,
                obscureText: _obscureWifiPwd,
                decoration: InputDecoration(
                  labelText: 'Password',
                  prefixIcon: const Icon(Icons.lock),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureWifiPwd
                          ? Icons.visibility_off
                          : Icons.visibility,
                    ),
                    onPressed: () {
                      setSheetState(() {
                        _obscureWifiPwd = !_obscureWifiPwd;
                      });
                    },
                  ),
                ),
              ),

              const SizedBox(height: 20),

              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _PairTheme.purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () async {
                    if (_ssidController.text.isEmpty) return;

                    Navigator.pop(ctx);

                    await _saveWifiCredentials();

                    _startBleScan(autoPair: true);
                  },
                  child: const Text("Connect & Pair"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pairBle() async {
    if (_discoveredDevice == null) return;

    final uuid = _discoveredDevice!['uuid']?.toString() ?? '';
    final productId = _discoveredDevice!['productId']?.toString() ?? '';
    final deviceType = _discoveredDevice!['deviceType'] as int?;
    final address = _discoveredDevice!['address']?.toString();
    final flag = _discoveredDevice!['flag'] as int?;

    setState(() {
      _phase = _PairingPhase.pairing;
      _pairing = true;
      _status = 'Connecting…';
    });

    try {
      await TuyaFlutterHaSdk.getToken(homeId: widget.homeId);
      setState(() => _status = 'Pairing via Bluetooth…');

      final result = await TuyaFlutterHaSdk.pairBleDevice(
        uuid: uuid,
        productId: productId,
        homeId: widget.homeId,
        deviceType: deviceType,
        address: address,
        flag: flag,
        timeout: 120,
      );

      if (result != null && mounted) {
        final devId = result['devId'] ?? result['deviceId'] ?? '';
        final name = result['name'] ?? 'Device';
        setState(() {
          _phase = _PairingPhase.success;
          _pairing = false;
          _status = 'Paired! ($name)';
        });
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) Navigator.pop(context, devId);
        });
      } else {
        setState(() => _status = 'Waiting for device activation…');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _PairingPhase.error;
          _pairing = false;
          _status = 'Pairing failed: ${e.toString().replaceAll('PlatformException', '').trim()}';
        });
      }
    }
  }

  Future<void> _pairCombo() async {
    if (_discoveredDevice == null) {
      debugPrint('[PAIR][ERROR] No discovered device');
      return;
    }

    final uuid = _discoveredDevice!['uuid']?.toString().trim() ?? '';
    final productId =
        _discoveredDevice!['productId']?.toString().trim() ?? '';
    final deviceType = _discoveredDevice!['deviceType'] as int?;
    final address = _discoveredDevice!['address']?.toString().trim();
    final flag = _discoveredDevice!['flag'] as int?;

    setState(() {
      _phase = _PairingPhase.pairing;
      _pairing = true;
      _status = 'Getting token…';
    });

    try {
      debugPrint('==========================================');
      debugPrint('        COMBO PAIRING START');
      debugPrint('==========================================');

      debugPrint('[PAIR] UUID       : "$uuid"');
      debugPrint('[PAIR] UUID length: ${uuid.length}');

      debugPrint('[PAIR] Product ID       : "$productId"');
      debugPrint('[PAIR] Product ID length: ${productId.length}');

      debugPrint('[PAIR] Home ID    : ${widget.homeId}');
      debugPrint('[PAIR] Address    : "$address"');
      debugPrint('[PAIR] Device Type: $deviceType');
      debugPrint('[PAIR] Flag       : $flag');

      if (uuid.isEmpty) {
        throw Exception('UUID is empty');
      }

      if (productId.isEmpty) {
        throw Exception('Product ID is empty');
      }

      if (widget.homeId == 0) {
        throw Exception('Home ID is empty');
      }

      final rawSsid = _ssidController.text;
      final rawPassword = _wifiPwdController.text;

      debugPrint('==========================================');
      debugPrint('        WIFI CREDENTIALS');
      debugPrint('==========================================');

      debugPrint('[WIFI] Raw SSID      : "$rawSsid"');
      debugPrint('[WIFI] Raw SSID length: ${rawSsid.length}');

      debugPrint(
        '[WIFI] Raw Password  : '
            '${rawPassword.isEmpty ? "EMPTY" : "********"}',
      );

      debugPrint('[WIFI] Raw Password length: ${rawPassword.length}');

      String cleanWifiValue(String value) {
        String cleaned = value.trim();

        while (cleaned.length >= 2 &&
            cleaned.startsWith('"') &&
            cleaned.endsWith('"')) {
          cleaned = cleaned.substring(1, cleaned.length - 1).trim();
        }

        return cleaned;
      }

      final cleanSsid = cleanWifiValue(rawSsid);
      final cleanPassword = cleanWifiValue(rawPassword);

      debugPrint('==========================================');
      debugPrint('        CLEAN WIFI CREDENTIALS');
      debugPrint('==========================================');

      debugPrint('[WIFI] Clean SSID       : "$cleanSsid"');
      debugPrint('[WIFI] Clean SSID length : ${cleanSsid.length}');

      debugPrint(
        '[WIFI] Clean Password   : '
            '${cleanPassword.isEmpty ? "EMPTY" : "********"}',
      );

      debugPrint(
        '[WIFI] Clean Password length: ${cleanPassword.length}',
      );

      if (cleanSsid.isEmpty) {
        throw Exception('WiFi SSID is empty');
      }

      if (cleanPassword.isEmpty) {
        throw Exception('WiFi password is empty');
      }

      debugPrint('==========================================');
      debugPrint('        FLUTTER → TUYA');
      debugPrint('==========================================');

      debugPrint('[FLUTTER→TUYA] uuid       = "$uuid"');
      debugPrint('[FLUTTER→TUYA] productId  = "$productId"');
      debugPrint('[FLUTTER→TUYA] homeId     = ${widget.homeId}');
      debugPrint('[FLUTTER→TUYA] ssid       = "$cleanSsid"');
      debugPrint(
        '[FLUTTER→TUYA] password   = '
            '${cleanPassword.isEmpty ? "EMPTY" : "********"}',
      );
      debugPrint('[FLUTTER→TUYA] passwordLen= ${cleanPassword.length}');
      debugPrint('[FLUTTER→TUYA] deviceType = $deviceType');
      debugPrint('[FLUTTER→TUYA] address    = "$address"');
      debugPrint('[FLUTTER→TUYA] flag       = $flag');
      debugPrint(
        '[FLUTTER→TUYA] token      = '
            '${tokenDebugValuePlaceholder()}',
      );
      debugPrint('[FLUTTER→TUYA] timeout    = 120');

      debugPrint('==========================================');

      setState(() {
        _status = 'Getting token…';
      });

      final tokenStart = DateTime.now();

      debugPrint('[PAIR] getToken START');

      final token = await TuyaFlutterHaSdk.getToken(
        homeId: widget.homeId,
      );

      final tokenTime =
          DateTime.now().difference(tokenStart).inMilliseconds;

      debugPrint('[PAIR] getToken END: ${tokenTime}ms');
      debugPrint('[PAIR] Token received: ${token != null}');
      debugPrint(
        '[PAIR] Token length: ${token?.toString().length ?? 0}',
      );

      if (token == null || token.toString().isEmpty) {
        throw Exception('Tuya token is empty');
      }

      setState(() {
        _status = 'Connecting via BLE + WiFi…';
      });

      final pairingStart = DateTime.now();

      debugPrint('==========================================');
      debugPrint('       START COMBO PAIRING');
      debugPrint('==========================================');

      debugPrint('[COMBO] Sending SSID      : "$cleanSsid"');
      debugPrint(
        '[COMBO] Sending password  : '
            '${cleanPassword.isEmpty ? "EMPTY" : "********"}',
      );

      debugPrint('[COMBO] Calling SDK...');

      final result = await TuyaFlutterHaSdk.startComboPairing(
        uuid: uuid,
        productId: productId,
        homeId: widget.homeId,
        ssid: cleanSsid,
        password: cleanPassword,
        token: token,
        deviceType: deviceType,
        address: address,
        flag: flag,
        timeout: 120,
      );

      final pairingTime =
          DateTime.now().difference(pairingStart).inMilliseconds;

      debugPrint('==========================================');
      debugPrint('       COMBO PAIRING RESPONSE');
      debugPrint('==========================================');

      debugPrint('[COMBO] Pairing time: ${pairingTime}ms');
      debugPrint('[COMBO] Result: $result');

      if (result != null && mounted) {
        final devId =
            result['devId'] ?? result['deviceId'] ?? '';

        final name =
            result['name'] ?? 'Device';

        debugPrint('==========================================');
        debugPrint('          PAIRING SUCCESS');
        debugPrint('==========================================');

        debugPrint('[PAIR] Device ID: $devId');
        debugPrint('[PAIR] Device Name: $name');

        setState(() {
          _phase = _PairingPhase.success;
          _pairing = false;
          _status = 'Paired! ($name)';
        });

        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) {
            Navigator.pop(context, devId);
          }
        });
      } else {
        debugPrint('==========================================');
        debugPrint('       COMBO RESULT IS NULL');
        debugPrint('==========================================');

        debugPrint(
          '[PAIR] Config may have been sent to device.',
        );

        if (mounted) {
          setState(() {
            _status =
            'Config sent, waiting for activation…';
          });
        }
      }
    } catch (e, stack) {
      debugPrint('==========================================');
      debugPrint('       COMBO PAIRING FAILED');
      debugPrint('==========================================');

      debugPrint('[COMBO][ERROR] $e');
      debugPrint('[COMBO][ERROR] StackTrace: $stack');

      if (mounted) {
        setState(() {
          _phase = _PairingPhase.error;
          _pairing = false;

          _status =
          'Pairing failed: '
              '${e.toString().replaceAll('PlatformException', '').trim()}';
        });
      }
    }
  }

  String tokenDebugValuePlaceholder() {
    return 'PROVIDED';
  }

  Future<void> _stopPairing() async {
    try {
      await TuyaFlutterHaSdk.stopConfigWiFi();
    } catch (_) {}
    setState(() {
      _pairing = false;
      _phase = _PairingPhase.scanning;
      _status = 'Pairing cancelled';
    });
  }

  Future<List<WiFiAccessPoint>> _scanWifi() async {
    final can = await WiFiScan.instance.canStartScan();

    if (can == CanStartScan.yes) {
      await WiFiScan.instance.startScan();
      await Future.delayed(const Duration(seconds: 2));
      return await WiFiScan.instance.getScannedResults();
    } else {
      return [];
    }
  }

  bool _is5GHz(WiFiAccessPoint wifi) {
    return wifi.frequency > 4900;
  }

  void _showWifiListDialog() async {
    List<WiFiAccessPoint> wifiList = await _scanWifi();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.78,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [
                _PairTheme.bgTop,
                _PairTheme.bgMid,
                _PairTheme.bgBottom,
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(28),
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: 14),

              Container(
                width: 50,
                height: 5,
                decoration: BoxDecoration(
                  color: _PairTheme.purple.withOpacity(0.25),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),

              const SizedBox(height: 18),

              TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 700),
                tween: Tween(begin: 0.8, end: 1),
                curve: Curves.easeOutBack,
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    child: child,
                  );
                },
                child: const Text(
                  "Select Wi-Fi Network",
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: _PairTheme.textDark,
                    letterSpacing: 0.5,
                  ),
                ),
              ),

              const SizedBox(height: 6),

              Text(
                "Choose Wi-Fi and enter password",
                style: TextStyle(
                  color: _PairTheme.textGrey,
                  fontSize: 13,
                ),
              ),

              const SizedBox(height: 18),

              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: wifiList.length,
                  itemBuilder: (context, index) {
                    final wifi = wifiList[index];
                    final is5G = _is5GHz(wifi);

                    return TweenAnimationBuilder<double>(
                      duration: Duration(
                        milliseconds: 350 + (index * 80),
                      ),
                      tween: Tween(begin: 30.0, end: 0.0),
                      curve: Curves.easeOut,
                      builder: (context, offset, child) {
                        return Transform.translate(
                          offset: Offset(0, offset),
                          child: child,
                        );
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: _PairTheme.chipBg,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _PairTheme.chipBorder,
                          ),
                        ),
                        child: ListTile(
                          contentPadding:
                          const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          enabled: !is5G,

                          leading: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: is5G
                                  ? Colors.grey.withOpacity(0.15)
                                  : _PairTheme.teal.withOpacity(0.15),
                            ),
                            child: Icon(
                              Icons.wifi,
                              color: is5G
                                  ? Colors.grey
                                  : _PairTheme.teal,
                              size: 20,
                            ),
                          ),

                          title: Text(
                            wifi.ssid.isEmpty
                                ? "Hidden Network"
                                : wifi.ssid,
                            style: TextStyle(
                              color: is5G
                                  ? _PairTheme.textGrey
                                  : _PairTheme.textDark,
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),

                          subtitle: Text(
                            is5G
                                ? "5GHz Not Supported"
                                : "Tap to connect",
                            style: TextStyle(
                              color: is5G
                                  ? Colors.redAccent
                                  : _PairTheme.textGrey,
                              fontSize: 12,
                            ),
                          ),

                          trailing: is5G
                              ? const Text(
                            "5G",
                            style: TextStyle(
                              color: Colors.redAccent,
                              fontWeight:
                              FontWeight.bold,
                            ),
                          )
                              : Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                            color: _PairTheme.textGrey,
                          ),

                          onTap: is5G
                              ? null
                              : () {
                            Navigator.pop(ctx);

                            _ssidController.text =
                                wifi.ssid;

                            _showWifiDialog();
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(16),
                child: TweenAnimationBuilder<double>(
                  duration: const Duration(milliseconds: 800),
                  tween: Tween(begin: 0.92, end: 1),
                  curve: Curves.elasticOut,
                  builder: (context, scale, child) {
                    return Transform.scale(
                      scale: scale,
                      child: child,
                    );
                  },
                  child: SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showWifiDialog();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _PairTheme.purple,
                        foregroundColor: Colors.white,
                        elevation: 6,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                          BorderRadius.circular(18),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment:
                        MainAxisAlignment.center,
                        children: [
                          Icon(Icons.edit),
                          SizedBox(width: 10),
                          Text(
                            "Enter Manually",
                            style: TextStyle(
                              fontWeight:
                              FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ],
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

  @override
  Widget build(BuildContext context) {
    final isActive = _phase == _PairingPhase.scanning ||
        _phase == _PairingPhase.pairing;

    return Scaffold(
      backgroundColor: _PairTheme.bgMid,

      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.transparent,
        centerTitle: true,
        iconTheme: const IconThemeData(color: _PairTheme.textDark),
        title: const Text(
          'BLE Scanning',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
            color: _PairTheme.textDark,
          ),
        ),
        actions: [
          if (_pairing)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: TextButton(
                onPressed: _stopPairing,
                child: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),

      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              _PairTheme.bgTop,
              _PairTheme.bgMid,
              _PairTheme.bgBottom,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),

        child: Column(
          children: [
            const Spacer(),

            // ── Radar Animation Area ──
            SizedBox(
              width: 280,
              height: 280,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (isActive)
                    AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (context, child) {
                        return CustomPaint(
                          size: const Size(280, 280),
                          painter: _RadarRingsPainter(
                            progress: _pulseAnimation.value,
                            color: _PairTheme.purple,
                          ),
                        );
                      },
                    ),

                  if (_phase == _PairingPhase.scanning && !_qrQuickMode)
                    AnimatedBuilder(
                      animation: _radarController,
                      builder: (context, child) {
                        return Transform.rotate(
                          angle: _radarController.value * 2 * pi,
                          child: CustomPaint(
                            size: const Size(280, 280),
                            painter: _RadarSweepPainter(
                              color: _PairTheme.purple,
                            ),
                          ),
                        );
                      },
                    ),

                  if (_discoveredDevice != null &&
                      (_phase == _PairingPhase.found ||
                          _phase == _PairingPhase.pairing))
                    Positioned(
                      top: 45,
                      right: 65,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.0, end: 1.0),
                        duration: const Duration(milliseconds: 700),
                        curve: Curves.elasticOut,
                        builder: (context, value, child) {
                          return Transform.scale(
                            scale: value,
                            child: child,
                          );
                        },
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.green,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.green.withOpacity(0.5),
                                blurRadius: 12,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.lock_outline,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                      ),
                    ),

                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 500),
                    child: Container(
                      key: ValueKey(_phase),
                      width: 95,
                      height: 95,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          colors: [
                            _PairTheme.purple,
                            _PairTheme.purpleDark,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: _PairTheme.purple.withOpacity(0.35),
                            blurRadius: 20,
                            spreadRadius: 3,
                          ),
                        ],
                      ),
                      child: Icon(
                        _centerIcon,
                        size: 42,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 28),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 35),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: _PairTheme.textDark,
                ),
              ),
            ),

            const SizedBox(height: 8),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 45),
              child: Text(
                _subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  color: _PairTheme.textGrey,
                ),
              ),
            ),

            if (_discoveredDevice != null &&
                _phase != _PairingPhase.scanning) ...[
              const SizedBox(height: 18),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 35),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _PairTheme.chipBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: _PairTheme.chipBorder,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.bluetooth,
                      color: _PairTheme.purple,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _discoveredDevice!['name']
                            ?.toString()
                            .isNotEmpty ==
                            true
                            ? _discoveredDevice!['name'].toString()
                            : _discoveredDevice!['uuid']
                            ?.toString() ??
                            'Device',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _PairTheme.textDark,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const Spacer(),

            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
              child: Column(
                children: [
                  const SizedBox(height: 14),

                  if (_phase == _PairingPhase.found &&
                      _discoveredDevice != null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: _PairTheme.purple,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () async {
                          String? currentSSID =
                          await TuyaFlutterHaSdk
                              .getSSID();

                          bool is5G = currentSSID != null &&
                              currentSSID
                                  .toLowerCase()
                                  .contains("5g");

                          if (is5G) {
                            _showWifiListDialog();
                          } else {
                            _showWifiDialog();
                          }
                        },
                        icon: const Icon(Icons.wifi),
                        label: const Text(
                          'Connect & Pair',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_phase == _PairingPhase.error) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: _PairTheme.purple,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: _startBleScan,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Scan Again'),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_pairing)
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _PairTheme.textDark,
                          side: const BorderSide(color: _PairTheme.purple),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: _stopPairing,
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop'),
                      ),
                    ),

                  const SizedBox(height: 18),

                  Text(
                    'Make sure your device is in pairing mode\n'
                        '(usually long-press reset for 5 seconds)',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _PairTheme.textGrey,
                      fontSize: 12,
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

  IconData get _centerIcon {
    switch (_phase) {
      case _PairingPhase.scanning:
        return Icons.bluetooth_searching;
      case _PairingPhase.found:
        return Icons.devices;
      case _PairingPhase.pairing:
        return Icons.sync;
      case _PairingPhase.success:
        return Icons.check;
      case _PairingPhase.error:
        return Icons.close;
    }
  }

  String get _subtitle {
    switch (_phase) {
      case _PairingPhase.scanning:
        return 'Keep your device nearby with Bluetooth enabled';
      case _PairingPhase.found:
        return 'Tap "Connect & Pair" to set up this device';
      case _PairingPhase.pairing:
        return 'This may take up to 2 minutes. Don\'t close the app.';
      case _PairingPhase.success:
        return 'Your device is ready to use!';
      case _PairingPhase.error:
        return 'Check that the device is in pairing mode and try again.';
    }
  }
}

// ── Pairing phases ──
enum _PairingPhase { scanning, found, pairing, success, error }

// ── Radar rings painter (concentric pulsing circles) ──
class _RadarRingsPainter extends CustomPainter {
  final double progress;
  final Color color;

  _RadarRingsPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;

    for (int i = 0; i < 3; i++) {
      final ringProgress = (progress + i * 0.33) % 1.0;
      final radius = maxRadius * ringProgress;
      final opacity = (1.0 - ringProgress) * 0.35;

      if (opacity > 0) {
        final paint = Paint()
          ..color = color.withOpacity(opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawCircle(center, radius, paint);
      }
    }

    for (int i = 1; i <= 3; i++) {
      final paint = Paint()
        ..color = color.withOpacity(0.12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawCircle(center, maxRadius * i / 3, paint);
    }

    final linePaint = Paint()
      ..color = color.withOpacity(0.08)
      ..strokeWidth = 1.0;
    canvas.drawLine(
        Offset(0, size.height / 2), Offset(size.width, size.height / 2), linePaint);
    canvas.drawLine(
        Offset(size.width / 2, 0), Offset(size.width / 2, size.height), linePaint);
  }

  @override
  bool shouldRepaint(covariant _RadarRingsPainter old) =>
      old.progress != progress;
}

// ── Radar sweep painter (rotating gradient line) ──
class _RadarSweepPainter extends CustomPainter {
  final Color color;

  _RadarSweepPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: -0.15,
        endAngle: 0.0,
        colors: [
          color.withOpacity(0.0),
          color.withOpacity(0.18),
        ],
        transform: const GradientRotation(-pi / 2),
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawCircle(center, radius, sweepPaint);

    final linePaint = Paint()
      ..color = color.withOpacity(0.7)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, Offset(center.dx, center.dy - radius), linePaint);
  }

  @override
  bool shouldRepaint(covariant _RadarSweepPainter old) => false;
}