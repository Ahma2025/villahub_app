import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'checkout_screen.dart';

class DayPrice {
  final String dayAr;
  final double morning;
  final double evening;
  final double fullDay;

  const DayPrice({
    required this.dayAr,
    required this.morning,
    required this.evening,
    required this.fullDay,
  });
}

class VillaSpecialPricePeriod {
  final String title;
  final DateTime startDate;
  final DateTime endDate;

  // ملاحظة: هاي "زيادة" على السعر الأساسي (مش سعر بديل)
  final double morningAdd;
  final double eveningAdd;
  final double fullDayAdd;

  final bool isActive;

  const VillaSpecialPricePeriod({
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.morningAdd,
    required this.eveningAdd,
    required this.fullDayAdd,
    required this.isActive,
  });
}

class VillaDiscountPeriod {
  final String title;
  final DateTime startDate;
  final DateTime endDate;

  // نسبة خصم (0 - 100)
  final double percent;

  // أقل عدد ليالي لتطبيق الخصم
  final int minimumNights;

  final bool isActive;

  const VillaDiscountPeriod({
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.percent,
    required this.minimumNights,
    required this.isActive,
  });
}

class VillaMediaItem {
  final String url;
  final String mediaType; // 'image' | 'video'
  final bool isCover;
  final int sortOrder;

  const VillaMediaItem({
    required this.url,
    required this.mediaType,
    required this.isCover,
    required this.sortOrder,
  });

  bool get isImage => mediaType == 'image';
  bool get isVideo => mediaType == 'video';
}

class VillaDetailsArgs {
  // مهم: هذا اللي بنجيب عليه الأسعار والزيادات والخصومات من الداتا بيس
  // إذا ضل null رح نستخدم اللي جاي بالـ args (fallback)
  final String? villaId;

  final String name;
  final String location;
  final String? locationDetails;
  final String? googleMapsUrl;

  // معلومات التواصل
  final String? contactPhone;
  final String? facebookUrl;
  final String? instagramUrl;

  final int guests;
  final double rating;
  final int reviews;

  // Cover fallback (لو ما في ميديا)
  final String imageUrl;

  final String description;

  // المرافق
  final List<String> amenities;

  // الميديا كاملة (صور + فيديو)
  final List<VillaMediaItem> media;

  // الأسعار الأسبوعية الأساسية
  final List<DayPrice> prices;

  // فترات زيادة السعر (Special Prices) كزيادات
  final List<VillaSpecialPricePeriod> specialPrices;

  // فترات الخصم
  final List<VillaDiscountPeriod> discounts;

  const VillaDetailsArgs({
    this.villaId,
    required this.name,
    required this.location,
    this.locationDetails,
    this.googleMapsUrl,
    this.contactPhone,
    this.facebookUrl,
    this.instagramUrl,
    required this.guests,
    required this.rating,
    required this.reviews,
    required this.imageUrl,
    required this.description,
    this.amenities = const [],
    this.media = const [],
    required this.prices,
    this.specialPrices = const [],
    this.discounts = const [],
  });
}

class VillaDetailsScreen extends StatefulWidget {
  final VillaDetailsArgs villa;

  const VillaDetailsScreen({super.key, required this.villa});

  @override
  State<VillaDetailsScreen> createState() => _VillaDetailsScreenState();
}

class _VillaDetailsScreenState extends State<VillaDetailsScreen> {
  // ====== Supabase ======
  final SupabaseClient _sb = Supabase.instance.client;

  // ====== Pricing (from DB, fallback to args) ======
  List<DayPrice> _prices = const [];
  List<VillaSpecialPricePeriod> _specialPrices = const [];
  List<VillaDiscountPeriod> _discounts = const [];

  bool _pricingLoading = false;

  // ====== Booking State (UI MVP) ======
  bool _oneDay = true; // true = يوم واحد, false = عدة أيام
  bool _showMonth = false; // false = أسبوع, true = شهر كامل

  // Availability list
  final List<_AvailDay> _days = [];

  // Selected dates (single or multiple depending on _oneDay)
  final Set<DateTime> _selectedDates = {};

  // Period selection
  String? _period; // 'morning' | 'evening' | 'full'
  double _total = 0;

  // Anchor that drives week/month navigation (date-only)
  late DateTime _anchor;

  // Per-day period (للـ multi-day)
  final Map<DateTime, String> _periodByDate = {};

  // ===== Availability from DB (Unified View) =====
  bool _availabilityLoading = false;
  String _lastAvailabilityKey = '';

  // booked/blocked: coming from DB view
  final Map<DateTime, Set<_Slot>> _booked = {};
  final Map<DateTime, Set<_Slot>> _blocked = {};

  // ====== Media (Slider + Video) ======
  late final List<VillaMediaItem> _sortedMedia;
  late final List<VillaMediaItem> _images;
  VillaMediaItem? _video;

  final PageController _mediaPage = PageController();
  Timer? _autoSlideTimer;
  int _mediaIndex = 0;

  VideoPlayerController? _videoCtrl;
  Future<void>? _videoInit;

  @override
  void initState() {
    super.initState();

    final today = _dateOnly(DateTime.now());
    _anchor = today;

    _rebuildDays();

    // Media setup
    _sortedMedia = List<VillaMediaItem>.from(widget.villa.media)
      ..sort((a, b) {
        if (a.isCover != b.isCover) return a.isCover ? -1 : 1;
        return a.sortOrder.compareTo(b.sortOrder);
      });

    _images = _sortedMedia.where((m) => m.isImage).toList();

    // fallback image لو ما في صور
    if (_images.isEmpty && widget.villa.imageUrl.trim().isNotEmpty) {
      _images.add(
        VillaMediaItem(
          url: widget.villa.imageUrl,
          mediaType: 'image',
          isCover: true,
          sortOrder: 0,
        ),
      );
    }

    _video = _sortedMedia.firstWhere(
      (m) => m.isVideo,
      orElse: () => const VillaMediaItem(
        url: '',
        mediaType: 'video',
        isCover: false,
        sortOrder: 0,
      ),
    );
    if (_video != null && (_video!.url.trim().isEmpty)) _video = null;

    _startAutoSlide();

    if (_video != null) {
      _videoCtrl = VideoPlayerController.networkUrl(Uri.parse(_video!.url));
      _videoInit = _videoCtrl!.initialize().then((_) {
        if (mounted) setState(() {});
      });
      _videoCtrl!.setLooping(true);
    }

    // Pricing init (fallback first)
    _prices = List<DayPrice>.from(widget.villa.prices);
    _specialPrices =
        List<VillaSpecialPricePeriod>.from(widget.villa.specialPrices);
    _discounts = List<VillaDiscountPeriod>.from(widget.villa.discounts);

    // Load pricing from DB if villaId provided
    _loadPricingFromDb();

    // Load availability from DB for current view
    _loadAvailabilityForCurrentView();
  }

  @override
  void dispose() {
    _autoSlideTimer?.cancel();
    _mediaPage.dispose();
    _videoCtrl?.dispose();
    super.dispose();
  }

  Future<void> _loadPricingFromDb() async {
    final id = (widget.villa.villaId ?? '').trim();
    if (id.isEmpty) {
      // ما في villaId، خليك على اللي جاي من الـ args
      return;
    }

    if (_pricingLoading) return;

    setState(() => _pricingLoading = true);

    try {
      // 1) Base prices
      final pricesRes = await _sb
          .from('villa_prices')
          .select('day_name, morning, evening, full_day')
          .eq('villa_id', id);

      final List<DayPrice> loadedPrices = [];
      if (pricesRes is List) {
        for (final r in pricesRes) {
          if (r is Map) {
            loadedPrices.add(
              DayPrice(
                dayAr: (r['day_name'] ?? '').toString(),
                morning: _toDouble(r['morning']),
                evening: _toDouble(r['evening']),
                fullDay: _toDouble(r['full_day']),
              ),
            );
          }
        }
      }

      // 2) Special prices (as ADDITIONS)
      final specialRes = await _sb
          .from('villa_special_prices')
          .select(
              'title, start_date, end_date, morning, evening, full_day, is_active')
          .eq('villa_id', id);

      final List<VillaSpecialPricePeriod> loadedSpecials = [];
      if (specialRes is List) {
        for (final r in specialRes) {
          if (r is Map) {
            loadedSpecials.add(
              VillaSpecialPricePeriod(
                title: (r['title'] ?? '').toString(),
                startDate: _parseDate(r['start_date']),
                endDate: _parseDate(r['end_date']),
                morningAdd: _toDouble(r['morning']),
                eveningAdd: _toDouble(r['evening']),
                fullDayAdd: _toDouble(r['full_day']),
                isActive: _toBool(r['is_active'], fallback: true),
              ),
            );
          }
        }
      }

      // 3) Discounts
      final discountsRes = await _sb
          .from('villa_discounts')
          .select(
              'title, start_date, end_date, percent, minimum_nights, is_active')
          .eq('villa_id', id);

      final List<VillaDiscountPeriod> loadedDiscounts = [];
      if (discountsRes is List) {
        for (final r in discountsRes) {
          if (r is Map) {
            loadedDiscounts.add(
              VillaDiscountPeriod(
                title: (r['title'] ?? '').toString(),
                startDate: _parseDate(r['start_date']),
                endDate: _parseDate(r['end_date']),
                percent: _toDouble(r['percent']),
                minimumNights: _toInt(r['minimum_nights']),
                isActive: _toBool(r['is_active'], fallback: true),
              ),
            );
          }
        }
      }

      if (!mounted) return;

      setState(() {
        // إذا ما رجع أسعار من DB خلي fallback اللي جاي من args
        if (loadedPrices.isNotEmpty) _prices = loadedPrices;
        _specialPrices = loadedSpecials;
        _discounts = loadedDiscounts;

        _recalcTotal();
      });
    } catch (_) {
      if (!mounted) return;
      // إذا صار أي اشي، خلي fallback زي ما هو
    } finally {
      if (mounted) {
        setState(() => _pricingLoading = false);
      }
    }
  }

  void _loadAvailabilityForCurrentView() {
    final id = (widget.villa.villaId ?? '').trim();
    if (id.isEmpty) return;
    if (_days.isEmpty) return;

    final start = _dateOnly(_days.first.date);
    final end = _dateOnly(_days.last.date);

    final key = '${_fmtDate(start)}|${_fmtDate(end)}|$id';
    if (_lastAvailabilityKey == key) return;
    _lastAvailabilityKey = key;

    _loadAvailabilityFromDb(rangeStart: start, rangeEnd: end);
  }

  bool _looksLikeCancelledStatus(String s) {
    final x = s.trim().toLowerCase();
    if (x.isEmpty) return false;
    return x.contains('cancel') ||
        x.contains('canceled') ||
        x.contains('cancelled') ||
        x.contains('رفض') ||
        x.contains('rejected');
  }

  bool _looksLikeActiveHoldStatus(String s) {
    final x = s.trim().toLowerCase();
    if (x.isEmpty) return true;
    if (x.contains('expired') || x.contains('انته') || x.contains('منتهي')) {
      return false;
    }
    if (_looksLikeCancelledStatus(x)) return false;
    return true;
  }

  String _normPeriod(dynamic v) {
    final s = (v ?? '').toString().trim().toLowerCase();
    if (s.isEmpty) return 'full';

    if (s == 'morning' || s == 'صباحية' || s == 'am') return 'morning';
    if (s == 'evening' || s == 'مسائية' || s == 'pm') return 'evening';
    if (s == 'full' ||
        s == 'full_day' ||
        s == 'day' ||
        s == 'اليوم كامل' ||
        s == '24h') return 'full';

    // حماية من أي قيمة غريبة مثل mixed
    return 'full';
  }

  DateTime? _tryParseDateOrNull(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return _dateOnly(v);
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final dt = DateTime.tryParse(s);
    if (dt == null) return null;
    return DateTime(dt.year, dt.month, dt.day);
  }

  void _addSlotsToMap(
      Map<DateTime, Set<_Slot>> map, DateTime day, String period) {
    final d = _dateOnly(day);
    map.putIfAbsent(d, () => <_Slot>{});

    if (period == 'morning') {
      map[d]!.add(_Slot.morning);
      return;
    }
    if (period == 'evening') {
      map[d]!.add(_Slot.evening);
      return;
    }

    map[d]!.add(_Slot.full);
  }

  Future<void> _loadAvailabilityFromDb({
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) async {
    final id = (widget.villa.villaId ?? '').trim();
    if (id.isEmpty) return;

    if (_availabilityLoading) return;

    setState(() => _availabilityLoading = true);

    try {
      _booked.clear();
      _blocked.clear();

      final rs = _dateOnly(rangeStart);
      final re = _dateOnly(rangeEnd);

      final res = await _sb.rpc(
        'get_villa_busy_slots',
        params: {
          'p_villa_id': id,
          'p_from': _fmtDate(rs),
          'p_to': _fmtDate(re),
        },
      );

      if (res is List) {
        for (final r in res) {
          if (r is! Map) continue;

          final day = _tryParseDateOrNull(r['day']);
          if (day == null) continue;
          if (!_dateInRange(day, rs, re)) continue;

          final period = _normPeriod(r['period']);
          final source = (r['source'] ?? '').toString().trim().toLowerCase();

          // booking + hold = محجوز (أحمر)
          // block = مغلق (برتقالي/مغلق)
          final isBlock = source.contains('block');

          if (isBlock) {
            _addSlotsToMap(_blocked, day, period);
          } else {
            _addSlotsToMap(_booked, day, period);
          }
        }
      }

      if (!mounted) return;

      setState(() {
        if (_oneDay) {
          if (_selectedDates.isNotEmpty && _period != null) {
            final d = _selectedDates.first;
            if (!_isAvailablePeriodForDay(d, _period!)) {
              _period = null;
            }
          }
        } else {
          for (final d in _selectedDates) {
            final p = _periodByDate[_dateOnly(d)] ?? 'full';
            if (!_isAvailablePeriodForDay(d, p)) {
              // خلّيه زي ما هو، رح يبين غير متاح بالمُلخّص
            }
          }
        }

        _recalcTotal();
      });
    } catch (_) {
      if (!mounted) return;
    } finally {
      if (mounted) {
        setState(() => _availabilityLoading = false);
      }
    }
  }

  double _toDouble(dynamic v) {
    if (v == null) return 0.0;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is num) return v.toDouble();
    final s = v.toString().trim();
    if (s.isEmpty) return 0.0;
    return double.tryParse(s) ?? 0.0;
  }

  int _toInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is num) return v.toInt();
    final s = v.toString().trim();
    if (s.isEmpty) return 0;
    return int.tryParse(s) ?? 0;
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

  void _startAutoSlide() {
    _autoSlideTimer?.cancel();
    if (_images.length <= 1) return;

    _autoSlideTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      if (!_mediaPage.hasClients) return;

      final next = (_mediaIndex + 1) % _images.length;
      _mediaIndex = next;

      _mediaPage.animateToPage(
        next,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeInOut,
      );
    });
  }

  void _openGallery(int initialIndex) {
    final maxIndex = (_images.isEmpty) ? 0 : (_images.length - 1);
    final safeIndex = initialIndex.clamp(0, maxIndex).toInt();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _GalleryScreen(
          images: _images.map((e) => e.url).toList(),
          initialIndex: safeIndex,
        ),
      ),
    );
  }

  void _openVideoFullScreen() {
    final url = (_video?.url ?? '').trim();
    if (url.isEmpty) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _FullScreenVideoScreen(videoUrl: url),
      ),
    );
  }

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  DateTime _startOfWeekSunday(DateTime d) {
    final date = _dateOnly(d);
    final offset = date.weekday % 7;
    return date.subtract(Duration(days: offset));
  }

  bool _isPast(DateTime d) {
    final today = _dateOnly(DateTime.now());
    return _dateOnly(d).isBefore(today);
  }

  Set<_Slot> _slotsFor(Map<DateTime, Set<_Slot>> map, DateTime d) {
    final key = _dateOnly(d);
    return map[key] ?? <_Slot>{};
  }

  bool _isBookedSlot(DateTime d, _Slot slot) {
    final s = _slotsFor(_booked, d);
    if (s.contains(_Slot.full)) return true;
    return s.contains(slot);
  }

  bool _isBlockedSlot(DateTime d, _Slot slot) {
    final s = _slotsFor(_blocked, d);
    if (s.contains(_Slot.full)) return true;
    return s.contains(slot);
  }

  bool _isAvailableSlot(DateTime d, _Slot slot) {
    if (_isPast(d)) return false;
    if (_isBookedSlot(d, slot)) return false;
    if (_isBlockedSlot(d, slot)) return false;
    return true;
  }

  bool _isSelectableDay(DateTime d) {
    if (_isPast(d)) return false;

    final anyHalf = _isAvailableSlot(d, _Slot.morning) ||
        _isAvailableSlot(d, _Slot.evening);

    final fullOk = _isAvailableSlot(d, _Slot.full) &&
        _isAvailableSlot(d, _Slot.morning) &&
        _isAvailableSlot(d, _Slot.evening);

    return anyHalf || fullOk;
  }

  _DayStatus _dayStatus(DateTime d) {
    if (_isPast(d)) return _DayStatus.past;

    final b = _slotsFor(_booked, d);
    final x = _slotsFor(_blocked, d);

    final bookedFull = b.contains(_Slot.full) ||
        (b.contains(_Slot.morning) && b.contains(_Slot.evening));
    if (bookedFull) return _DayStatus.bookedFull;

    final blockedFull = x.contains(_Slot.full) ||
        (x.contains(_Slot.morning) && x.contains(_Slot.evening));
    if (blockedFull) return _DayStatus.blockedFull;

    final bookedPartial = b.isNotEmpty;
    final blockedPartial = x.isNotEmpty;

    if (bookedPartial || blockedPartial) return _DayStatus.partial;

    return _DayStatus.available;
  }

  void _rebuildDays() {
    _days.clear();

    if (_showMonth) {
      final first = DateTime(_anchor.year, _anchor.month, 1);
      final daysInMonth = DateTime(_anchor.year, _anchor.month + 1, 0).day;

      for (int i = 0; i < daysInMonth; i++) {
        final d = first.add(Duration(days: i));
        _days.add(_AvailDay(date: d));
      }
    } else {
      final start = _startOfWeekSunday(_anchor);
      for (int i = 0; i < 7; i++) {
        final d = start.add(Duration(days: i));
        _days.add(_AvailDay(date: d));
      }
    }

    _recalcTotal();
    _loadAvailabilityForCurrentView();
  }

  void _goNext() {
    setState(() {
      if (_showMonth) {
        _anchor = DateTime(_anchor.year, _anchor.month + 1, 1);
      } else {
        _anchor = _anchor.add(const Duration(days: 7));
      }
      _rebuildDays();
    });
  }

  void _goPrev() {
    setState(() {
      if (_showMonth) {
        _anchor = DateTime(_anchor.year, _anchor.month - 1, 1);
      } else {
        _anchor = _anchor.subtract(const Duration(days: 7));
      }
      _rebuildDays();
    });
  }

  void _toggleShowMore() {
    setState(() {
      _showMonth = !_showMonth;

      if (_showMonth) {
        _anchor = DateTime(_anchor.year, _anchor.month, 1);
      } else {
        _anchor = _startOfWeekSunday(_anchor);
      }

      _rebuildDays();
    });
  }

  String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  // ===================== Pricing =====================

  String _arabicDayName(DateTime d) {
    switch (d.weekday) {
      case DateTime.sunday:
        return 'الأحد';
      case DateTime.monday:
        return 'الإثنين';
      case DateTime.tuesday:
        return 'الثلاثاء';
      case DateTime.wednesday:
        return 'الأربعاء';
      case DateTime.thursday:
        return 'الخميس';
      case DateTime.friday:
        return 'الجمعة';
      case DateTime.saturday:
        return 'السبت';
      default:
        return 'الأحد';
    }
  }

  String _normDay(String s) {
    return s
        .trim()
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا');
  }

  DayPrice? _dayPriceFor(DateTime day) {
    if (_prices.isEmpty) return null;

    final wanted = _normDay(_arabicDayName(day));
    for (final p in _prices) {
      if (_normDay(p.dayAr) == wanted) return p;
    }
    return _prices.first;
  }

  bool _dateInRange(DateTime day, DateTime start, DateTime end) {
    final d = _dateOnly(day);
    final s = _dateOnly(start);
    final e = _dateOnly(end);
    return (d.isAtSameMomentAs(s) || d.isAfter(s)) &&
        (d.isAtSameMomentAs(e) || d.isBefore(e));
  }

  double _basePriceForDayPeriod(DateTime day, String period) {
    final p = _dayPriceFor(day);
    if (p == null) return 0;

    if (period == 'morning') return p.morning;
    if (period == 'evening') return p.evening;
    if (period == 'full') return p.fullDay;
    return 0;
  }

  double _specialAddForDayPeriod(DateTime day, String period) {
    if (_specialPrices.isEmpty) return 0;

    double add = 0;

    for (final sp in _specialPrices) {
      if (!sp.isActive) continue;
      if (!_dateInRange(day, sp.startDate, sp.endDate)) continue;

      if (period == 'morning') add += sp.morningAdd;
      if (period == 'evening') add += sp.eveningAdd;
      if (period == 'full') add += sp.fullDayAdd;
    }

    return add;
  }

  int _selectedNightsCount() {
    if (_selectedDates.isEmpty) return 0;
    return _oneDay ? 1 : _selectedDates.length;
  }

  double _bestDiscountPercentForDay(DateTime day) {
    if (_discounts.isEmpty) return 0;

    final nights =
        _selectedDates.isEmpty ? 0 : (_oneDay ? 1 : _selectedDates.length);

    double best = 0;

    for (final d in _discounts) {
      if (!d.isActive) continue;
      if (nights < d.minimumNights) continue;
      if (!_dateInRange(day, d.startDate, d.endDate)) continue;

      if (d.percent > best) best = d.percent;
    }

    if (best < 0) return 0;
    if (best > 100) return 100;
    return best;
  }

  double _finalPriceForDayPeriod(DateTime day, String period) {
    final base = _basePriceForDayPeriod(day, period);
    final add = _specialAddForDayPeriod(day, period);
    final beforeDiscount = base + add;

    final disc = _bestDiscountPercentForDay(day);
    if (disc <= 0) return beforeDiscount;

    final after = beforeDiscount * (1 - (disc / 100.0));
    return after;
  }

  String _periodLabel(String period) {
    if (period == 'morning') return 'صباحية';
    if (period == 'evening') return 'مسائية';
    return 'اليوم كامل (24 ساعة)';
  }

  _Slot _slotFromPeriod(String period) {
    if (period == 'morning') return _Slot.morning;
    if (period == 'evening') return _Slot.evening;
    return _Slot.full;
  }

  double _calcTotalNow() {
    if (_selectedDates.isEmpty) return 0;

    if (_oneDay) {
      if (_period == null) return 0;

      final d = _selectedDates.first;

      if (!_isAvailablePeriodForDay(d, _period!)) return 0;

      return _finalPriceForDayPeriod(d, _period!);
    }

    double sum = 0;
    for (final d in _selectedDates) {
      final p = _periodByDate[_dateOnly(d)] ?? 'full';
      if (_isAvailablePeriodForDay(d, p)) {
        sum += _finalPriceForDayPeriod(d, p);
      }
    }
    return sum;
  }

  void _recalcTotal() {
    _total = _calcTotalNow();
  }

  bool _isAvailablePeriodForDay(DateTime day, String period) {
    final d = _dateOnly(day);

    if (_isPast(d)) return false;

    if (period == 'morning') return _isAvailableSlot(d, _Slot.morning);
    if (period == 'evening') return _isAvailableSlot(d, _Slot.evening);

    return _isAvailableSlot(d, _Slot.full) &&
        _isAvailableSlot(d, _Slot.morning) &&
        _isAvailableSlot(d, _Slot.evening);
  }

  void _selectDayByDate(DateTime date) {
    final d = _dateOnly(date);
    if (!_isSelectableDay(d)) return;

    setState(() {
      if (_oneDay) {
        _selectedDates
          ..clear()
          ..add(d);

        if (_period != null && !_isAvailablePeriodForDay(d, _period!)) {
          _period = null;
        }
      } else {
        if (_selectedDates.contains(d)) {
          _selectedDates.remove(d);
          _periodByDate.remove(d);
        } else {
          _selectedDates.add(d);

          final def = _period ?? 'full';
          _periodByDate[d] = def;

          if (!_isAvailablePeriodForDay(d, _periodByDate[d]!)) {
            if (_isAvailablePeriodForDay(d, 'full')) {
              _periodByDate[d] = 'full';
            } else if (_isAvailablePeriodForDay(d, 'morning')) {
              _periodByDate[d] = 'morning';
            } else if (_isAvailablePeriodForDay(d, 'evening')) {
              _periodByDate[d] = 'evening';
            }
          }
        }
      }

      _recalcTotal();
    });
  }

  void _selectPeriod(String v) {
    setState(() {
      _period = v;

      if (_oneDay) {
        if (_selectedDates.isNotEmpty) {
          final d = _selectedDates.first;
          if (!_isAvailablePeriodForDay(d, v)) {
            _period = null;
          }
        }
      } else {
        for (final d in _selectedDates) {
          if (_isAvailablePeriodForDay(d, v)) {
            _periodByDate[_dateOnly(d)] = v;
          }
        }
      }

      _recalcTotal();
    });
  }

  void _openPeriodPickerForDay(DateTime day) {
    final d = _dateOnly(day);
    if (!_selectedDates.contains(d)) return;
    if (_oneDay) return;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) {
        final current = _periodByDate[d] ?? 'full';

        Widget option(String period, String title) {
          final enabled = _isAvailablePeriodForDay(d, period);
          final selected = current == period;

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _periodBtn(
              enabled: enabled,
              selected: selected,
              title: title,
              onTap: () {
                setState(() {
                  _periodByDate[d] = period;
                  _recalcTotal();
                });
                Navigator.pop(context);
              },
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تحديد فترة لليوم: ${_fmtDate(d)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0B2A4A),
                  ),
                ),
                const SizedBox(height: 12),
                option(
                  'morning',
                  'صباحية 8ص-5م (${_money(_finalPriceForDayPeriod(d, 'morning'))})',
                ),
                option(
                  'evening',
                  'مسائية 6م-8ص (${_money(_finalPriceForDayPeriod(d, 'evening'))})',
                ),
                option(
                  'full',
                  'اليوم كامل (24 ساعة) (${_money(_finalPriceForDayPeriod(d, 'full'))})',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Color get _primary => const Color(0xFF6D4CF6);

  void _copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'تم نسخ الرابط',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _copyValueToClipboard(String text, {String message = 'تم النسخ'}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final villa = widget.villa;
    final isWide = MediaQuery.of(context).size.width >= 980;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8F9FB),
        body: SafeArea(
          child: ListView(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: const Text(
                        'رجوع',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const Spacer(),
                    const Text(
                      'VILLAHUB',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0B2A4A),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: _leftBookingPanel()),
                          const SizedBox(width: 18),
                          Expanded(flex: 7, child: _rightInfoPanel(villa)),
                        ],
                      )
                    : Column(
                        children: [
                          _rightInfoPanel(villa),
                          const SizedBox(height: 18),
                          _leftBookingPanel(),
                        ],
                      ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  // ================= LEFT =================
  Widget _leftBookingPanel() {
    return Column(
      children: [
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'احجز مناسبتك',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _segBtn(
                      title: 'يوم واحد',
                      active: _oneDay,
                      onTap: () {
                        setState(() {
                          _oneDay = true;

                          if (_selectedDates.length > 1) {
                            final first = _selectedDates.first;
                            _selectedDates
                              ..clear()
                              ..add(first);
                          }

                          _periodByDate.clear();
                          _recalcTotal();
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _segBtn(
                      title: 'عدة أيام',
                      active: !_oneDay,
                      onTap: () {
                        setState(() {
                          _oneDay = false;

                          _period ??= 'full';

                          for (final d in _selectedDates) {
                            _periodByDate[_dateOnly(d)] ??= 'full';
                          }

                          _recalcTotal();
                        });
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'اختر التاريخ',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 8),
              if (_availabilityLoading)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              Row(
                children: [
                  Expanded(child: _outlineSmall('السابق', onTap: _goPrev)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _outlineSmall(
                      _showMonth ? 'إخفاء' : 'إظهار المزيد',
                      onTap: _toggleShowMore,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: _outlineSmall('التالي', onTap: _goNext)),
                ],
              ),
              const SizedBox(height: 12),
              Column(
                children: List.generate(_days.length, (i) {
                  final d = _dateOnly(_days[i].date);

                  final selectable = _isSelectableDay(d);
                  final selected = _selectedDates.contains(d);
                  final st = _dayStatus(d);

                  String status;
                  if (st == _DayStatus.past) {
                    status = 'مغلق';
                  } else if (st == _DayStatus.bookedFull) {
                    status = 'محجوز';
                  } else if (st == _DayStatus.blockedFull) {
                    status = 'مغلق';
                  } else if (st == _DayStatus.partial) {
                    status = 'جزئي';
                  } else {
                    status = 'متاح';
                  }

                  final chosenPeriod = (!_oneDay && selected)
                      ? (_periodByDate[d] ?? 'full')
                      : '';

                  final periodText = (!_oneDay && selected)
                      ? ' - ${_periodLabel(chosenPeriod)}'
                      : '';

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _availRow(
                      text:
                          '${_arabicDayName(d)} - ${_fmtDate(d)} - $status$periodText',
                      available: selectable,
                      selected: selected,
                      onTap: () => _selectDayByDate(d),
                      locked: !selectable,
                      trailing: (!_oneDay && selected)
                          ? TextButton(
                              onPressed: () => _openPeriodPickerForDay(d),
                              child: const Text(
                                'تحديد الفترة',
                                style: TextStyle(fontWeight: FontWeight.w900),
                              ),
                            )
                          : null,
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'اختر الفترة',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _selectedDates.isEmpty
                    ? 'اختر تاريخ أولاً.'
                    : _oneDay
                        ? 'اختر فترة.'
                        : 'اختياري: طبق نفس الفترة على كل الأيام المختارة (واللي ما بتنفع له ما بتتغيّر).',
                style: const TextStyle(
                    color: Color(0xFF6B7280), fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _periodBtn(
                enabled: _selectedDates.isNotEmpty &&
                    (_oneDay
                        ? _isAvailablePeriodForDay(
                            _selectedDates.first, 'morning')
                        : _selectedDates.any(
                            (d) => _isAvailablePeriodForDay(d, 'morning'),
                          )),
                selected: _period == 'morning',
                title: _oneDay && _selectedDates.isNotEmpty
                    ? _periodTitleForOneDay('morning')
                    : 'صباحية 8ص-5م (${_money(_finalPriceForDayPeriod(_selectedDates.isEmpty ? DateTime.now() : _selectedDates.first, 'morning'))})',
                onTap: () => _selectPeriod('morning'),
              ),
              const SizedBox(height: 10),
              _periodBtn(
                enabled: _selectedDates.isNotEmpty &&
                    (_oneDay
                        ? _isAvailablePeriodForDay(
                            _selectedDates.first, 'evening')
                        : _selectedDates.any(
                            (d) => _isAvailablePeriodForDay(d, 'evening'),
                          )),
                selected: _period == 'evening',
                title: _oneDay && _selectedDates.isNotEmpty
                    ? _periodTitleForOneDay('evening')
                    : 'مسائية 6م-8ص (${_money(_finalPriceForDayPeriod(_selectedDates.isEmpty ? DateTime.now() : _selectedDates.first, 'evening'))})',
                onTap: () => _selectPeriod('evening'),
              ),
              const SizedBox(height: 10),
              _periodBtn(
                enabled: _selectedDates.isNotEmpty &&
                    (_oneDay
                        ? _isAvailablePeriodForDay(_selectedDates.first, 'full')
                        : _selectedDates.any(
                            (d) => _isAvailablePeriodForDay(d, 'full'),
                          )),
                selected: _period == 'full',
                title: _oneDay && _selectedDates.isNotEmpty
                    ? _periodTitleForOneDay('full')
                    : 'اليوم كامل (24 ساعة) (${_money(_finalPriceForDayPeriod(_selectedDates.isEmpty ? DateTime.now() : _selectedDates.first, 'full'))})',
                onTap: () => _selectPeriod('full'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'ملخص الحجز',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 10),
              _summaryLine(
                'التاريخ:',
                _selectedDates.isEmpty
                    ? '-'
                    : _oneDay
                        ? _fmtDate(_selectedDates.first)
                        : '${_selectedDates.length} أيام',
              ),
              if (!_oneDay && _selectedDates.isNotEmpty) ...[
                const SizedBox(height: 8),
                _summaryMultiDays(),
              ],
              const SizedBox(height: 8),
              _summaryLine(
                'الفترة:',
                _selectedDates.isEmpty
                    ? '-'
                    : _oneDay
                        ? (_period == null ? '-' : _periodLabel(_period!))
                        : _multiDaysPeriodSummary(),
              ),
              const SizedBox(height: 10),
              _summaryLine(
                'الإجمالي:',
                _selectedDates.isEmpty ? '-' : '${_money(_calcTotalNow())}',
                valueColor: const Color(0xFF16A34A),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  onPressed: _canCheckout()
                      ? () {
                          final vid = (widget.villa.villaId ?? '').trim();
                          if (vid.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('villaId مفقود')),
                            );
                            return;
                          }

                          final sorted = _selectedDates.toList()
                            ..sort((a, b) => a.compareTo(b));

                          final datesText = _oneDay
                              ? _fmtDate(sorted.first)
                              : '${_fmtDate(sorted.first)} إلى ${_fmtDate(sorted.last)} (${sorted.length} أيام)';

                          final periodLabel = _oneDay
                              ? _periodLabel(_period!)
                              : _multiDaysPeriodSummary();

                          final periodByDate = <String, String>{};
                          for (final d in sorted) {
                            periodByDate[_fmtDate(d)] = _oneDay
                                ? (_period ?? 'full')
                                : (_periodByDate[_dateOnly(d)] ?? 'full');
                          }

                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => CheckoutScreen(
                                args: CheckoutArgs(
                                  villaId: vid,
                                  villaName: widget.villa.name,
                                  location: widget.villa.location,
                                  imageUrl: widget.villa.imageUrl,
                                  date: datesText,
                                  periodLabel: periodLabel,
                                  basePrice: _calcTotalNow(),
                                  periodByDate: periodByDate,
                                  bookingDates:
                                      sorted.map((d) => _fmtDate(d)).toList(),
                                ),
                              ),
                            ),
                          );
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _primary,
                    disabledBackgroundColor: const Color(0xFFBFC4CA),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'إتمام الحجز',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool _canCheckout() {
    if (_selectedDates.isEmpty) return false;

    if (_oneDay) {
      if (_period == null) return false;
      if (!_isAvailablePeriodForDay(_selectedDates.first, _period!)) {
        return false;
      }
      return true;
    }

    for (final d in _selectedDates) {
      final p = _periodByDate[_dateOnly(d)] ?? 'full';
      if (!_isAvailablePeriodForDay(d, p)) return false;
    }
    return true;
  }

  String _periodTitleForOneDay(String period) {
    final d = _selectedDates.first;
    final enabled = _isAvailablePeriodForDay(d, period);

    final add = _specialAddForDayPeriod(d, period);
    final disc = _bestDiscountPercentForDay(d);
    final finalPrice = _finalPriceForDayPeriod(d, period);

    String timeLabel = period == 'morning'
        ? 'صباحية 8ص-5م'
        : period == 'evening'
            ? 'مسائية 6م-8ص'
            : 'اليوم كامل (24 ساعة)';

    if (!enabled) {
      final slot = _slotFromPeriod(period);
      final booked = _isBookedSlot(d, slot) ||
          (period == 'full' &&
              (_isBookedSlot(d, _Slot.morning) ||
                  _isBookedSlot(d, _Slot.evening)));
      final label = booked ? 'محجوز' : 'مغلق';
      return '$label - $timeLabel (${_money(finalPrice)})';
    }

    final hasAdd = add != 0;
    final hasDisc = disc > 0;

    String extras = '';
    if (hasAdd) extras += ' +زيادة ${_money(add)}';
    if (hasDisc) extras += ' -خصم ${_money(disc)}%';

    if (extras.trim().isEmpty) {
      return 'متاح - $timeLabel (${_money(finalPrice)})';
    }

    return 'متاح - $timeLabel (${_money(finalPrice)}) [$extras]';
  }

  Widget _summaryMultiDays() {
    final list = _selectedDates.toList()..sort((a, b) => a.compareTo(b));

    final show = list.length <= 4 ? list : list.take(3).toList();
    final more = list.length - show.length;

    String lineFor(DateTime d) {
      final p = _periodByDate[_dateOnly(d)] ?? 'full';
      return '${_fmtDate(d)} - ${_periodLabel(p)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'الأيام المختارة:',
          style: TextStyle(
            color: Color(0xFF111827),
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        ...show.map((d) {
          final p = _periodByDate[_dateOnly(d)] ?? 'full';
          final ok = _isAvailablePeriodForDay(d, p);
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    lineFor(d),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: ok
                          ? const Color(0xFF111827)
                          : const Color(0xFFB91C1C),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _openPeriodPickerForDay(d),
                  child: const Text(
                    'تعديل',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
        if (more > 0)
          Text(
            'و $more أيام أخرى...',
            style: const TextStyle(
              color: Color(0xFF6B7280),
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }

  String _multiDaysPeriodSummary() {
    if (_selectedDates.isEmpty) return '-';

    final set = <String>{};
    for (final d in _selectedDates) {
      set.add(_periodByDate[_dateOnly(d)] ?? 'full');
    }

    if (set.length == 1) {
      return _periodLabel(set.first);
    }
    return 'متعدد الفترات';
  }

  // ================= RIGHT =================
  Widget _rightInfoPanel(VillaDetailsArgs v) {
    final locDetails = (v.locationDetails ?? '').trim();
    final mapsUrl = (v.googleMapsUrl ?? '').trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _mediaSlider(),
        const SizedBox(height: 14),
        Text(
          v.name,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w900,
            color: Color(0xFF0B2A4A),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              v.rating.toStringAsFixed(1),
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: Color(0xFFEA580C),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.star, size: 18, color: Color(0xFFF59E0B)),
            const SizedBox(width: 8),
            Text(
              '(${v.reviews} تقييم)',
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'حتى ${v.guests} ضيف',
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              v.location,
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontWeight: FontWeight.w800,
              ),
            ),
            if (locDetails.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  locDetails,
                  style: const TextStyle(
                      color: Color(0xFF6B7280), fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_video != null) ...[
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'الفيديو',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0B2A4A),
                  ),
                ),
                const SizedBox(height: 10),
                _videoPlayerCard(),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'الوصف',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                v.description.trim().isEmpty ? 'لا يوجد وصف.' : v.description,
                style: const TextStyle(
                  color: Color(0xFF111827),
                  fontWeight: FontWeight.w600,
                  height: 1.8,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_hasAnyContact(v)) ...[
          _contactCard(v),
          const SizedBox(height: 14),
        ],
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'الموقع',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on,
                      size: 18, color: Color(0xFF6D4CF6)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          v.location,
                          style: const TextStyle(
                            color: Color(0xFF111827),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (locDetails.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            locDetails,
                            style: const TextStyle(
                              color: Color(0xFF374151),
                              fontWeight: FontWeight.w700,
                              height: 1.6,
                            ),
                          ),
                        ],
                        if (mapsUrl.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  mapsUrl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF6B7280),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton.icon(
                                onPressed: () => _copyToClipboard(mapsUrl),
                                icon: const Icon(Icons.copy, size: 18),
                                label: const Text(
                                  'نسخ رابط الخرائط',
                                  style: TextStyle(fontWeight: FontWeight.w900),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'المرافق',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 10),
              _amenitiesGrid(v.amenities),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'الأسعار',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 10),
              if (_pricingLoading)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              _pricesTable(_prices),
              const SizedBox(height: 12),
              _pricingExtrasSection(),
            ],
          ),
        ),
      ],
    );
  }

  bool _hasAnyContact(VillaDetailsArgs v) {
    final phone = (v.contactPhone ?? '').trim();
    final fb = (v.facebookUrl ?? '').trim();
    final ig = (v.instagramUrl ?? '').trim();
    return phone.isNotEmpty || fb.isNotEmpty || ig.isNotEmpty;
  }

  Widget _contactCard(VillaDetailsArgs v) {
    final phone = (v.contactPhone ?? '').trim();
    final fb = (v.facebookUrl ?? '').trim();
    final ig = (v.instagramUrl ?? '').trim();

    Widget row({
      required IconData icon,
      required String title,
      required String value,
      required VoidCallback onCopy,
    }) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F3FF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE9D5FF)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: _primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF111827),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF374151),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            TextButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy, size: 18),
              label: const Text(
                'نسخ',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
      );
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'معلومات التواصل',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0B2A4A),
            ),
          ),
          const SizedBox(height: 10),
          if (phone.isNotEmpty)
            row(
              icon: Icons.call,
              title: 'رقم التواصل',
              value: phone,
              onCopy: () =>
                  _copyValueToClipboard(phone, message: 'تم نسخ الرقم'),
            ),
          if (fb.isNotEmpty)
            row(
              icon: Icons.facebook,
              title: 'فيسبوك',
              value: fb,
              onCopy: () =>
                  _copyValueToClipboard(fb, message: 'تم نسخ رابط فيسبوك'),
            ),
          if (ig.isNotEmpty)
            row(
              icon: Icons.camera_alt,
              title: 'انستجرام',
              value: ig,
              onCopy: () =>
                  _copyValueToClipboard(ig, message: 'تم نسخ رابط انستجرام'),
            ),
        ],
      ),
    );
  }

  Widget _mediaSlider() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 280,
        child: Stack(
          children: [
            PageView.builder(
              controller: _mediaPage,
              itemCount: _images.length,
              onPageChanged: (i) => setState(() => _mediaIndex = i),
              itemBuilder: (_, i) {
                final url = _images[i].url;
                return InkWell(
                  onTap: () => _openGallery(i),
                  child: Container(
                    color: Colors.black12,
                    child: Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        color: Colors.black12,
                        child: const Center(
                          child: Icon(Icons.image_not_supported),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (_images.length > 1)
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_images.length, (i) {
                    final active = i == _mediaIndex;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      height: 7,
                      width: active ? 18 : 7,
                      decoration: BoxDecoration(
                        color: active ? Colors.white : Colors.white70,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    );
                  }),
                ),
              ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.fullscreen, color: Colors.white, size: 16),
                    SizedBox(width: 6),
                    Text(
                      'عرض',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _videoPlayerCard() {
    if (_videoCtrl == null || _videoInit == null) {
      return Container(
        height: 200,
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: const Center(
          child: Text(
            'لا يوجد فيديو.',
            style: TextStyle(
                fontWeight: FontWeight.w800, color: Color(0xFF6B7280)),
          ),
        ),
      );
    }

    return FutureBuilder<void>(
      future: _videoInit,
      builder: (_, snap) {
        final ready = snap.connectionState == ConnectionState.done &&
            (_videoCtrl?.value.isInitialized ?? false);

        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 220,
            color: Colors.black,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (ready)
                  FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: _videoCtrl!.value.size.width,
                      height: _videoCtrl!.value.size.height,
                      child: VideoPlayer(_videoCtrl!),
                    ),
                  )
                else
                  const Center(
                    child: CircularProgressIndicator(),
                  ),
                Positioned.fill(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        if (!ready) return;
                        setState(() {
                          if (_videoCtrl!.value.isPlaying) {
                            _videoCtrl!.pause();
                          } else {
                            _videoCtrl!.play();
                          }
                        });
                      },
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.35),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            (_videoCtrl!.value.isPlaying)
                                ? Icons.pause
                                : Icons.play_arrow,
                            color: Colors.white,
                            size: 34,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 10,
                  left: 10,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        if (!ready) return;
                        _openVideoFullScreen();
                      },
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.35),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.fullscreen,
                                color: Colors.white, size: 16),
                            SizedBox(width: 6),
                            Text(
                              'ملء الشاشة',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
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
          ),
        );
      },
    );
  }

  Widget _amenitiesGrid(List<String> amenities) {
    final list =
        amenities.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

    if (list.isEmpty) {
      return const Text(
        'لا يوجد مرافق.',
        style: TextStyle(
          color: Color(0xFF6B7280),
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: list.map((t) {
        final icon = _amenityIcon(t);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F3FF),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0xFFE9D5FF)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: _primary),
              const SizedBox(width: 8),
              Text(
                t,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF111827),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  IconData _amenityIcon(String name) {
    final n = name.replaceAll('أ', 'ا').replaceAll('إ', 'ا').toLowerCase();

    if (n.contains('واي') || n.contains('wifi') || n.contains('انترنت')) {
      return Icons.wifi;
    }
    if (n.contains('مطبخ')) return Icons.kitchen;
    if (n.contains('مسبح') || n.contains('بركة')) return Icons.pool;
    if (n.contains('حديقة') || n.contains('جلسة') || n.contains('خارجي')) {
      return Icons.park;
    }
    if (n.contains('مدفاة') || n.contains('مدفأة') || n.contains('تدفئة')) {
      return Icons.fireplace;
    }
    if (n.contains('موقف') || n.contains('باركنج') || n.contains('سيارة')) {
      return Icons.local_parking;
    }
    if (n.contains('مكيف') || n.contains('تكييف')) return Icons.ac_unit;
    if (n.contains('تلفزيون') || n.contains('tv')) return Icons.tv;
    if (n.contains('كرسي') || n.contains('اعاقة') || n.contains('كراسي')) {
      return Icons.accessible;
    }
    return Icons.check_circle_outline;
  }

  Widget _pricingExtrasSection() {
    final today = _dateOnly(DateTime.now());

    final activeSpecials = _specialPrices
        .where((e) => e.isActive && _dateInRange(today, e.startDate, e.endDate))
        .toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));

    final activeDiscounts = _discounts
        .where((e) => e.isActive && _dateInRange(today, e.startDate, e.endDate))
        .toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));

    if (activeSpecials.isEmpty && activeDiscounts.isEmpty) {
      return const SizedBox.shrink();
    }

    Widget pill(String t, {Color? bg, Color? fg}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: bg ?? const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          t,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            color: fg ?? const Color(0xFF111827),
            fontSize: 12,
          ),
        ),
      );
    }

    Widget sectionTitle(String t) {
      return Text(
        t,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w900,
          color: Color(0xFF111827),
        ),
      );
    }

    String range(DateTime s, DateTime e) {
      final ss = _dateOnly(s);
      final ee = _dateOnly(e);
      if (ee.isBefore(ss)) {
        return '${_fmtDate(ee)} → ${_fmtDate(ss)}';
      }
      return '${_fmtDate(ss)} → ${_fmtDate(ee)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (activeSpecials.isNotEmpty) ...[
          sectionTitle('فترات زيادة السعر'),
          const SizedBox(height: 10),
          ...activeSpecials.map((sp) {
            final hasMorning = sp.morningAdd != 0;
            final hasEvening = sp.eveningAdd != 0;
            final hasFull = sp.fullDayAdd != 0;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F3FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE9D5FF)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sp.title.trim().isEmpty ? 'زيادة سعر' : sp.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0B2A4A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    range(sp.startDate, sp.endDate),
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (hasMorning)
                        pill('صباحية +${_money(sp.morningAdd)}',
                            bg: const Color(0xFFEDE9FE),
                            fg: const Color(0xFF4C1D95)),
                      if (hasEvening)
                        pill('مسائية +${_money(sp.eveningAdd)}',
                            bg: const Color(0xFFEDE9FE),
                            fg: const Color(0xFF4C1D95)),
                      if (hasFull)
                        pill('كامل +${_money(sp.fullDayAdd)}',
                            bg: const Color(0xFFEDE9FE),
                            fg: const Color(0xFF4C1D95)),
                      if (!hasMorning && !hasEvening && !hasFull)
                        pill('لا توجد زيادات محددة',
                            bg: const Color(0xFFEDE9FE),
                            fg: const Color(0xFF4C1D95)),
                    ],
                  ),
                ],
              ),
            );
          }).toList(),
          const SizedBox(height: 8),
        ],
        if (activeDiscounts.isNotEmpty) ...[
          sectionTitle('فترات الخصم'),
          const SizedBox(height: 10),
          ...activeDiscounts.map((d) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    d.title.trim().isEmpty ? 'خصم' : d.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0B2A4A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    range(d.startDate, d.endDate),
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      pill('خصم ${_money(d.percent)}%',
                          bg: const Color(0xFFDCFCE7),
                          fg: const Color(0xFF166534)),
                    ],
                  ),
                ],
              ),
            );
          }).toList(),
        ],
      ],
    );
  }

  // ================= Widgets Helpers =================
  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 16,
            offset: Offset(0, 10),
          )
        ],
      ),
      child: child,
    );
  }

  Widget _segBtn({
    required String title,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? _primary : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _primary, width: 1.2),
        ),
        child: Text(
          title,
          style: TextStyle(
            color: active ? Colors.white : _primary,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  Widget _outlineSmall(String t, {required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _primary, width: 1.2),
        ),
        child: Text(
          t,
          style: TextStyle(
            color: _primary,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  Widget _availRow({
    required String text,
    required bool available,
    required bool selected,
    required VoidCallback onTap,
    required bool locked,
    Widget? trailing,
  }) {
    final bg = locked
        ? const Color(0xFFFEE2E2)
        : selected
            ? const Color(0xFFEDE9FE)
            : const Color(0xFFDCFCE7);

    final border = locked
        ? const Color(0xFFFCA5A5)
        : selected
            ? _primary
            : const Color(0xFF86EFAC);

    final txtColor = locked ? const Color(0xFFB91C1C) : const Color(0xFF15803D);

    return InkWell(
      onTap: available ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border, width: selected ? 1.6 : 1.0),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: txtColor,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      ),
    );
  }

  Widget _periodBtn({
    required bool enabled,
    required bool selected,
    required String title,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: !enabled
              ? const Color(0xFFF3F4F6)
              : selected
                  ? const Color(0xFFEDE9FE)
                  : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: !enabled
                ? const Color(0xFFE5E7EB)
                : selected
                    ? _primary
                    : const Color(0xFFE5E7EB),
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            color: enabled ? const Color(0xFF111827) : const Color(0xFF9CA3AF),
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  Widget _summaryLine(
    String k,
    dynamic v, {
    Color? valueColor,
  }) {
    String textValue;

    if (v is String) {
      textValue = v;
    } else if (v is List<DateTime>) {
      if (v.isEmpty) {
        textValue = '-';
      } else if (v.length <= 3) {
        textValue = v.map(_fmtDate).join(' , ');
      } else {
        final first = v.first;
        final last = v.last;
        textValue = '${_fmtDate(first)} ... ${_fmtDate(last)}';
      }
    } else {
      textValue = v.toString();
    }

    return Row(
      children: [
        Text(
          k,
          style: const TextStyle(
            color: Color(0xFF111827),
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            textValue,
            textAlign: TextAlign.left,
            style: TextStyle(
              color: valueColor ?? const Color(0xFF111827),
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }

  Widget _pricesTable(List<DayPrice> prices) {
    if (prices.isEmpty) {
      return const Text(
        'لا توجد أسعار.',
        style: TextStyle(
          color: Color(0xFF6B7280),
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          _tableRow(
            isHeader: true,
            c1: 'اليوم',
            c2: 'صباحية',
            c3: 'مسائية',
            c4: 'اليوم كامل',
          ),
          const Divider(height: 1),
          ...prices.map((p) {
            return Column(
              children: [
                _tableRow(
                  c1: p.dayAr,
                  c2: '${_money(p.morning)}',
                  c3: '${_money(p.evening)}',
                  c4: '${_money(p.fullDay)}',
                ),
                const Divider(height: 1),
              ],
            );
          }).toList(),
        ],
      ),
    );
  }

  Widget _tableRow({
    bool isHeader = false,
    required String c1,
    required String c2,
    required String c3,
    required String c4,
  }) {
    final style = TextStyle(
      fontWeight: isHeader ? FontWeight.w900 : FontWeight.w800,
      color: const Color(0xFF111827),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text(c1, style: style)),
          Expanded(child: Text(c2, style: style, textAlign: TextAlign.center)),
          Expanded(child: Text(c3, style: style, textAlign: TextAlign.center)),
          Expanded(child: Text(c4, style: style, textAlign: TextAlign.center)),
        ],
      ),
    );
  }

  String _money(double v) => v.toStringAsFixed(v % 1 == 0 ? 0 : 2);
}

class _AvailDay {
  final DateTime date;

  _AvailDay({required this.date});
}

enum _Slot { morning, evening, full }

enum _DayStatus { past, available, partial, bookedFull, blockedFull }

class _GalleryScreen extends StatefulWidget {
  final List<String> images;
  final int initialIndex;

  const _GalleryScreen({
    required this.images,
    required this.initialIndex,
  });

  @override
  State<_GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<_GalleryScreen> {
  late final PageController _pc;
  late int _i;

  @override
  void initState() {
    super.initState();
    _i = widget.initialIndex;
    _pc = PageController(initialPage: _i);
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              PageView.builder(
                controller: _pc,
                itemCount: widget.images.length,
                onPageChanged: (x) => setState(() => _i = x),
                itemBuilder: (_, idx) {
                  return InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: Center(
                      child: Image.network(
                        widget.images[idx],
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Icon(Icons.broken_image, color: Colors.white),
                        ),
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: 10,
                right: 10,
                child: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
              Positioned(
                bottom: 14,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${_i + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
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

class _FullScreenVideoScreen extends StatefulWidget {
  final String videoUrl;

  const _FullScreenVideoScreen({required this.videoUrl});

  @override
  State<_FullScreenVideoScreen> createState() => _FullScreenVideoScreenState();
}

class _FullScreenVideoScreenState extends State<_FullScreenVideoScreen> {
  VideoPlayerController? _c;
  Future<void>? _init;

  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
    _init = _c!.initialize().then((_) {
      if (mounted) setState(() {});
      _c!.setLooping(true);
      _c!.play();
    });
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              Center(
                child: FutureBuilder<void>(
                  future: _init,
                  builder: (_, snap) {
                    final ready =
                        snap.connectionState == ConnectionState.done &&
                            (_c?.value.isInitialized ?? false);

                    if (!ready) {
                      return const Center(
                        child: CircularProgressIndicator(),
                      );
                    }

                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          if (_c!.value.isPlaying) {
                            _c!.pause();
                          } else {
                            _c!.play();
                          }
                        });
                      },
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: _c!.value.size.width,
                          height: _c!.value.size.height,
                          child: VideoPlayer(_c!),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
