import 'package:workmanager/workmanager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:tuya_flutter_ha_sdk/tuya_flutter_ha_sdk.dart';
import 'notification_service.dart';
import 'auth_storage.dart';
import '../config/tuya_config.dart';

const String lockStatusTaskName = "checkLockStatusTask";

const _lockStateDps = ['47', '18', '2', '15', '36'];
const _alarmDps = ['8', '21'];

void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == lockStatusTaskName) {
      await _checkAllLocks();
    }
    return Future.value(true);
  });
}

Future<void> _checkAllLocks() async {
  try {
    await Firebase.initializeApp();

    await TuyaFlutterHaSdk.tuyaSdkInit(
      androidKey: TuyaConfig.androidAppKey,
      androidSecret: TuyaConfig.androidAppSecret,
      iosKey: TuyaConfig.iosAppKey,
      iosSecret: TuyaConfig.iosAppSecret,
    );

    final isLoggedIn = await TuyaFlutterHaSdk.checkLogin();
    if (!isLoggedIn) {
      final creds = await AuthStorage.instance.getCredentials();
      if (creds.username == null || creds.password == null) return;
      await TuyaFlutterHaSdk.loginWithUid(
        countryCode: '91',
        uid: creds.username!,
        password: creds.password!,
        createHome: true,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final homeId = prefs.getInt('tuya_home_id');
    if (homeId == null) return;

    final devices = await TuyaFlutterHaSdk.getHomeDevices(homeId: homeId);

    for (final d in devices) {
      final devId = d['devId']?.toString() ?? d['id']?.toString();
      final dps = d['dps'] as Map?;
      if (devId == null || dps == null) continue;

      final isLock = _lockStateDps.any((k) => dps.containsKey(k));
      if (!isLock) continue;

      await _checkSingleLockStatus(devId, dps, prefs);
    }
  } catch (e) {
    print('Lock status check error: $e');
  }
}

Future<void> _checkSingleLockStatus(
    String devId, Map dps, SharedPreferences prefs) async {
  String? currentState;
  for (final key in _lockStateDps) {
    if (dps.containsKey(key) && dps[key] != null) {
      currentState = '${key}:${dps[key]}';
      break;
    }
  }
  if (currentState == null) return;

  final prevKey = 'lock_status_$devId';
  final previousState = prefs.getString(prevKey);

  if (previousState != null && previousState != currentState) {
    await NotificationService.instance.showStatusChangeNotification(
      devId: devId,
      isLocked: _interpretLocked(currentState),
    );
  }
  await prefs.setString(prevKey, currentState);

  for (final key in _alarmDps) {
    if (dps.containsKey(key) && dps[key] != null && dps[key] != false) {
      await NotificationService.instance.showAlarmNotification(
        devId: devId,
        alarm: dps[key].toString(),
      );
    }
  }
}

bool _interpretLocked(String stateStr) {
  final parts = stateStr.split(':');
  final key = parts[0];
  final val = parts[1];
  if (key == '47') return val == 'false';
  return val == 'true' || val == 'closed' || val == '1';
}
