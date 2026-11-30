import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;

  final FlutterLocalNotificationsPlugin _localNotifications =
  FlutterLocalNotificationsPlugin();

  /// Initialize notification service
  Future<void> initialize() async {
    // Android notification icon
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );

    const initializationSettings = InitializationSettings(
      android: androidSettings,
    );

    await _localNotifications.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: _onNotificationTap,
    );

    // Android notification channel
    const androidChannel = AndroidNotificationChannel(
      'smart_lock_notifications',
      'Smart Lock Notifications',
      description: 'Notifications from Securis SmartLock',
      importance: Importance.high,
    );

    await _localNotifications
        .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(androidChannel);

    // Listen for foreground Firebase notifications
    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

    // When user taps a notification while app is in background
    FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

    // When app was completely closed and opened from notification
    final initialMessage = await _messaging.getInitialMessage();

    if (initialMessage != null) {
      _handleNotificationTap(initialMessage);
    }

    print('NotificationService initialized');
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    print('========== FCM MESSAGE ==========');
    print('Title: ${message.notification?.title}');
    print('Body: ${message.notification?.body}');
    print('Data: ${message.data}');
    print('=================================');

    final notification = message.notification;

    if (notification == null) return;

    await _showLocalNotification(
      title: notification.title ?? 'Securis SmartLock',
      body: notification.body ?? '',
    );
  }

  /// Show notification on phone
  Future<void> _showLocalNotification({
    required String title,
    required String body,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      'smart_lock_notifications',
      'Smart Lock Notifications',
      channelDescription: 'Notifications from Securis SmartLock',
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      icon: '@mipmap/ic_launcher',
    );

    const notificationDetails = NotificationDetails(
      android: androidDetails,
    );

    await _localNotifications.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      notificationDetails,
    );
  }

  Future<void> showStatusChangeNotification({
    required String devId,
    required bool isLocked,
  }) async {
    await _showLocalNotification(
      title: 'Securis SmartLock',
      body: isLocked ? 'Door Locked 🔒' : 'Door Unlocked 🔓',
    );
  }

  Future<void> showAlarmNotification({
    required String devId,
    required String alarm,
  }) async {
    await _showLocalNotification(
      title: 'Securis SmartLock — Alert',
      body: 'Alarm: $alarm',
    );
  }

  DateTime? _listenStart;
  final Set<String> _shownIds = {};

  void startEventListener() {
    _listenStart = DateTime.now();
    print('>>> Event listener STARTED');

    FirebaseFirestore.instance
        .collection('events')
        .snapshots()
        .listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type == DocumentChangeType.removed) continue;

        final id = change.doc.id;
        if (_shownIds.contains(id)) continue;

        final data = change.doc.data();
        if (data == null) continue;

        final ts = data['time'];
        if (ts == null) continue;

        _shownIds.add(id);

        if (ts is Timestamp &&
            ts.toDate().isBefore(_listenStart!.subtract(
                const Duration(seconds: 5)))) {
          continue;
        }

        print('>>> Event received: ${data['message']}');

        final isDoorbell = data['type'] == 'doorbell';
        _showLocalNotification(
          title: isDoorbell ? 'Doorbell' : 'Securis SmartLock',
          body: data['message']?.toString() ?? '',
        );
      }
    }, onError: (e) {
      print('>>> Event listener ERROR: $e');
    });
  }

  /// Notification tapped
  void _handleNotificationTap(RemoteMessage message) {
    print('Notification tapped');
    print('Notification data: ${message.data}');

    // Smart Lock screen
    // Notification screen
    // Doorbell screen
  }


  /// Local notification tapped
  void _onNotificationTap(NotificationResponse response) {
    print('Local notification tapped');
    print('Payload: ${response.payload}');
  }
}