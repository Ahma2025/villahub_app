import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_screen.dart';
import 'villa_details_screen.dart';

class GuestBookingsScreen extends StatefulWidget {
  const GuestBookingsScreen({super.key});

  @override
  State<GuestBookingsScreen> createState() => _GuestBookingsScreenState();
}

class _GuestBookingsScreenState extends State<GuestBookingsScreen>
    with SingleTickerProviderStateMixin {
  final SupabaseClient _sb = Supabase.instance.client;

  late final TabController _tab;

  static const Color _bg = Color(0xFFF8F9FB);
  static const Color _card = Colors.white;
  static const Color _primary = Color(0xFF7C5CFA);
  static const Color _textDark = Color(0xFF0B2A4A);
  static const Color _muted = Color(0xFF6B7280);
  static const Color _border = Color(0xFFE5E7EB);

  static const String _fallbackImage =
      'https://images.unsplash.com/photo-1523217582562-09d0def993a6?auto=format&fit=crop&w=1600&q=80';

  bool _loading = true;
  String? _error;

  List<GuestBookingItem> _pending = const [];
  List<GuestBookingItem> _confirmed = const [];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  // ===== Helpers =====
  int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  double _toDouble(dynamic v) {
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0.0;
  }

  DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    return DateTime.tryParse(s);
  }

  String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String _periodAr(String p) {
    final x = p.trim().toLowerCase();
    if (x == 'morning') return 'صباح';
    if (x == 'evening') return 'مساء';
    if (x == 'full' || x == 'full_day' || x == 'full-day') return 'كامل';
    return p.trim().isEmpty ? '—' : p;
  }

  String _statusAr(String s) {
    final x = s.trim().toLowerCase();
    if (x == 'pending') return 'قيد الانتظار';
    if (x == 'confirmed') return 'مؤكدة';
    if (x == 'rejected') return 'مرفوضة';
    if (x == 'cancelled' || x == 'canceled') return 'ملغاة';
    return s.trim().isEmpty ? '—' : s;
  }

  Color _statusBg(String s) {
    final x = s.trim().toLowerCase();
    if (x == 'pending') return const Color(0xFFFFF7ED);
    if (x == 'confirmed') return const Color(0xFFECFDF3);
    if (x == 'rejected') return const Color(0xFFFEF2F2);
    if (x == 'cancelled' || x == 'canceled') return const Color(0xFFF3F4F6);
    return const Color(0xFFF3F4F6);
  }

  Color _statusFg(String s) {
    final x = s.trim().toLowerCase();
    if (x == 'pending') return const Color(0xFFB45309);
    if (x == 'confirmed') return const Color(0xFF027A48);
    if (x == 'rejected') return const Color(0xFFB42318);
    if (x == 'cancelled' || x == 'canceled') return const Color(0xFF374151);
    return const Color(0xFF374151);
  }

  int _coalesceSortOrder(dynamic v) {
    final n = _toInt(v);
    return n <= 0 ? 999999 : n;
  }

  // ===== Cover picker from villa_media =====
  Map<String, String> _buildCoverMap(List<dynamic> mediaRows) {
    final grouped = <String, List<Map<String, dynamic>>>{};

    for (final m in mediaRows) {
      if (m is! Map) continue;
      final villaId = (m['villa_id'] ?? '').toString();
      final url = (m['url'] ?? '').toString();
      final type = (m['media_type'] ?? '').toString();
      if (villaId.isEmpty || url.isEmpty) continue;
      if (type.isNotEmpty && type != 'image') continue;

      grouped.putIfAbsent(villaId, () => <Map<String, dynamic>>[]);
      grouped[villaId]!.add(Map<String, dynamic>.from(m));
    }

    final out = <String, String>{};

    for (final entry in grouped.entries) {
      final list = entry.value;

      list.sort((a, b) {
        final aCover = (a['is_cover'] == true) ? 1 : 0;
        final bCover = (b['is_cover'] == true) ? 1 : 0;
        if (aCover != bCover) return bCover.compareTo(aCover);

        final aSort = _coalesceSortOrder(a['sort_order']);
        final bSort = _coalesceSortOrder(b['sort_order']);
        if (aSort != bSort) return aSort.compareTo(bSort);

        final aCreated = (a['created_at'] ?? '').toString();
        final bCreated = (b['created_at'] ?? '').toString();
        return aCreated.compareTo(bCreated);
      });

      final bestUrl = (list.first['url'] ?? '').toString();
      if (bestUrl.isNotEmpty) out[entry.key] = bestUrl;
    }

    return out;
  }

  Future<Map<String, VillaMini>> _fetchVillasByIds(
      List<String> villaIds) async {
    if (villaIds.isEmpty) return {};

    final res = await _sb
        .from('villas')
        .select('id,name,location,cover_image')
        .inFilter('id', villaIds);

    final rows = (res as List).cast<Map<String, dynamic>>();

    final map = <String, VillaMini>{};
    for (final r in rows) {
      final id = (r['id'] ?? '').toString();
      if (id.isEmpty) continue;
      map[id] = VillaMini(
        id: id,
        name: (r['name'] ?? '—').toString(),
        location: (r['location'] ?? '—').toString(),
        coverImage: (r['cover_image'] ?? '').toString(),
      );
    }
    return map;
  }

  Future<Map<String, String>> _fetchMediaCoversByVillaIds(
      List<String> villaIds) async {
    if (villaIds.isEmpty) return {};
    final media = await _sb
        .from('villa_media')
        .select('villa_id,url,media_type,is_cover,sort_order,created_at')
        .inFilter('villa_id', villaIds)
        .eq('media_type', 'image');

    return _buildCoverMap(media as List);
  }

  // ===== Load ALL (Pending from booking_holds + Confirmed from bookings) =====
  Future<void> _loadAll() async {
    final user = _sb.auth.currentUser;
    if (user == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'يجب تسجيل الدخول لعرض حجوزاتك.';
        _pending = const [];
        _confirmed = const [];
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // 1) Pending from booking_holds (only active holds)
      final holdsRes = await _sb
          .from('booking_holds')
          .select(
              'id,user_id,villa_id,booking_date,start_date,end_date,period,status,total_amount,payment_method,created_at,expires_at')
          .eq('user_id', user.id)
          .eq('status', 'pending')
          .gt('expires_at', DateTime.now().toUtc().toIso8601String())
          .order('created_at', ascending: false);

      final holdsRows = (holdsRes as List).cast<Map<String, dynamic>>();

      // 2) Confirmed from bookings
      final bookingsRes = await _sb
          .from('bookings')
          .select(
              'id,user_id,villa_id,start_date,end_date,booking_date,period,status,total_amount,payment_method,created_at')
          .eq('user_id', user.id)
          .eq('status', 'confirmed')
          .order('created_at', ascending: false);

      final bookingsRows = (bookingsRes as List).cast<Map<String, dynamic>>();

      // 3) Gather villa ids (from both)
      final villaIdsSet = <String>{};
      for (final r in holdsRows) {
        final v = (r['villa_id'] ?? '').toString();
        if (v.isNotEmpty) villaIdsSet.add(v);
      }
      for (final r in bookingsRows) {
        final v = (r['villa_id'] ?? '').toString();
        if (v.isNotEmpty) villaIdsSet.add(v);
      }

      final villaIds = villaIdsSet.toList();

      // 4) Fetch villas + media covers
      final villasMap = await _fetchVillasByIds(villaIds);
      final mediaCovers = await _fetchMediaCoversByVillaIds(villaIds);

      String pickImage(String villaId) {
        final v = villasMap[villaId];
        final cover = (v?.coverImage ?? '').trim();
        if (cover.isNotEmpty) return cover;

        final media = (mediaCovers[villaId] ?? '').trim();
        if (media.isNotEmpty) return media;

        return _fallbackImage;
      }

      // 5) Build UI items
      final pending = <GuestBookingItem>[];
      for (final r in holdsRows) {
        final villaId = (r['villa_id'] ?? '').toString();
        final villa = villasMap[villaId];

        final startDate = _parseDate(r['start_date']);
        final endDate = _parseDate(r['end_date']);
        final bookingDate = _parseDate(r['booking_date']);
        final expiresAt = _parseDate(r['expires_at']);

        pending.add(
          GuestBookingItem(
            id: (r['id'] ?? '').toString(),
            source: 'hold',
            villaId: villaId,
            villaName: (villa?.name ?? '—'),
            villaLocation: (villa?.location ?? '—'),
            imageUrl: pickImage(villaId),
            status: (r['status'] ?? '').toString(),
            period: (r['period'] ?? '').toString(),
            totalAmount: _toDouble(r['total_amount']),
            paymentMethod: (r['payment_method'] ?? '').toString(),
            startDate: startDate,
            endDate: endDate,
            bookingDate: bookingDate,
            createdAt: (r['created_at'] ?? '').toString(),
            expiresAt: expiresAt,
          ),
        );
      }

      final confirmed = <GuestBookingItem>[];
      for (final r in bookingsRows) {
        final villaId = (r['villa_id'] ?? '').toString();
        final villa = villasMap[villaId];

        final startDate = _parseDate(r['start_date']);
        final endDate = _parseDate(r['end_date']);
        final bookingDate = _parseDate(r['booking_date']);

        confirmed.add(
          GuestBookingItem(
            id: (r['id'] ?? '').toString(),
            source: 'booking',
            villaId: villaId,
            villaName: (villa?.name ?? '—'),
            villaLocation: (villa?.location ?? '—'),
            imageUrl: pickImage(villaId),
            status: (r['status'] ?? '').toString(),
            period: (r['period'] ?? '').toString(),
            totalAmount: _toDouble(r['total_amount']),
            paymentMethod: (r['payment_method'] ?? '').toString(),
            startDate: startDate,
            endDate: endDate,
            bookingDate: bookingDate,
            createdAt: (r['created_at'] ?? '').toString(),
            expiresAt: null,
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _pending = pending;
        _confirmed = confirmed;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'صار خطأ أثناء تحميل الحجوزات: $e';
      });
    }
  }

  void _goLogin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  // ===== Villa details (for "عرض التفاصيل") =====
  List<String> _toTextArray(dynamic v) {
    if (v == null) return const [];
    if (v is List) {
      return v
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }
    return const [];
  }

  Future<List<DayPrice>> _fetchWeeklyPrices(String villaId) async {
    try {
      final res = await _sb
          .from('villa_prices')
          .select('day_name,morning,evening,full_day')
          .eq('villa_id', villaId);

      final rows = (res as List).cast<Map<String, dynamic>>();

      final list = rows.map((m) {
        return DayPrice(
          dayAr: (m['day_name'] ?? '').toString(),
          morning: _toDouble(m['morning']),
          evening: _toDouble(m['evening']),
          fullDay: _toDouble(m['full_day']),
        );
      }).toList();

      int daySort(String dayAr) {
        final d = dayAr.trim();
        if (d == 'الأحد' || d == 'الاحد') return 1;
        if (d == 'الإثنين' || d == 'الاثنين') return 2;
        if (d == 'الثلاثاء') return 3;
        if (d == 'الأربعاء' || d == 'الاربعاء') return 4;
        if (d == 'الخميس') return 5;
        if (d == 'الجمعة') return 6;
        if (d == 'السبت') return 7;
        return 99;
      }

      list.sort((a, b) => daySort(a.dayAr).compareTo(daySort(b.dayAr)));

      if (list.isNotEmpty) return list;
    } catch (_) {}

    final res2 = await _sb
        .from('villa_effective_prices')
        .select('day_ar,morning,evening,full_day')
        .eq('villa_id', villaId);

    final rows2 = (res2 as List).cast<Map<String, dynamic>>();

    final list2 = rows2.map((m) {
      return DayPrice(
        dayAr: (m['day_ar'] ?? '').toString(),
        morning: _toDouble(m['morning']),
        evening: _toDouble(m['evening']),
        fullDay: _toDouble(m['full_day']),
      );
    }).toList();

    int daySort2(String dayAr) {
      final d = dayAr.trim();
      if (d == 'الأحد' || d == 'الاحد') return 1;
      if (d == 'الإثنين' || d == 'الاثنين') return 2;
      if (d == 'الثلاثاء') return 3;
      if (d == 'الأربعاء' || d == 'الاربعاء') return 4;
      if (d == 'الخميس') return 5;
      if (d == 'الجمعة') return 6;
      if (d == 'السبت') return 7;
      return 99;
    }

    list2.sort((a, b) => daySort2(a.dayAr).compareTo(daySort2(b.dayAr)));

    return list2;
  }

  Future<Map<String, dynamic>?> _fetchVillaDetailsRow(String villaId) async {
    try {
      final row = await _sb
          .from('villas')
          .select(
              'description, amenities, location_details, cover_image, guests, rating')
          .eq('id', villaId)
          .maybeSingle();
      if (row == null) return null;
      return Map<String, dynamic>.from(row as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openVillaDetails(GuestBookingItem item) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    List<DayPrice> prices = const [];
    Map<String, dynamic>? detailsRow;

    try {
      prices = await _fetchWeeklyPrices(item.villaId);
    } catch (_) {
      prices = const [
        DayPrice(dayAr: 'الأحد', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'الإثنين', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'الثلاثاء', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'الأربعاء', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'الخميس', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'الجمعة', morning: 0, evening: 0, fullDay: 0),
        DayPrice(dayAr: 'السبت', morning: 0, evening: 0, fullDay: 0),
      ];
    }

    detailsRow = await _fetchVillaDetailsRow(item.villaId);

    if (mounted) Navigator.pop(context);

    final description = (detailsRow?['description'] ?? '').toString();
    final locationDetails = (detailsRow?['location_details'] ?? '').toString();
    final amenities = _toTextArray(detailsRow?['amenities']);

    final coverImage = (detailsRow?['cover_image'] ?? '').toString().trim();
    final finalImageUrl = coverImage.isNotEmpty ? coverImage : item.imageUrl;

    final guests = _toInt(detailsRow?['guests']);
    final rating = _toDouble(detailsRow?['rating']);
    final reviews = 0;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VillaDetailsScreen(
          villa: VillaDetailsArgs(
            villaId: item.villaId,
            name: item.villaName,
            location: item.villaLocation,
            locationDetails:
                locationDetails.trim().isEmpty ? null : locationDetails,
            guests: guests,
            rating: rating,
            reviews: reviews,
            imageUrl: finalImageUrl,
            description:
                description.trim().isEmpty ? 'لا يوجد وصف.' : description,
            amenities: amenities,
            prices: prices,
            media: const [],
            specialPrices: const [],
            discounts: const [],
          ),
        ),
      ),
    );
  }

  // ===== UI =====
  Widget _chipStatus(String status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _statusBg(status),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _border),
      ),
      child: Text(
        _statusAr(status),
        style: TextStyle(
          color: _statusFg(status),
          fontWeight: FontWeight.w900,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _kvRow(String k, String v) {
    return Row(
      children: [
        Text(
          k,
          style: const TextStyle(
            color: _muted,
            fontWeight: FontWeight.w800,
          ),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            v,
            textAlign: TextAlign.left,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _textDark,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ],
    );
  }

  Widget _emptyState({
    required String title,
    required String subtitle,
    required VoidCallback onAction,
    required String actionText,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: _border),
              ),
              child: const Icon(Icons.event_busy, color: _muted, size: 30),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _textDark,
                fontWeight: FontWeight.w900,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _muted,
                fontWeight: FontWeight.w700,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 46,
              child: ElevatedButton(
                onPressed: onAction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  actionText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bookingCard(GuestBookingItem b) {
    final s = b.startDate;
    final e = b.endDate;

    String dateLabel = '—';
    if (s != null && e != null) {
      dateLabel = (s.year == e.year && s.month == e.month && s.day == e.day)
          ? _fmtDate(s)
          : '${_fmtDate(s)}  →  ${_fmtDate(e)}';
    } else if (b.bookingDate != null) {
      dateLabel = _fmtDate(b.bookingDate!);
    }

    String? expiresLabel;
    if (b.source == 'hold' && b.expiresAt != null) {
      final exp = b.expiresAt!.toLocal();
      expiresLabel =
          '${_fmtDate(exp)} ${exp.hour.toString().padLeft(2, '0')}:${exp.minute.toString().padLeft(2, '0')}';
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 14,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openVillaDetails(b),
        child: Column(
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.network(
                  b.imageUrl.trim().isEmpty ? _fallbackImage : b.imageUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Image.network(
                    _fallbackImage,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          b.villaName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _textDark,
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _chipStatus(b.status),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.place_outlined, size: 16, color: _muted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          b.villaLocation,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      children: [
                        _kvRow('التاريخ', dateLabel),
                        const SizedBox(height: 8),
                        _kvRow('الفترة', _periodAr(b.period)),
                        const SizedBox(height: 8),
                        _kvRow(
                          'المبلغ',
                          b.totalAmount <= 0 ? '—' : '${b.totalAmount.toInt()}',
                        ),
                        if (b.paymentMethod.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _kvRow('طريقة الدفع', b.paymentMethod),
                        ],
                        if (expiresLabel != null) ...[
                          const SizedBox(height: 8),
                          _kvRow('تنتهي المهلة', expiresLabel),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _openVillaDetails(b),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _primary,
                            side: const BorderSide(color: _primary),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          child: const Text(
                            'عرض التفاصيل',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _listOf(List<GuestBookingItem> items, {required String emptyTitle}) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return _emptyState(
        title: 'صار في مشكلة',
        subtitle: _error!,
        onAction: () {
          final user = _sb.auth.currentUser;
          if (user == null) {
            _goLogin();
          } else {
            _loadAll();
          }
        },
        actionText:
            _sb.auth.currentUser == null ? 'تسجيل الدخول' : 'إعادة المحاولة',
      );
    }

    if (items.isEmpty) {
      return _emptyState(
        title: emptyTitle,
        subtitle: 'لما تعمل حجز رح يبين هون بشكل مرتب.',
        onAction: _loadAll,
        actionText: 'تحديث',
      );
    }

    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 10, bottom: 22),
        itemCount: items.length,
        itemBuilder: (_, i) => _bookingCard(items[i]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'حجوزاتي',
            style: TextStyle(
              color: _textDark,
              fontWeight: FontWeight.w900,
            ),
          ),
          iconTheme: const IconThemeData(color: _textDark),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(54),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              alignment: Alignment.centerRight,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _border),
                ),
                child: TabBar(
                  controller: _tab,
                  indicator: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _border),
                  ),
                  labelColor: _textDark,
                  unselectedLabelColor: _muted,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w900),
                  unselectedLabelStyle:
                      const TextStyle(fontWeight: FontWeight.w800),
                  tabs: [
                    Tab(text: 'قيد الانتظار (${_pending.length})'),
                    Tab(text: 'مؤكدة (${_confirmed.length})'),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: TabBarView(
          controller: _tab,
          children: [
            _listOf(_pending, emptyTitle: 'لا يوجد حجوزات قيد الانتظار'),
            _listOf(_confirmed, emptyTitle: 'لا يوجد حجوزات مؤكدة'),
          ],
        ),
      ),
    );
  }
}

class VillaMini {
  final String id;
  final String name;
  final String location;
  final String coverImage;

  const VillaMini({
    required this.id,
    required this.name,
    required this.location,
    required this.coverImage,
  });
}

class GuestBookingItem {
  final String id;
  final String source; // 'hold' | 'booking'
  final String villaId;

  final String villaName;
  final String villaLocation;
  final String imageUrl;

  final String status;
  final String period;

  final double totalAmount;
  final String paymentMethod;

  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? bookingDate;

  final String createdAt;

  final DateTime? expiresAt; // only for holds

  const GuestBookingItem({
    required this.id,
    required this.source,
    required this.villaId,
    required this.villaName,
    required this.villaLocation,
    required this.imageUrl,
    required this.status,
    required this.period,
    required this.totalAmount,
    required this.paymentMethod,
    required this.startDate,
    required this.endDate,
    required this.bookingDate,
    required this.createdAt,
    required this.expiresAt,
  });
}
