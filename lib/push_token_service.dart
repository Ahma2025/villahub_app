import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PushTokenService {
  final SupabaseClient sb;

  PushTokenService(this.sb);

  String get _platform {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

  Future<void> initAndSyncToken() async {
    final user = sb.auth.currentUser;
    if (user == null) return;

    final fcmToken = await FirebaseMessaging.instance.getToken();
    if (fcmToken == null || fcmToken.isEmpty) return;

    await _upsertToken(user.id, fcmToken);

    // لو تغيّر التوكن لاحقًا
    FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
      final u = sb.auth.currentUser;
      if (u == null) return;
      if (newToken.isEmpty) return;
      await _upsertToken(u.id, newToken);
    });
  }

  Future<void> _upsertToken(String userId, String token) async {
    await sb.from('device_tokens').upsert(
      {
        'user_id': userId,
        'token': token,
        'platform': _platform,
        'is_active': true,
        'last_seen_at': DateTime.now().toIso8601String(),
      },
      onConflict: 'user_id,token',
    );
  }
}
