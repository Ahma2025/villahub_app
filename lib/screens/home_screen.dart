import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_screen.dart';
import 'villas_screen.dart';
import 'profile_screen.dart';
import 'host_dashboard_screen.dart';
import 'villa_details_screen.dart';
import 'guest_bookings_screen.dart';
import 'notifications_screen.dart';
import '../push_token_service.dart';

class Chalet {
  final String id;
  final String name;
  final String location;
  final String info;
  final String imageUrl;

  // تفاصيل اختيارية لصفحة التفاصيل
  final int guests;
  final double rating;
  final int reviews;
  final List<DayPrice> prices;

  const Chalet({
    required this.id,
    required this.name,
    required this.location,
    required this.info,
    required this.imageUrl,
    required this.guests,
    required this.rating,
    required this.reviews,
    required this.prices,
  });
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final SupabaseClient _sb = Supabase.instance.client;

  final PageController _pageController = PageController();
  Timer? _timer;
  int _currentIndex = 0;

  StreamSubscription<AuthState>? _authSub;

  bool _loadingAuth = true;
  bool _isLoggedIn = false;
  String _role = 'guest'; // guest | host
  String _hostStatus = 'approved'; // pending | approved | rejected

  bool _loadingSlider = true;
  List<Chalet> _chalets = const [];

  static const String _fallbackImage =
      'https://images.unsplash.com/photo-1523217582562-09d0def993a6?auto=format&fit=crop&w=1600&q=80';

  // ===== إشعارات (عداد الجرس) =====
  int _unreadCount = 0;
  bool _loadingUnread = false;

  // ====== Demo fallback (نفس اللي عندك) ======
  final List<Chalet> _demo = const [
    Chalet(
      id: 'demo1',
      name: 'شاليه النخيل',
      location: 'نابلس - فلسطين',
      info: 'مناسب للعائلات، مطبخ مجهز وحديقة واسعة.',
      imageUrl:
          'https://images.unsplash.com/photo-1505693416388-ac5ce068fe85?auto=format&fit=crop&w=1600&q=80',
      guests: 0,
      rating: 0,
      reviews: 0,
      prices: [],
    ),
    Chalet(
      id: 'demo2',
      name: 'شاليه الهدوء',
      location: 'طولكرم - فلسطين',
      info: 'مسبح خاص، جلسات خارجية وأجواء هادئة.',
      imageUrl:
          'https://images.unsplash.com/photo-1564013799919-ab600027ffc6?auto=format&fit=crop&w=1600&q=80',
      guests: 0,
      rating: 0,
      reviews: 0,
      prices: [],
    ),
    Chalet(
      id: 'demo3',
      name: 'شاليه البانوراما',
      location: 'رام الله - فلسطين',
      info: 'إطلالة مميزة، شواء وخدمات راقية.',
      imageUrl:
          'https://images.unsplash.com/photo-1523217582562-09d0def993a6?auto=format&fit=crop&w=1600&q=80',
      guests: 0,
      rating: 0,
      reviews: 0,
      prices: [],
    ),
  ];

  @override
  void initState() {
    super.initState();

    _initAuthState();
    _loadSlider();

    // listen login/logout
    _authSub = _sb.auth.onAuthStateChange.listen((_) async {
      await _initAuthState();
      // بعد أي تغيير auth، نحدّث عداد الإشعارات
      await _loadUnreadCount();
      // بعد أي تغيير auth، ممكن كمان نعيد تحميل السلايدر لو بتحب
      // await _loadSlider();
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _timer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _initAuthState() async {
    final user = _sb.auth.currentUser;
    final loggedIn = user != null;

    if (!mounted) return;
    setState(() {
      _isLoggedIn = loggedIn;
      _role = 'guest';
      _hostStatus = 'approved';
      _loadingAuth = false;
    });

    if (!loggedIn) {
      if (mounted) setState(() => _unreadCount = 0);
      return;
    }

    // 🔥 مزامنة FCM token مع Supabase
    await PushTokenService(_sb).initAndSyncToken();

    // قراءة role + host_status من profiles (إذا موجودة)
    try {
      final profile = await _sb
          .from('profiles')
          .select('role, host_status')
          .eq('id', user.id)
          .maybeSingle();

      final role = (profile?['role'] as String?) ?? 'guest';
      final hostStatus = (profile?['host_status'] as String?) ?? 'approved';

      if (!mounted) return;
      setState(() {
        _role = role;
        _hostStatus = hostStatus;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _role = 'guest';
        _hostStatus = 'approved';
      });
    }

    // بعد ما عرفنا إنو في يوزر، حدّث عداد الإشعارات
    await _loadUnreadCount();
  }

  Future<void> _loadUnreadCount() async {
    if (_loadingUnread) return;

    final uid = _sb.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => _unreadCount = 0);
      return;
    }

    setState(() => _loadingUnread = true);

    try {
      final service = NotificationService(_sb);
      final c = await service.fetchUnreadCount();
      if (!mounted) return;
      setState(() => _unreadCount = c);
    } catch (_) {
      if (!mounted) return;
      setState(() => _unreadCount = 0);
    } finally {
      if (mounted) setState(() => _loadingUnread = false);
    }
  }

  void _startAutoSlide() {
    _timer?.cancel();
    if (_chalets.isEmpty) return;

    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      final next = (_currentIndex + 1) % _chalets.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    });
  }

  List<DayPrice> _parsePrices(dynamic raw) {
    if (raw == null || raw is! List) return const [];
    final out = <DayPrice>[];
    for (final item in raw) {
      if (item is Map) {
        final dayAr =
            (item['day_ar'] ?? item['dayAr'] ?? item['day'] ?? '').toString();
        final morning = (item['morning'] is num)
            ? (item['morning'] as num).toDouble()
            : double.tryParse('${item['morning']}') ?? 0.0;
        final evening = (item['evening'] is num)
            ? (item['evening'] as num).toDouble()
            : double.tryParse('${item['evening']}') ?? 0.0;
        final fullDay = (item['full_day'] is num)
            ? (item['full_day'] as num).toDouble()
            : double.tryParse('${item['full_day']}') ?? 0.0;

        if (dayAr.trim().isEmpty) continue;
        out.add(DayPrice(
          dayAr: dayAr,
          morning: morning,
          evening: evening,
          fullDay: fullDay,
        ));
      }
    }
    return out;
  }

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

  bool _toBool(dynamic v, {bool fallback = false}) {
    if (v == null) return fallback;
    if (v is bool) return v;
    final s = v.toString().trim().toLowerCase();
    if (s == 'true' || s == 't' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == 'f' || s == '0' || s == 'no') return false;
    return fallback;
  }

  DateTime _parseDate(dynamic v) {
    if (v == null) {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day);
    }
    if (v is DateTime) return DateTime(v.year, v.month, v.day);
    final s = v.toString().trim();
    if (s.isEmpty) {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day);
    }
    final dt = DateTime.tryParse(s);
    if (dt != null) return DateTime(dt.year, dt.month, dt.day);
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  int _coalesceSortOrder(dynamic v) {
    final n = _toInt(v);
    return n <= 0 ? 999999 : n;
  }

  Map<String, String> _buildCoverMap(List<dynamic> mediaRows) {
    // preference:
    // 1) is_cover = true
    // 2) lower sort_order
    // 3) older created_at (asc)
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
              'description, amenities, location_details, cover_image, google_maps_url, contact_phone, facebook_url, instagram_url')
          .eq('id', villaId)
          .maybeSingle();
      if (row == null) return null;
      return Map<String, dynamic>.from(row as Map);
    } catch (_) {
      return null;
    }
  }

  Future<List<VillaMediaItem>> _fetchVillaMedia(String villaId) async {
    final res = await _sb
        .from('villa_media')
        .select('url, media_type, is_cover, sort_order')
        .eq('villa_id', villaId)
        .order('is_cover', ascending: false)
        .order('sort_order', ascending: true);

    final rows = (res as List).cast<Map<String, dynamic>>();

    return rows.map((m) {
      return VillaMediaItem(
        url: (m['url'] ?? '').toString(),
        mediaType: (m['media_type'] ?? 'image').toString(),
        isCover: m['is_cover'] == true,
        sortOrder: _toInt(m['sort_order']),
      );
    }).toList();
  }

  Future<List<VillaSpecialPricePeriod>> _fetchSpecialPrices(
      String villaId) async {
    final res = await _sb
        .from('villa_special_prices')
        .select('title,start_date,end_date,morning,evening,full_day,is_active')
        .eq('villa_id', villaId);

    final rows = (res as List).cast<Map<String, dynamic>>();

    final list = rows.map((m) {
      return VillaSpecialPricePeriod(
        title: (m['title'] ?? '').toString(),
        startDate: _parseDate(m['start_date']),
        endDate: _parseDate(m['end_date']),
        morningAdd: _toDouble(m['morning']),
        eveningAdd: _toDouble(m['evening']),
        fullDayAdd: _toDouble(m['full_day']),
        isActive: _toBool(m['is_active'], fallback: true),
      );
    }).toList();

    list.sort((a, b) => a.startDate.compareTo(b.startDate));
    return list;
  }

  Future<List<VillaDiscountPeriod>> _fetchDiscounts(String villaId) async {
    final res = await _sb
        .from('villa_discounts')
        .select('title,start_date,end_date,percent,minimum_nights,is_active')
        .eq('villa_id', villaId);

    final rows = (res as List).cast<Map<String, dynamic>>();

    final list = rows.map((m) {
      return VillaDiscountPeriod(
        title: (m['title'] ?? '').toString(),
        startDate: _parseDate(m['start_date']),
        endDate: _parseDate(m['end_date']),
        percent: _toDouble(m['percent']),
        minimumNights: _toInt(m['minimum_nights']),
        isActive: _toBool(m['is_active'], fallback: true),
      );
    }).toList();

    list.sort((a, b) => a.startDate.compareTo(b.startDate));
    return list;
  }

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

  Future<void> _openChaletDetails(Chalet c) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        return const Center(child: CircularProgressIndicator());
      },
    );

    List<DayPrice> prices = const [];
    Map<String, dynamic>? detailsRow;

    List<VillaMediaItem> media = const [];
    List<VillaSpecialPricePeriod> specialPrices = const [];
    List<VillaDiscountPeriod> discounts = const [];

    try {
      prices = await _fetchWeeklyPrices(c.id);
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

    detailsRow = await _fetchVillaDetailsRow(c.id);

    try {
      media = await _fetchVillaMedia(c.id);
    } catch (_) {
      media = const [];
    }

    try {
      specialPrices = await _fetchSpecialPrices(c.id);
    } catch (_) {
      specialPrices = const [];
    }

    try {
      discounts = await _fetchDiscounts(c.id);
    } catch (_) {
      discounts = const [];
    }

    if (mounted) Navigator.pop(context);

    final description = (detailsRow?['description'] ?? '').toString();
    final locationDetails = (detailsRow?['location_details'] ?? '').toString();
    final amenities = _toTextArray(detailsRow?['amenities']);

    final googleMapsUrl = (detailsRow?['google_maps_url'] ?? '').toString();
    final contactPhone = (detailsRow?['contact_phone'] ?? '').toString();
    final facebookUrl = (detailsRow?['facebook_url'] ?? '').toString();
    final instagramUrl = (detailsRow?['instagram_url'] ?? '').toString();

    final coverImage = (detailsRow?['cover_image'] ?? '').toString();
    final finalImageUrl = (c.imageUrl.trim().isNotEmpty)
        ? c.imageUrl
        : (coverImage.trim().isNotEmpty ? coverImage : '');

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VillaDetailsScreen(
          villa: VillaDetailsArgs(
            villaId: c.id,
            name: c.name,
            location: c.location,
            locationDetails:
                locationDetails.trim().isEmpty ? null : locationDetails,
            googleMapsUrl: googleMapsUrl.trim().isEmpty ? null : googleMapsUrl,
            contactPhone: contactPhone.trim().isEmpty ? null : contactPhone,
            facebookUrl: facebookUrl.trim().isEmpty ? null : facebookUrl,
            instagramUrl: instagramUrl.trim().isEmpty ? null : instagramUrl,
            guests: c.guests,
            rating: c.rating,
            reviews: c.reviews,
            imageUrl: finalImageUrl,
            description:
                description.trim().isEmpty ? 'لا يوجد وصف.' : description,
            amenities: amenities,
            prices: prices,
            media: media,
            specialPrices: specialPrices,
            discounts: discounts,
          ),
        ),
      ),
    );
  }

  Future<void> _loadSlider() async {
    setState(() => _loadingSlider = true);

    try {
      // 1) جيب كل الشاليهات (villas) الفعّالة
      final villas = await _sb
          .from('villas')
          .select(
              'id,name,location,description,guests,rating,is_active,created_at')
          .eq('is_active', true)
          .order('created_at', ascending: false);

      // 2) جيب كل صور الميديا مرة وحدة (images فقط)
      final media = await _sb
          .from('villa_media')
          .select('villa_id,url,media_type,is_cover,sort_order,created_at')
          .eq('media_type', 'image');

      final coverByVillaId = _buildCoverMap(media);

      final list = <Chalet>[];
      for (final r in villas) {
        if (r is! Map) continue;

        final id = (r['id'] ?? '').toString();
        final name = (r['name'] ?? '').toString();
        final location = (r['location'] ?? '').toString();
        final desc = (r['description'] ?? '').toString();

        final guests = _toInt(r['guests']);
        final rating = _toDouble(r['rating']);
        final reviews = 0;

        if (id.isEmpty || name.isEmpty) continue;

        final img = coverByVillaId[id] ?? _fallbackImage;

        list.add(
          Chalet(
            id: id,
            name: name,
            location: location,
            info: desc.isEmpty ? '—' : desc,
            imageUrl: img,
            guests: guests,
            rating: rating,
            reviews: reviews,
            prices: const [],
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _chalets = list.isEmpty ? _demo : list; // fallback ديمو لو فاضي
        _loadingSlider = false;
        _currentIndex = 0;
      });

      _startAutoSlide();
    } catch (e) {
      debugPrint('HOME SLIDER ERROR: $e');

      // fallback ديمو لو صار أي اشي بدون ما نخرب UI
      if (!mounted) return;
      setState(() {
        _chalets = _demo;
        _loadingSlider = false;
        _currentIndex = 0;
      });
      _startAutoSlide();
    }
  }

  void _goLogin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  void _goProfile() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ProfileScreen()),
    );
  }

  void _startPlanning() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const VillasScreen()),
    );
  }

  void _goHostDashboard() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HostDashboardScreen()),
    );
  }

  void _goHostPending() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HostPendingScreen()),
    );
  }

  void _onTapHostPlatform() {
    final status = _hostStatus.trim().toLowerCase();
    if (status == 'approved') {
      _goHostDashboard();
    } else {
      _goHostPending();
    }
  }

  void _goGuestBookings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const GuestBookingsScreen()),
    );
  }

  Future<void> _goNotifications() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );

    // بعد الرجعة من صفحة الإشعارات: حدث العداد عشان يرجع صفر إذا انقرأت
    await _loadUnreadCount();
  }

  Widget _topBtn({
    required String label,
    required VoidCallback onTap,
    required IconData icon,
  }) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18, color: const Color(0xFF7C5CFA)),
      label: Text(
        label,
        style: const TextStyle(
          color: Color(0xFF7C5CFA),
          fontWeight: FontWeight.w900,
        ),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Widget _notifBell() {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: _goNotifications,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            const Icon(
              Icons.notifications_none,
              size: 22,
              color: Color(0xFF0B2A4A),
            ),
            if (_isLoggedIn && _unreadCount > 0)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white, width: 1.6),
                  ),
                  constraints: const BoxConstraints(minWidth: 18),
                  child: Text(
                    _unreadCount > 99 ? '99+' : '$_unreadCount',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 11,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showLogin = !_loadingAuth && !_isLoggedIn;
    final showProfile = !_loadingAuth && _isLoggedIn;
    final showHostDashboard =
        !_loadingAuth && !_isLoggedIn == false && _role == 'host';
    final showGuestBookings = !_loadingAuth && _isLoggedIn && _role == 'guest';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8F9FB),
        body: SafeArea(
          child: Column(
            children: [
              // ====== Top Bar ======
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Row(
                  children: [
                    if (showLogin)
                      _topBtn(
                        label: 'تسجيل الدخول',
                        icon: Icons.login,
                        onTap: _goLogin,
                      ),
                    if (showProfile)
                      _topBtn(
                        label: 'الملف الشخصي',
                        icon: Icons.person_outline,
                        onTap: _goProfile,
                      ),
                    if (showGuestBookings) ...[
                      const SizedBox(width: 8),
                      _topBtn(
                        label: 'حجوزاتي',
                        icon: Icons.event_note_outlined,
                        onTap: _goGuestBookings,
                      ),
                    ],
                    if (showHostDashboard) ...[
                      const SizedBox(width: 8),
                      _topBtn(
                        label: 'منصة المضيفين',
                        icon: Icons.dashboard_outlined,
                        onTap: _onTapHostPlatform,
                      ),
                    ],
                    const Spacer(),
                    _notifBell(),
                  ],
                ),
              ),

              // ====== Body ======
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: SizedBox(
                            height: 360,
                            child: Stack(
                              children: [
                                if (_loadingSlider)
                                  const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                else
                                  PageView.builder(
                                    controller: _pageController,
                                    itemCount: _chalets.length,
                                    onPageChanged: (i) {
                                      setState(() => _currentIndex = i);
                                    },
                                    itemBuilder: (_, index) {
                                      final c = _chalets[index];
                                      return InkWell(
                                        onTap: () => _openChaletDetails(c),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Image.network(
                                              c.imageUrl,
                                              fit: BoxFit.cover,
                                            ),
                                            Container(
                                              decoration: const BoxDecoration(
                                                gradient: LinearGradient(
                                                  begin: Alignment.bottomCenter,
                                                  end: Alignment.topCenter,
                                                  colors: [
                                                    Color(0xB3000000),
                                                    Color(0x20000000),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            Positioned(
                                              right: 18,
                                              bottom: 18,
                                              left: 18,
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    c.name,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 26,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    c.location,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Text(
                                                    c.info,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 14,
                                                      height: 1.5,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),

                                // Dots
                                if (!_loadingSlider && _chalets.isNotEmpty)
                                  Positioned(
                                    left: 12,
                                    bottom: 12,
                                    child: Row(
                                      children:
                                          List.generate(_chalets.length, (i) {
                                        final active = i == _currentIndex;
                                        return AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 250),
                                          margin: const EdgeInsets.symmetric(
                                              horizontal: 3),
                                          width: active ? 18 : 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: active
                                                ? Colors.white
                                                : Colors.white
                                                    .withOpacity(0.45),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                        );
                                      }),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 40),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'هل أنت مستعد لتخطيط فعاليتك المثالية؟',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B2A4A),
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'انضم إلى آلاف العملاء الراضين الذين خلقوا تجارب لا تُنسى معنا',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: Color(0xFF6B7280),
                            height: 1.8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: 260,
                        height: 52,
                        child: ElevatedButton(
                          onPressed: _startPlanning,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF7C5CFA),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'ابدأ التخطيط اليوم',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 50),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HostPendingScreen extends StatelessWidget {
  const HostPendingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8F9FB),
        appBar: AppBar(
          elevation: 0,
          backgroundColor: const Color(0xFFF8F9FB),
          foregroundColor: const Color(0xFF0B2A4A),
          title: const Text(
            'منصة المضيفين',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    blurRadius: 18,
                    offset: const Offset(0, 10),
                    color: Colors.black.withOpacity(0.06),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.hourglass_top_rounded,
                    size: 48,
                    color: Color(0xFF7C5CFA),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'حسابك كمضيف قيد المراجعة من قبل الإدارة. سيتم تفعيل منصة المضيفين فور اعتماد حسابك.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.7,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0B2A4A),
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'للتواصل مع الدعم: 0599039704',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.7,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
