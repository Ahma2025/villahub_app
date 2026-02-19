import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'villa_details_screen.dart';

class Villa {
  final String id;
  final String name;
  final String location;
  final int guests;
  final double pricePerDay;
  final double rating;
  final int reviews;
  final List<String> tags;
  final String imageUrl;

  const Villa({
    required this.id,
    required this.name,
    required this.location,
    required this.guests,
    required this.pricePerDay,
    required this.rating,
    required this.reviews,
    required this.tags,
    required this.imageUrl,
  });

  static int _toInt(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? fallback;
  }

  static double _toDouble(dynamic v, [double fallback = 0]) {
    if (v == null) return fallback;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? fallback;
  }

  static List<String> _toStringList(dynamic v) {
    if (v == null) return const [];
    if (v is List) {
      return v.map((e) => e.toString()).toList();
    }
    final s = v.toString().trim();
    if (s.isEmpty) return const [];
    return s
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  factory Villa.fromMap(Map<String, dynamic> m) {
    final img = (m['image_url'] ??
            m['cover_image'] ??
            m['imageUrl'] ??
            m['coverImage'] ??
            '')
        .toString();

    return Villa(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      location: (m['location'] ?? '').toString(),
      guests: _toInt(m['guests'], 0),
      pricePerDay: _toDouble(m['price_per_day'], 0),
      rating: _toDouble(m['rating'], 0),
      reviews: _toInt(m['reviews'], 0),
      tags: _toStringList(m['tags']),
      imageUrl: img,
    );
  }
}

class VillasScreen extends StatefulWidget {
  const VillasScreen({super.key});

  @override
  State<VillasScreen> createState() => _VillasScreenState();
}

class _VillasScreenState extends State<VillasScreen> {
  // ====== UI State ======
  bool _gridView = true;

  final TextEditingController _q = TextEditingController();
  final TextEditingController _date = TextEditingController();

  // ====== City Filter (West Bank only) ======
  String? _selectedCity; // null => كل المدن
  final List<String> _westBankCities = const [
    'طولكرم',
    'نابلس',
    'رام الله',
    'الخليل',
    'جنين',
    'قلقيلية',
    'سلفيت',
    'بيت لحم',
    'أريحا',
    'طوباس',
    'القدس',
  ];

  // ====== Data State ======
  final SupabaseClient _sb = Supabase.instance.client;

  List<Villa> _filtered = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    _q.addListener(_applyFiltersFromDb);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyFiltersFromDb();
    });
  }

  @override
  void dispose() {
    _q.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _applyFiltersFromDb() async {
    final query = _q.text.trim();
    final city = _selectedCity;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      var req = _sb.from('villas_with_prices').select('*');

      if (city != null && city.trim().isNotEmpty) {
        req = req.ilike('location', '%$city%');
      }

      if (query.isNotEmpty) {
        final qEsc = query.replaceAll(',', r'\,');
        req = req.or('name.ilike.%$qEsc%,location.ilike.%$qEsc%');
      }

      final res = await req;

      final raw = (res as List).map((e) {
        final mm = Map<String, dynamic>.from(e as Map);
        mm['reviews'] = 0;
        return mm;
      }).toList();

      // ====== جلب amenities (مرة وحدة) وتحويلها لـ tags (أول 5 فقط) ======
      final ids = raw
          .map((m) => (m['id'] ?? '').toString())
          .where((s) => s.trim().isNotEmpty)
          .toList();

      final Map<String, List<String>> amenitiesById = {};

      if (ids.isNotEmpty) {
        try {
          final ares = await _sb
              .from('villas')
              .select('id, amenities')
              .inFilter('id', ids);

          for (final row in (ares as List)) {
            final r = Map<String, dynamic>.from(row as Map);
            final id = (r['id'] ?? '').toString();
            final amenities = _toTextArray(r['amenities']);
            amenitiesById[id] = amenities.take(5).toList();
          }
        } catch (_) {}
      }

      final list = raw.map((mm) {
        final id = (mm['id'] ?? '').toString();
        mm['tags'] = (amenitiesById[id] ?? const []).take(5).toList();

        final r = Villa._toDouble(mm['rating'], 0);
        if (r == 0) {
          mm['rating'] = 4.5;
        }

        return Villa.fromMap(mm);
      }).toList();

      list.sort((a, b) => b.rating.compareTo(a.rating));

      if (!mounted) return;
      setState(() {
        _filtered = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _filtered = [];
      });
    }
  }

  int _daySort(String dayAr) {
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
          morning: Villa._toDouble(m['morning'], 0),
          evening: Villa._toDouble(m['evening'], 0),
          fullDay: Villa._toDouble(m['full_day'], 0),
        );
      }).toList();

      list.sort((a, b) => _daySort(a.dayAr).compareTo(_daySort(b.dayAr)));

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
        morning: Villa._toDouble(m['morning'], 0),
        evening: Villa._toDouble(m['evening'], 0),
        fullDay: Villa._toDouble(m['full_day'], 0),
      );
    }).toList();

    list2.sort((a, b) => _daySort(a.dayAr).compareTo(_daySort(b.dayAr)));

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
        sortOrder: Villa._toInt(m['sort_order'], 0),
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
        startDate: DateTime.parse((m['start_date'] ?? '').toString()),
        endDate: DateTime.parse((m['end_date'] ?? '').toString()),
        morningAdd: Villa._toDouble(m['morning'], 0),
        eveningAdd: Villa._toDouble(m['evening'], 0),
        fullDayAdd: Villa._toDouble(m['full_day'], 0),
        isActive: m['is_active'] == true,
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
        startDate: DateTime.parse((m['start_date'] ?? '').toString()),
        endDate: DateTime.parse((m['end_date'] ?? '').toString()),
        percent: Villa._toDouble(m['percent'], 0),
        minimumNights: Villa._toInt(m['minimum_nights'], 1),
        isActive: m['is_active'] == true,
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

  Future<void> _openDetails(Villa v) async {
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
      prices = await _fetchWeeklyPrices(v.id);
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

    detailsRow = await _fetchVillaDetailsRow(v.id);

    try {
      media = await _fetchVillaMedia(v.id);
    } catch (_) {
      media = const [];
    }

    try {
      specialPrices = await _fetchSpecialPrices(v.id);
    } catch (_) {
      specialPrices = const [];
    }

    try {
      discounts = await _fetchDiscounts(v.id);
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
    final finalImageUrl = (v.imageUrl.trim().isNotEmpty)
        ? v.imageUrl
        : (coverImage.trim().isNotEmpty ? coverImage : '');

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VillaDetailsScreen(
          villa: VillaDetailsArgs(
            villaId: v.id,
            name: v.name,
            location: v.location,
            locationDetails:
                locationDetails.trim().isEmpty ? null : locationDetails,
            googleMapsUrl: googleMapsUrl.trim().isEmpty ? null : googleMapsUrl,
            contactPhone: contactPhone.trim().isEmpty ? null : contactPhone,
            facebookUrl: facebookUrl.trim().isEmpty ? null : facebookUrl,
            instagramUrl: instagramUrl.trim().isEmpty ? null : instagramUrl,
            guests: v.guests,
            rating: v.rating,
            reviews: v.reviews,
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

  void _openCityPicker() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) {
        return SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: const Text('كل المدن'),
                onTap: () {
                  setState(() => _selectedCity = null);
                  Navigator.pop(context);
                  _applyFiltersFromDb();
                },
              ),
              const Divider(height: 1),
              ..._westBankCities.map((c) {
                final selected = _selectedCity == c;
                return ListTile(
                  title: Text(c),
                  trailing: selected ? const Icon(Icons.check) : null,
                  onTap: () {
                    setState(() => _selectedCity = c);
                    Navigator.pop(context);
                    _applyFiltersFromDb();
                  },
                );
              }),
            ],
          ),
        );
      },
    );
  }

  InputDecoration _inputDec({
    required String hint,
    IconData? icon,
  }) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: icon == null ? null : Icon(icon, size: 18),
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF7C5CFA), width: 1.4),
      ),
    );
  }

  Widget _searchBox() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 18),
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
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            height: 46,
            child: OutlinedButton.icon(
              onPressed: _openCityPicker,
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.location_on_outlined, size: 18),
              label: Text(
                _selectedCity ?? 'كل المدن',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _q,
            decoration: _inputDec(
              hint: 'ابحث باسم الشاليه أو الموقع',
              icon: Icons.search,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _date,
            readOnly: true,
            decoration: _inputDec(hint: 'التاريخ', icon: Icons.calendar_month),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                firstDate: now,
                lastDate: DateTime(now.year + 2),
                initialDate: now,
              );
              if (picked != null) {
                _date.text = '${picked.year}-${picked.month}-${picked.day}';
              }
            },
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: _applyFiltersFromDb,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D4CF6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
              icon: const Icon(Icons.search, color: Colors.white, size: 18),
              label: const Text(
                'البحث',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tagChip(String t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      margin: const EdgeInsets.only(left: 6, top: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        t,
        style: const TextStyle(
          fontSize: 12,
          color: Color(0xFF334155),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _villaCard(Villa v) {
    return InkWell(
      onTap: () => _openDetails(v),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 14,
              offset: Offset(0, 10),
            )
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 4 / 3,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: v.imageUrl.trim().isEmpty
                          ? Container(
                              color: const Color(0xFFF1F5F9),
                              child: const Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  size: 44,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            )
                          : Image.network(v.imageUrl, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF111827),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'صور',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      v.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0B2A4A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      v.location,
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${v.guests} ضيف',
                      style: const TextStyle(
                        color: Color(0xFF111827),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'ابتداءً من ${v.pricePerDay.toStringAsFixed(0)} / يوم كامل',
                      style: const TextStyle(
                        color: Color(0xFF16A34A),
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: v.tags.take(5).map(_tagChip).toList(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${v.rating.toStringAsFixed(1)}',
                          style: const TextStyle(
                            color: Color(0xFFEA580C),
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.star,
                            size: 18, color: Color(0xFFF59E0B)),
                        const SizedBox(width: 6),
                        Text(
                          '(${v.reviews} تقييم)',
                          style: const TextStyle(
                            color: Color(0xFFEA580C),
                            fontWeight: FontWeight.w700,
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
      ),
    );
  }

  Widget _villaTile(Villa v) {
    return InkWell(
      onTap: () => _openDetails(v),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 14,
              offset: Offset(0, 10),
            )
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Row(
            children: [
              SizedBox(
                width: 170,
                height: 140,
                child: v.imageUrl.trim().isEmpty
                    ? Container(
                        color: const Color(0xFFF1F5F9),
                        child: const Center(
                          child: Icon(
                            Icons.image_outlined,
                            size: 40,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      )
                    : Image.network(v.imageUrl, fit: BoxFit.cover),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        v.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0B2A4A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        v.location,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${v.guests} ضيف',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'ابتداءً من ${v.pricePerDay.toStringAsFixed(0)} / يوم كامل',
                        style: const TextStyle(
                          color: Color(0xFF16A34A),
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        children: v.tags.take(3).map(_tagChip).toList(),
                      ),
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

  Widget _bodyContent(int cols) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'صار خطأ في جلب البيانات',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  onPressed: _applyFiltersFromDb,
                  child: const Text('إعادة المحاولة'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_filtered.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            'ما في نتائج حسب الفلاتر الحالية',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: _gridView
          ? GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _filtered.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 18,
                mainAxisSpacing: 18,
                mainAxisExtent: cols == 1 ? 590 : 520,
              ),
              itemBuilder: (_, i) => _villaCard(_filtered[i]),
            )
          : ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _filtered.length,
              itemBuilder: (_, i) => _villaTile(_filtered[i]),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cols = MediaQuery.of(context).size.width >= 1200
        ? 4
        : MediaQuery.of(context).size.width >= 900
            ? 3
            : MediaQuery.of(context).size.width >= 620
                ? 2
                : 1;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8F9FB),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'جميع الفلل',
            style: TextStyle(
              color: Color(0xFF0B2A4A),
              fontWeight: FontWeight.w900,
            ),
          ),
          centerTitle: false,
          actions: [
            IconButton(
              tooltip: 'Grid',
              onPressed: () => setState(() => _gridView = true),
              icon: Icon(
                Icons.grid_view_rounded,
                color: _gridView ? const Color(0xFF0B2A4A) : Colors.black26,
              ),
            ),
            IconButton(
              tooltip: 'List',
              onPressed: () => setState(() => _gridView = false),
              icon: Icon(
                Icons.view_list_rounded,
                color: !_gridView ? const Color(0xFF0B2A4A) : Colors.black26,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: ListView(
          children: [
            const SizedBox(height: 18),
            const Center(
              child: Column(
                children: [
                  Text(
                    'ابحث عن المكان المثالي لفعاليتك',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0B2A4A),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'اكتشف أجمل الفلل والأماكن لمناسباتك الخاصة',
                    style: TextStyle(
                      color: Color(0xFF6B7280),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _searchBox(),
            const SizedBox(height: 18),
            _bodyContent(cols),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
