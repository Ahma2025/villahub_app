import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'guest_bookings_screen.dart';
import 'host_booking_management_screen.dart';

class AppNotification {
  final String id;
  final String type;
  final String title;
  final String body;
  final bool isRead;
  final DateTime createdAt;

  final String? villaId;
  final String? bookingId;
  final String? holdId;

  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.isRead,
    required this.createdAt,
    this.villaId,
    this.bookingId,
    this.holdId,
  });

  factory AppNotification.fromMap(Map<String, dynamic> map) {
    String? _nullableStr(dynamic v) {
      final s = (v ?? '').toString().trim();
      return s.isEmpty ? null : s;
    }

    DateTime _parseDate(dynamic v) {
      final s = (v ?? '').toString().trim();
      return DateTime.tryParse(s) ?? DateTime.now();
    }

    return AppNotification(
      id: (map['id'] ?? '').toString(),
      type: (map['type'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
      isRead: (map['is_read'] ?? false) == true,
      createdAt: _parseDate(map['created_at']),
      villaId: _nullableStr(map['villa_id']),
      bookingId: _nullableStr(map['booking_id']),
      holdId: _nullableStr(map['hold_id']),
    );
  }
}

class NotificationService {
  final SupabaseClient sb;
  NotificationService(this.sb);

  Future<List<AppNotification>> fetchMyNotifications({int limit = 50}) async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return [];

    final res = await sb
        .from('notifications')
        .select(
          'id,type,title,body,is_read,created_at,villa_id,booking_id,hold_id',
        )
        .eq('recipient_user_id', uid)
        .order('created_at', ascending: false)
        .limit(limit);

    if (res is! List) return [];
    return res
        .whereType<Map>()
        .map((m) => AppNotification.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> markRead(String id) async {
    await sb.from('notifications').update({'is_read': true}).eq('id', id);
  }

  Future<void> markAllAsRead() async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return;

    await sb
        .from('notifications')
        .update({'is_read': true})
        .eq('recipient_user_id', uid)
        .eq('is_read', false);
  }

  Future<int> fetchUnreadCount() async {
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return 0;

    final res = await sb
        .from('notifications')
        .select('id')
        .eq('recipient_user_id', uid)
        .eq('is_read', false)
        .limit(200);

    if (res is! List) return 0;
    return res.length;
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  static const routeName = '/notifications';

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  SupabaseClient get _sb => Supabase.instance.client;
  late final NotificationService _service;

  bool _loading = true;
  String? _error;
  List<AppNotification> _items = [];

  String _role = 'guest'; // guest | host

  @override
  void initState() {
    super.initState();
    _service = NotificationService(_sb);

    // تحميل الإشعارات + الدور
    _init();

    // أول ما الصفحة تفتح: علّم الكل كمقروء عشان العداد يصير صفر
    _markAllReadSilently();
  }

  Future<void> _init() async {
    await _loadRole();
    await _load();
  }

  Future<void> _loadRole() async {
    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      _role = 'guest';
      return;
    }

    try {
      final profile =
          await _sb.from('profiles').select('role').eq('id', uid).maybeSingle();
      final r = (profile?['role'] as String?) ?? 'guest';
      _role = r.trim().isEmpty ? 'guest' : r.trim();
    } catch (_) {
      _role = 'guest';
    }
  }

  Future<void> _markAllReadSilently() async {
    try {
      await _service.markAllAsRead();
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final list = await _service.fetchMyNotifications(limit: 50);
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _markRead(AppNotification n) async {
    if (n.isRead) return;
    try {
      await _service.markRead(n.id);
    } catch (_) {}
  }

  Future<void> _onTapNotification(AppNotification n) async {
    // 1) خليه مقروء
    await _markRead(n);

    // 2) روح على الصفحة المناسبة
    if (!mounted) return;

    if (_role == 'host') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => HostBookingManagementScreen(
            initialVillaId: n.villaId,
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const GuestBookingsScreen(),
        ),
      );
    }

    // 3) رجّع حدّث القائمة (عشان اللون/القراءة)
    if (mounted) {
      await _load();
    }
  }

  String _timeLabel(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإشعارات'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: () async {
              await _load();
              await _markAllReadSilently();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _load();
          await _markAllReadSilently();
        },
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 24),
                      Center(
                        child: Text(
                          'صار خطأ: $_error',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  )
                : _items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 24),
                          Center(
                            child: Text(
                              'لا يوجد إشعارات حالياً',
                              style: TextStyle(fontSize: 16),
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(12),
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final n = _items[i];

                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _onTapNotification(n),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: n.isRead
                                    ? Colors.white
                                    : const Color(0xFFF5F3FF),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: n.isRead
                                      ? const Color(0xFFE5E7EB)
                                      : const Color(0xFF7C5CFA),
                                  width: n.isRead ? 1 : 1.2,
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    n.isRead
                                        ? Icons.notifications_none
                                        : Icons.notifications_active,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          n.title,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          n.body,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            height: 1.5,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          _timeLabel(n.createdAt),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.black54,
                                            fontWeight: FontWeight.w600,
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
                      ),
      ),
    );
  }
}
