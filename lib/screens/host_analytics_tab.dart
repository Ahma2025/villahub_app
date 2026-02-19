import 'dart:math';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class HostAnalyticsTab extends StatefulWidget {
  final SupabaseClient sb;

  // لازم يكون villaId محدد (مش null)
  final String villaId;
  final String villaName;

  // Theme (نفس صفحة الإدارة)
  final Color primary;
  final Color bg;
  final Color textDark;
  final Color muted;
  final Color border;

  const HostAnalyticsTab({
    super.key,
    required this.sb,
    required this.villaId,
    required this.villaName,
    required this.primary,
    required this.bg,
    required this.textDark,
    required this.muted,
    required this.border,
  });

  @override
  State<HostAnalyticsTab> createState() => _HostAnalyticsTabState();
}

class _HostAnalyticsTabState extends State<HostAnalyticsTab> {
  // ===== Month anchor للعرض (تحليلات الشهر)
  DateTime _monthAnchor =
      DateTime(DateTime.now().year, DateTime.now().month, 1);

  bool _loading = false;

  // ===== Outputs
  _AnalyticsResult? _data;

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  // =========================
  // Helpers
  // =========================
  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  DateTime? _tryParseDateOnly(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return _dateOnly(v);
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final dt = DateTime.tryParse(s);
    if (dt == null) return null;
    return DateTime(dt.year, dt.month, dt.day);
  }

  String _weekdayAr(DateTime d) {
    const names = [
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];
    return names[(d.weekday - 1).clamp(0, 6)];
  }

  int _daysBetweenInclusive(DateTime a, DateTime b) {
    final x = _dateOnly(a);
    final y = _dateOnly(b);
    return y.difference(x).inDays.abs() + 1;
  }

  Iterable<DateTime> _eachDayInclusive(DateTime start, DateTime end) sync* {
    final s = _dateOnly(start);
    final e = _dateOnly(end);
    final dir = e.isBefore(s) ? -1 : 1;
    var cur = s;
    while (true) {
      yield cur;
      if (cur == e) break;
      cur = cur.add(Duration(days: dir));
    }
  }

  int _slotsForPeriod(String period) {
    final p = period.trim().toLowerCase();
    if (p == 'morning') return 1;
    if (p == 'evening') return 1;
    if (p == 'mixed') return 2; // صباحي + مسائي
    return 2; // full_day
  }

  String _periodAr(String p) {
    final x = p.trim().toLowerCase();
    if (x == 'morning') return 'صباحية';
    if (x == 'evening') return 'مسائية';
    if (x == 'mixed') return 'صباحية + مسائية';
    return 'اليوم كامل';
  }

  // =========================
  // Month navigation
  // =========================
  String _monthTitleAr(DateTime anchor) {
    const months = [
      'يناير',
      'فبراير',
      'مارس',
      'أبريل',
      'مايو',
      'يونيو',
      'يوليو',
      'أغسطس',
      'سبتمبر',
      'أكتوبر',
      'نوفمبر',
      'ديسمبر',
    ];
    return '${months[anchor.month - 1]} ${anchor.year}';
  }

  void _prevMonth() {
    setState(() {
      _monthAnchor = DateTime(_monthAnchor.year, _monthAnchor.month - 1, 1);
    });
    _refresh();
  }

  void _nextMonth() {
    setState(() {
      _monthAnchor = DateTime(_monthAnchor.year, _monthAnchor.month + 1, 1);
    });
    _refresh();
  }

  Future<void> _pickMonth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _monthAnchor,
      firstDate: DateTime(now.year - 2, 1, 1),
      lastDate: DateTime(now.year + 10, 12, 31),
      helpText: 'اختار أي يوم من الشهر المطلوب',
    );
    if (picked == null) return;

    setState(() {
      _monthAnchor = DateTime(picked.year, picked.month, 1);
    });
    _refresh();
  }

  // =========================
  // DB + Calculations
  // =========================
  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);

    try {
      final villaId = widget.villaId.trim();
      final monthStart = DateTime(_monthAnchor.year, _monthAnchor.month, 1);
      final monthEnd = DateTime(_monthAnchor.year, _monthAnchor.month + 1, 0);

      final last30Start =
          _dateOnly(DateTime.now().subtract(const Duration(days: 29)));
      final today = _dateOnly(DateTime.now());

      // 1) Confirmed bookings overlapping month
      final monthBookings = await widget.sb
          .from('bookings')
          .select(
            'id, villa_id, start_date, end_date, period, total_amount, status, created_at, '
            'guest_first_name, guest_last_name, guest_phone, guest_email',
          )
          .eq('villa_id', villaId)
          .eq('status', 'confirmed')
          .lte('start_date', _fmtDate(monthEnd))
          .gte('end_date', _fmtDate(monthStart))
          .order('created_at', ascending: false);

      // 2) Confirmed bookings overlapping last 30 days (by stay-days)
      final last30Bookings = await widget.sb
          .from('bookings')
          .select('id, start_date, end_date, period, total_amount, status')
          .eq('villa_id', villaId)
          .eq('status', 'confirmed')
          .lte('start_date', _fmtDate(today))
          .gte('end_date', _fmtDate(last30Start));

      // 3) Status donut: confirmed from bookings + pending from holds + cancelled from bookings
      final cancelledMonth = await widget.sb
          .from('bookings')
          .select('id, start_date, end_date, status')
          .eq('villa_id', villaId)
          .eq('status', 'cancelled')
          .lte('start_date', _fmtDate(monthEnd))
          .gte('end_date', _fmtDate(monthStart));

      final pendingMonth = await widget.sb
          .from('booking_holds')
          .select('id, start_date, end_date, status')
          .eq('villa_id', villaId)
          .eq('status', 'pending')
          .lte('start_date', _fmtDate(monthEnd))
          .gte('end_date', _fmtDate(monthStart));

      // 4) Blocks for occupancy (month)
      final blocksMonth = await widget.sb
          .from('villa_blocks')
          .select('day, period, is_active')
          .eq('villa_id', villaId)
          .eq('is_active', true)
          .gte('day', _fmtDate(monthStart))
          .lte('day', _fmtDate(monthEnd));

      // 5) Last 10 confirmed bookings (latest created)
      final last10 = await widget.sb
          .from('bookings')
          .select(
            'id, start_date, end_date, period, total_amount, status, created_at, '
            'guest_first_name, guest_last_name, guest_phone, guest_email',
          )
          .eq('villa_id', villaId)
          .eq('status', 'confirmed')
          .order('created_at', ascending: false)
          .limit(10);

      final result = _computeAll(
        monthStart: monthStart,
        monthEnd: monthEnd,
        monthBookings: (monthBookings is List) ? monthBookings : const [],
        last30Start: last30Start,
        last30End: today,
        last30Bookings: (last30Bookings is List) ? last30Bookings : const [],
        blocksMonth: (blocksMonth is List) ? blocksMonth : const [],
        pendingCount: (pendingMonth is List) ? pendingMonth.length : 0,
        cancelledCount: (cancelledMonth is List) ? cancelledMonth.length : 0,
        last10Bookings: (last10 is List) ? last10 : const [],
      );

      if (mounted) setState(() => _data = result);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر تحميل التحليلات.')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  _AnalyticsResult _computeAll({
    required DateTime monthStart,
    required DateTime monthEnd,
    required List monthBookings,
    required DateTime last30Start,
    required DateTime last30End,
    required List last30Bookings,
    required List blocksMonth,
    required int pendingCount,
    required int cancelledCount,
    required List last10Bookings,
  }) {
    // ---- Day income for month (distributed)
    final monthDays = <DateTime>[];
    {
      final first = _dateOnly(monthStart);
      final last = _dateOnly(monthEnd);
      for (final d in _eachDayInclusive(first, last)) {
        monthDays.add(d);
      }
    }

    final incomeByDay = <DateTime, double>{};
    for (final d in monthDays) {
      incomeByDay[d] = 0;
    }

    // Also compute booked slots by day for occupancy
    final bookedSlotsByDay = <DateTime, int>{};
    for (final d in monthDays) {
      bookedSlotsByDay[d] = 0;
    }

    // Period distribution (month, by bookings count)
    final periodCounts = <String, int>{
      'morning': 0,
      'evening': 0,
      'mixed': 0,
      'full_day': 0,
    };

    // Weekday counts (month)
    final weekdayCounts = <int, int>{}; // 1..7
    final weekdayIncome = <int, double>{};

    for (final row in monthBookings) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);

      final s = _tryParseDateOnly(m['start_date']);
      final e = _tryParseDateOnly(m['end_date']);
      if (s == null || e == null) continue;

      final period = (m['period'] ?? 'full_day').toString();
      final amountNum = (m['total_amount'] ?? 0);
      final total = (amountNum is num)
          ? amountNum.toDouble()
          : double.tryParse(amountNum.toString()) ?? 0.0;

      // count period
      final pKey = period.trim().toLowerCase();
      if (periodCounts.containsKey(pKey)) {
        periodCounts[pKey] = (periodCounts[pKey] ?? 0) + 1;
      } else {
        periodCounts['full_day'] = (periodCounts['full_day'] ?? 0) + 1;
      }

      // distribute amount over stay-days
      final daysCount = max(1, _daysBetweenInclusive(s, e));
      final perDayMoney = total / daysCount;

      for (final day in _eachDayInclusive(s, e)) {
        // only within month range for month chart
        if (day.isBefore(_dateOnly(monthStart)) ||
            day.isAfter(_dateOnly(monthEnd))) continue;

        incomeByDay[day] = (incomeByDay[day] ?? 0) + perDayMoney;

        // occupancy booked slots (per day)
        bookedSlotsByDay[day] =
            (bookedSlotsByDay[day] ?? 0) + _slotsForPeriod(period);

        // weekday stats
        weekdayCounts[day.weekday] = (weekdayCounts[day.weekday] ?? 0) + 1;
        weekdayIncome[day.weekday] =
            (weekdayIncome[day.weekday] ?? 0) + perDayMoney;
      }
    }

    double incomeMonth = incomeByDay.values.fold(0.0, (a, b) => a + b);

    // Highest income day
    DateTime? topIncomeDay;
    double topIncomeValue = 0;
    for (final d in monthDays) {
      final v = incomeByDay[d] ?? 0;
      if (v > topIncomeValue) {
        topIncomeValue = v;
        topIncomeDay = d;
      }
    }

    // ---- Last 30 days income (distributed)
    final incomeByDay30 = <DateTime, double>{};
    {
      for (final d in _eachDayInclusive(last30Start, last30End)) {
        incomeByDay30[_dateOnly(d)] = 0;
      }

      for (final row in last30Bookings) {
        if (row is! Map) continue;
        final m = Map<String, dynamic>.from(row);

        final s = _tryParseDateOnly(m['start_date']);
        final e = _tryParseDateOnly(m['end_date']);
        if (s == null || e == null) continue;

        final amountNum = (m['total_amount'] ?? 0);
        final total = (amountNum is num)
            ? amountNum.toDouble()
            : double.tryParse(amountNum.toString()) ?? 0.0;

        final daysCount = max(1, _daysBetweenInclusive(s, e));
        final perDayMoney = total / daysCount;

        for (final day in _eachDayInclusive(s, e)) {
          final dd = _dateOnly(day);
          if (dd.isBefore(last30Start) || dd.isAfter(last30End)) continue;
          incomeByDay30[dd] = (incomeByDay30[dd] ?? 0) + perDayMoney;
        }
      }
    }

    final income30 = incomeByDay30.values.fold(0.0, (a, b) => a + b);
    final confirmedCountMonth = monthBookings.length;
    final confirmedCount30 = last30Bookings.length;

    // Average booking value (last 30 days by bookings count)
    double sumBooking30 = 0;
    for (final row in last30Bookings) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      final amountNum = (m['total_amount'] ?? 0);
      final total = (amountNum is num)
          ? amountNum.toDouble()
          : double.tryParse(amountNum.toString()) ?? 0.0;
      sumBooking30 += total;
    }
    final avgBooking30 =
        confirmedCount30 == 0 ? 0.0 : (sumBooking30 / confirmedCount30);

    // ---- Occupancy (month): total slots = days * 2
    final totalSlots = monthDays.length * 2;

    int blockedSlots = 0;
    final blockedByDay = <DateTime, int>{};
    for (final d in monthDays) {
      blockedByDay[d] = 0;
    }

    for (final row in blocksMonth) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      final day = _tryParseDateOnly(m['day']);
      if (day == null) continue;

      final period = (m['period'] ?? 'full_day').toString();
      if (!blockedByDay.containsKey(day)) continue;

      final s = _slotsForPeriod(period);
      blockedByDay[day] = (blockedByDay[day] ?? 0) + s;
    }

    blockedSlots = blockedByDay.values.fold(0, (a, b) => a + b);

    final availableSlots = max(0, totalSlots - blockedSlots);
    final bookedSlots = bookedSlotsByDay.values.fold(0, (a, b) => a + b);

    final occupancy =
        availableSlots <= 0 ? 0.0 : (bookedSlots / availableSlots);

    // ---- Best weekdays (by income)
    final bestWeekdays = weekdayIncome.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Build chart points (month)
    final points =
        monthDays.map((d) => _DayPoint(d, incomeByDay[d] ?? 0)).toList();

    // Donut counts
    final donut = _DonutCounts(
      confirmed: confirmedCountMonth,
      pending: pendingCount,
      cancelled: cancelledCount,
    );

    // Last 10 parse
    final last10Parsed = <_LastBooking>[];
    for (final row in last10Bookings) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      last10Parsed.add(
        _LastBooking(
          id: (m['id'] ?? '').toString(),
          start: _tryParseDateOnly(m['start_date']),
          end: _tryParseDateOnly(m['end_date']),
          period: (m['period'] ?? 'full_day').toString(),
          total: ((m['total_amount'] is num)
              ? (m['total_amount'] as num).toDouble()
              : double.tryParse((m['total_amount'] ?? '').toString()) ?? 0),
          createdAt: (m['created_at'] ?? '').toString(),
          guestFirst: (m['guest_first_name'] ?? '').toString(),
          guestLast: (m['guest_last_name'] ?? '').toString(),
          guestPhone: (m['guest_phone'] ?? '').toString(),
          guestEmail: (m['guest_email'] ?? '').toString(),
        ),
      );
    }

    return _AnalyticsResult(
      monthStart: monthStart,
      monthEnd: monthEnd,
      incomeMonth: incomeMonth,
      income30: income30,
      confirmedCountMonth: confirmedCountMonth,
      confirmedCount30: confirmedCount30,
      avgBooking30: avgBooking30,
      topIncomeDay: topIncomeDay,
      topIncomeValue: topIncomeValue,
      occupancy: occupancy,
      bookedSlots: bookedSlots,
      blockedSlots: blockedSlots,
      availableSlots: availableSlots,
      donut: donut,
      periodCounts: periodCounts,
      chartPoints: points,
      bestWeekdays: bestWeekdays.take(5).toList(),
      last10: last10Parsed,
    );
  }

  // =========================
  // UI
  // =========================
  Widget _card(
      {required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: widget.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 18,
            offset: Offset(0, 10),
          ),
        ],
      ),
      padding: padding,
      child: child,
    );
  }

  Widget _softSurface({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: widget.border),
      ),
      padding: const EdgeInsets.all(12),
      child: child,
    );
  }

  Widget _sectionHeader({
    required IconData icon,
    required String title,
    String? hint,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: widget.primary.withOpacity(0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: widget.primary, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: widget.textDark,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 2),
                Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: widget.muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _kpiCard({
    required IconData icon,
    required String label,
    required String value,
    String? sub,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: widget.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x07000000),
            blurRadius: 18,
            offset: Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: widget.primary.withOpacity(0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: widget.primary, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.muted,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.textDark,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                    letterSpacing: -0.2,
                  ),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.muted,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _money(double v) {
    // عندك بالداتا dollar، خليها كما هي
    final x = v.isFinite ? v : 0.0;
    return '${x.toStringAsFixed(0)}';
  }

  String _pct(double v) {
    final x = (v * 100).clamp(0, 100);
    return '${x.toStringAsFixed(0)}%';
  }

  Widget _headerHero() {
    final canPop = Navigator.of(context).canPop();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: widget.border),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            widget.primary.withOpacity(0.14),
            Colors.white,
          ],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 18,
            offset: Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (canPop)
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: widget.border),
                    ),
                    child: Icon(Icons.arrow_back_ios_new,
                        size: 18, color: widget.textDark),
                  ),
                )
              else
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: widget.border),
                  ),
                  child: Icon(Icons.analytics_outlined,
                      size: 20, color: widget.primary),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'تحليلات الشاليه',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.textDark,
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                    if (widget.villaName.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        widget.villaName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.muted,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: widget.border),
                      ),
                    ),
                    if (_loading)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(Icons.refresh_rounded,
                          size: 20, color: widget.textDark),
                    Positioned.fill(
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: _loading ? null : _refresh,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _monthBar(),
          const SizedBox(height: 10),
          _softSurface(
            child: Text(
              'الدخل محسوب على الحجوزات المؤكدة فقط. وللحجوزات متعددة الأيام يتم توزيع المبلغ على الأيام.',
              style: TextStyle(
                color: widget.muted,
                fontWeight: FontWeight.w700,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _monthBar() {
    Widget navBtn({
      required String label,
      required IconData icon,
      required VoidCallback onTap,
    }) {
      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _loading ? null : onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: widget.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: widget.textDark),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                    fontWeight: FontWeight.w900, color: widget.textDark),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        navBtn(label: 'السابق', icon: Icons.chevron_right, onTap: _prevMonth),
        const SizedBox(width: 10),
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _loading ? null : _pickMonth,
              child: Container(
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: widget.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.calendar_month_outlined,
                        size: 18, color: widget.primary),
                    const SizedBox(width: 8),
                    Text(
                      _monthTitleAr(_monthAnchor),
                      style: TextStyle(
                          fontWeight: FontWeight.w900, color: widget.textDark),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        navBtn(label: 'التالي', icon: Icons.chevron_left, onTap: _nextMonth),
      ],
    );
  }

  Widget _donutSection(_AnalyticsResult d) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.pie_chart_outline,
            title: 'توزيع حالات الحجوزات',
            hint: 'للعرض فقط. الدخل محسوب على confirmed فقط.',
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (_, c) {
              final wide = c.maxWidth >= 520;
              final chart = SizedBox(
                width: 150,
                height: 150,
                child: CustomPaint(
                  painter: _DonutPainter(
                    confirmed: d.donut.confirmed,
                    pending: d.donut.pending,
                    cancelled: d.donut.cancelled,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${d.donut.total}',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: widget.textDark,
                            fontSize: 18,
                          ),
                        ),
                        Text(
                          'إجمالي',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: widget.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );

              final legend = Column(
                children: [
                  _legendRow(
                      'مؤكد', d.donut.confirmed, const Color(0xFF16A34A)),
                  const SizedBox(height: 10),
                  _legendRow(
                      'قيد الانتظار', d.donut.pending, const Color(0xFFF59E0B)),
                  const SizedBox(height: 10),
                  _legendRow(
                      'ملغي', d.donut.cancelled, const Color(0xFFEF4444)),
                ],
              );

              if (wide) {
                return Row(
                  children: [
                    chart,
                    const SizedBox(width: 14),
                    Expanded(child: legend),
                  ],
                );
              }

              return Column(
                children: [
                  chart,
                  const SizedBox(height: 12),
                  legend,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _legendRow(String label, int value, Color c) {
    return Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: c.withOpacity(0.16),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: c.withOpacity(0.55)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style:
                TextStyle(color: widget.textDark, fontWeight: FontWeight.w900),
          ),
        ),
        Text(
          value.toString(),
          style: TextStyle(color: widget.muted, fontWeight: FontWeight.w900),
        ),
      ],
    );
  }

  Widget _incomeChart(_AnalyticsResult d) {
    final maxY =
        d.chartPoints.map((e) => e.value).fold<double>(0, (a, b) => max(a, b));
    final niceMax = max(100.0, maxY * 1.15);

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.show_chart,
            title: 'دخل يومي خلال الشهر',
            hint: 'يتم توزيع مبلغ الحجز على الأيام (للحجوزات متعددة الأيام).',
            trailing: _loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : null,
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 180,
            width: double.infinity,
            child: CustomPaint(
              painter: _LineChartPainter(points: d.chartPoints, maxY: niceMax),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _miniStat('مجموع الشهر', _money(d.incomeMonth)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _miniStat(
                  'أعلى يوم',
                  d.topIncomeDay == null
                      ? '-'
                      : '${_fmtDate(d.topIncomeDay!)} (${_money(d.topIncomeValue)})',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniStat(String k, String v) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: widget.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            k,
            style: TextStyle(
                color: widget.muted, fontWeight: FontWeight.w800, fontSize: 12),
          ),
          const SizedBox(height: 6),
          Text(
            v,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                TextStyle(color: widget.textDark, fontWeight: FontWeight.w900),
          ),
        ],
      ),
    );
  }

  Widget _periodBreakdown(_AnalyticsResult d) {
    int v(String k) => d.periodCounts[k] ?? 0;

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.timer_outlined,
            title: 'توزيع الفترات',
            hint: 'حسب عدد الحجوزات المؤكدة في هذا الشهر.',
          ),
          const SizedBox(height: 12),
          _barRow('صباحية', v('morning')),
          const SizedBox(height: 10),
          _barRow('مسائية', v('evening')),
          const SizedBox(height: 10),
          _barRow('صباحية + مسائية', v('mixed')),
          const SizedBox(height: 10),
          _barRow('اليوم كامل', v('full_day')),
        ],
      ),
    );
  }

  Widget _barRow(String label, int value) {
    final total = max(1, (_data?.confirmedCountMonth ?? 0));
    final ratio = (value / total).clamp(0.0, 1.0);

    return Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style:
                TextStyle(color: widget.textDark, fontWeight: FontWeight.w900),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              Container(
                height: 11,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: widget.border),
                ),
              ),
              FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  height: 11,
                  decoration: BoxDecoration(
                    color: widget.primary.withOpacity(0.62),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value.toString(),
          style: TextStyle(color: widget.muted, fontWeight: FontWeight.w900),
        ),
      ],
    );
  }

  Widget _bestDays(_AnalyticsResult d) {
    String weekdayName(int wd) {
      const names = {
        1: 'الاثنين',
        2: 'الثلاثاء',
        3: 'الأربعاء',
        4: 'الخميس',
        5: 'الجمعة',
        6: 'السبت',
        7: 'الأحد',
      };
      return names[wd] ?? '-';
    }

    if (d.bestWeekdays.isEmpty) {
      return _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader(icon: Icons.star_outline, title: 'أفضل الأيام'),
            const SizedBox(height: 10),
            Text(
              'لا يوجد بيانات كافية لهذا الشهر.',
              style:
                  TextStyle(color: widget.muted, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.star_outline,
            title: 'أفضل أيام الأسبوع',
            hint: 'مرتبة حسب الدخل (confirmed) خلال الشهر.',
          ),
          const SizedBox(height: 12),
          ...d.bestWeekdays.map((e) {
            final name = weekdayName(e.key);
            final val = e.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: widget.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: TextStyle(
                            color: widget.textDark,
                            fontWeight: FontWeight.w900),
                      ),
                    ),
                    Text(
                      _money(val),
                      style: TextStyle(
                          color: widget.muted, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _last10(_AnalyticsResult d) {
    if (d.last10.isEmpty) {
      return _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader(
              icon: Icons.receipt_long_outlined,
              title: 'آخر 10 حجوزات مؤكدة',
              hint: 'ستظهر هنا آخر الحجوزات عند توفرها.',
            ),
            const SizedBox(height: 10),
            Text(
              'لا يوجد حجوزات مؤكدة.',
              style:
                  TextStyle(color: widget.muted, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }

    String dateLabel(_LastBooking b) {
      final s = b.start;
      final e = b.end;
      if (s == null && e == null) return '-';
      final ss = s ?? e!;
      final ee = e ?? s!;
      if (_fmtDate(ss) == _fmtDate(ee))
        return '${_weekdayAr(ss)} - ${_fmtDate(ss)}';
      return '${_fmtDate(ss)} → ${_fmtDate(ee)}';
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.receipt_long_outlined,
            title: 'آخر 10 حجوزات مؤكدة',
            hint: 'مرتبة حسب أحدث إنشاء (created_at).',
          ),
          const SizedBox(height: 12),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: d.last10.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              final b = d.last10[i];
              final guest = ('${b.guestFirst} ${b.guestLast}').trim();
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: widget.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            guest.isEmpty ? 'زبون' : guest,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: widget.textDark,
                                fontWeight: FontWeight.w900),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: const Color(0xFF86EFAC)),
                          ),
                          child: const Text(
                            'مؤكد',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF15803D),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _infoLine('التاريخ:', dateLabel(b)),
                    _infoLine('الفترة:', _periodAr(b.period)),
                    _infoLine('السعر:', _money(b.total)),
                    if (b.guestPhone.trim().isNotEmpty)
                      _infoLine('الهاتف:', b.guestPhone),
                    if (b.guestEmail.trim().isNotEmpty)
                      _infoLine('الإيميل:', b.guestEmail),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _infoLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            k,
            style: TextStyle(color: widget.muted, fontWeight: FontWeight.w800),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.start,
              style: TextStyle(
                color: widget.textDark,
                fontWeight: FontWeight.w900,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiGrid(_AnalyticsResult d) {
    final items = <Widget>[
      _kpiCard(
        icon: Icons.payments_outlined,
        label: 'دخل الشهر الحالي',
        value: _money(d.incomeMonth),
        sub: 'حسب أيام الإقامة',
      ),
      _kpiCard(
        icon: Icons.calendar_today_outlined,
        label: 'دخل آخر 30 يوم',
        value: _money(d.income30),
      ),
      _kpiCard(
        icon: Icons.confirmation_number_outlined,
        label: 'حجوزات مؤكدة (الشهر)',
        value: d.confirmedCountMonth.toString(),
      ),
      _kpiCard(
        icon: Icons.history_outlined,
        label: 'حجوزات مؤكدة (30 يوم)',
        value: d.confirmedCount30.toString(),
      ),
      _kpiCard(
        icon: Icons.trending_up_outlined,
        label: 'متوسط قيمة الحجز',
        value: _money(d.avgBooking30),
        sub: 'آخر 30 يوم',
      ),
      _kpiCard(
        icon: Icons.event_available_outlined,
        label: 'نسبة الإشغال',
        value: _pct(d.occupancy),
        sub: 'بعد خصم الإغلاقات',
      ),
    ];

    return LayoutBuilder(
      builder: (_, c) {
        final w = c.maxWidth;
        int cols = 1;
        if (w >= 980) cols = 3;
        if (w >= 640 && w < 980) cols = 2;

        final gap = 12.0;
        final itemW = (w - (gap * (cols - 1))) / cols;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final it in items)
              SizedBox(
                width: itemW.isFinite ? itemW : w,
                child: it,
              ),
          ],
        );
      },
    );
  }

  Widget _footer() {
    return _card(
      child: Row(
        children: [
          Expanded(
            child: Text(
              'آخر تحديث للبيانات الآن',
              style:
                  TextStyle(color: widget.muted, fontWeight: FontWeight.w700),
            ),
          ),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: widget.border),
                backgroundColor: Colors.white,
                foregroundColor: widget.textDark,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle: const TextStyle(fontWeight: FontWeight.w900),
              ),
              label: const Text('تحديث'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _loadingHero() {
    return _card(
      child: Row(
        children: [
          const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text(
            'جاري تحميل التحليلات...',
            style:
                TextStyle(fontWeight: FontWeight.w900, color: widget.textDark),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.all(14),
            physics: const AlwaysScrollableScrollPhysics(),
            shrinkWrap: true,
            primary: false,
            children: [
              _headerHero(),
              const SizedBox(height: 12),
              if (d == null) ...[
                _loadingHero(),
                const SizedBox(height: 12),
              ],
              if (d != null) ...[
                _kpiGrid(d),
                const SizedBox(height: 12),
                _incomeChart(d),
                const SizedBox(height: 12),
                _donutSection(d),
                const SizedBox(height: 12),
                _periodBreakdown(d),
                const SizedBox(height: 12),
                _bestDays(d),
                const SizedBox(height: 12),
                _last10(d),
                const SizedBox(height: 12),
                _footer(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// =========================
// Data models
// =========================

class _AnalyticsResult {
  final DateTime monthStart;
  final DateTime monthEnd;

  final double incomeMonth;
  final double income30;

  final int confirmedCountMonth;
  final int confirmedCount30;

  final double avgBooking30;

  final DateTime? topIncomeDay;
  final double topIncomeValue;

  final double occupancy;
  final int bookedSlots;
  final int blockedSlots;
  final int availableSlots;

  final _DonutCounts donut;

  final Map<String, int> periodCounts;

  final List<_DayPoint> chartPoints;

  final List<MapEntry<int, double>> bestWeekdays;

  final List<_LastBooking> last10;

  _AnalyticsResult({
    required this.monthStart,
    required this.monthEnd,
    required this.incomeMonth,
    required this.income30,
    required this.confirmedCountMonth,
    required this.confirmedCount30,
    required this.avgBooking30,
    required this.topIncomeDay,
    required this.topIncomeValue,
    required this.occupancy,
    required this.bookedSlots,
    required this.blockedSlots,
    required this.availableSlots,
    required this.donut,
    required this.periodCounts,
    required this.chartPoints,
    required this.bestWeekdays,
    required this.last10,
  });
}

class _DonutCounts {
  final int confirmed;
  final int pending;
  final int cancelled;

  int get total => confirmed + pending + cancelled;

  const _DonutCounts({
    required this.confirmed,
    required this.pending,
    required this.cancelled,
  });
}

class _DayPoint {
  final DateTime day;
  final double value;
  const _DayPoint(this.day, this.value);
}

class _LastBooking {
  final String id;
  final DateTime? start;
  final DateTime? end;
  final String period;
  final double total;
  final String createdAt;

  final String guestFirst;
  final String guestLast;
  final String guestPhone;
  final String guestEmail;

  const _LastBooking({
    required this.id,
    required this.start,
    required this.end,
    required this.period,
    required this.total,
    required this.createdAt,
    required this.guestFirst,
    required this.guestLast,
    required this.guestPhone,
    required this.guestEmail,
  });
}

// =========================
// Painters (No external packages)
// =========================

class _LineChartPainter extends CustomPainter {
  final List<_DayPoint> points;
  final double maxY;

  _LineChartPainter({
    required this.points,
    required this.maxY,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final padL = 10.0;
    final padT = 12.0;
    final padR = 10.0;
    final padB = 18.0;

    final w = max(1.0, size.width - padL - padR);
    final h = max(1.0, size.height - padT - padB);

    final bg = Paint()..color = const Color(0xFFF9FAFB);
    final border = Paint()
      ..color = const Color(0xFFE5E7EB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(14),
    );
    canvas.drawRRect(rect, bg);
    canvas.drawRRect(rect, border);

    // grid
    final grid = Paint()
      ..color = const Color(0xFFE5E7EB).withOpacity(0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (int i = 1; i <= 3; i++) {
      final y = padT + (h * i / 4);
      canvas.drawLine(Offset(padL, y), Offset(padL + w, y), grid);
    }

    if (points.isEmpty) return;

    final n = points.length;
    double xAt(int i) => padL + (n == 1 ? w / 2 : (w * i / (n - 1)));
    double yAt(double v) {
      final t = (v / max(1e-6, maxY)).clamp(0.0, 1.0);
      return padT + (h * (1 - t));
    }

    final path = Path();
    for (int i = 0; i < n; i++) {
      final p = points[i];
      final x = xAt(i);
      final y = yAt(p.value);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        // smooth-ish
        final prev = points[i - 1];
        final px = xAt(i - 1);
        final py = yAt(prev.value);
        final cx = (px + x) / 2;
        path.cubicTo(cx, py, cx, y, x, y);
      }
    }

    final line = Paint()
      ..color = const Color(0xFF7C5CFA)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(path, line);

    // dots
    final dot = Paint()..color = const Color(0xFF7C5CFA);
    for (int i = 0; i < n; i++) {
      final x = xAt(i);
      final y = yAt(points[i].value);
      canvas.drawCircle(Offset(x, y), 2.6, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.maxY != maxY;
  }
}

class _DonutPainter extends CustomPainter {
  final int confirmed;
  final int pending;
  final int cancelled;

  _DonutPainter({
    required this.confirmed,
    required this.pending,
    required this.cancelled,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = max(1, confirmed + pending + cancelled);

    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2 - 6;

    final strokeW = max(10.0, radius * 0.22);

    final bg = Paint()
      ..color = const Color(0xFFF3F4F6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW;

    canvas.drawCircle(center, radius, bg);

    double start = -pi / 2;

    void arc(int value, Color c) {
      if (value <= 0) return;
      final sweep = (value / total) * 2 * pi;
      final p = Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        p,
      );
      start += sweep;
    }

    arc(confirmed, const Color(0xFF16A34A));
    arc(pending, const Color(0xFFF59E0B));
    arc(cancelled, const Color(0xFFEF4444));
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) {
    return oldDelegate.confirmed != confirmed ||
        oldDelegate.pending != pending ||
        oldDelegate.cancelled != cancelled;
  }
}
