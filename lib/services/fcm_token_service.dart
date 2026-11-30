import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

class FcmTokenService {
  FcmTokenService._();

  static final FcmTokenService instance = FcmTokenService._();

  final _firestore = FirebaseFirestore.instance;
  final _messaging = FirebaseMessaging.instance;

  Future<void> registerToken(String tuyaUid) async {
    try {
      final token = await _messaging.getToken();
      if (token == null) return;

      await _saveToken(tuyaUid, token);

      _messaging.onTokenRefresh.listen((newToken) {
        _saveToken(tuyaUid, newToken);
      });
    } catch (e) {
      print('FCM token register error: $e');
    }
  }

  Future<void> _saveToken(String tuyaUid, String token) async {
    await _firestore.collection('users').doc(tuyaUid).set(
      {
        'fcmToken': token,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    print('FCM token saved for user: $tuyaUid');
  }
}