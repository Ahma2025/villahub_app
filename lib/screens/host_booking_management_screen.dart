import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:postgrest/postgrest.dart';
import 'host_analytics_tab.dart';

class HostBookingManagementScreen extends StatefulWidget {
  /// لو فتحت الصفحة من كرت شاليه معيّن، مرّر villaId هون عشان يتحدد تلقائيًا
  final String? initialVillaId;

  const HostBookingManagementScreen({super.key, this.initialVillaId});

  @override
  State<HostBookingManagementScreen> createState() =>
      _HostBookingManagementScreenState();
}

class _HostBookingManagementScreenState
    extends State<HostBookingManagementScreen>
    with SingleTickerProviderStateMixin {
  // ===== Theme =====
  static const Color _primary = Color(0xFF7C5CFA);
  static const Color _bg = Color(0xFFF6F7FB);
  static const Color _textDark = Color(0xFF0B2A4A);
  static const Color _muted = Color(0xFF6B7280);
  static const Color _border = Color(0xFFE5E7EB);

  final SupabaseClient _sb = Supabase.instance.client;

  String? get _userId => _sb.auth.currentUser?.id;

  // ===== Villas for host =====
  final List<_HostVilla> _villas = [];
  bool _loadingVillas = false;
  String? _selectedVillaId; // null => كل شاليهاتك

  // ===== Tabs =====
  late final TabController _tabCtrl;

  // =========================================================
  // Availability / Bookings (من DB)
  // =========================================================

  // Month anchor
  DateTime _monthAnchor =
      DateTime(DateTime.now().year, DateTime.now().month, 1);

  // Availability loading
  bool _availabilityLoading = false;

  // booked: من bookings (confirmed) + booking_holds (pending)
  final Map<DateTime, Set<_Slot>> _booked = {};

  // blocked: from villa_blocks (وجود سجل = مغلق)
  final Map<DateTime, Set<_Slot>> _blocked = {};

  // ===== Pending/Confirmed (from DB) =====
  bool _bookingsLoading = false;
  final List<_HostBookingCard> _pending = [];
  final List<_HostBookingCard> _confirmed = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);

    // افتراضي: توفر الحجوزات
    _tabCtrl.index = 0;

    Future.microtask(() async {
      await _loadMyVillas();
      _applyInitialSelection();

      // أول تحميل
      await _refreshAll();
    });
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  void _applyInitialSelection() {
    if (_villas.isEmpty) {
      setState(() => _selectedVillaId = null);
      return;
    }

    // إذا جاي initialVillaId من برا
    final initial = widget.initialVillaId;
    if (initial != null && _villas.any((v) => v.id == initial)) {
      setState(() => _selectedVillaId = initial);
      return;
    }

    // الافتراضي: أول شاليه
    setState(() => _selectedVillaId = _villas.first.id);
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _loadBookingsForHost(),
      _loadAvailabilityForCurrentMonth(),
    ]);
  }

  // =========================
  // DB: load my villas
  // =========================
  Future<void> _loadMyVillas() async {
    final uid = _userId;
    if (uid == null) {
      _showSnack('لا يوجد مستخدم مسجل دخول.');
      return;
    }

    setState(() => _loadingVillas = true);

    try {
      final res = await _sb
          .from('villas')
          .select('id, name, created_at')
          .eq('host_id', uid)
          .order('created_at', ascending: false);

      _villas.clear();

      for (final r in (res as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        _villas.add(
          _HostVilla(
            id: (m['id'] ?? '').toString(),
            name: (m['name'] ?? '').toString(),
          ),
        );
      }

      if (mounted) setState(() {});
    } catch (_) {
      _showSnack('تعذر تحميل شاليهاتك.');
    } finally {
      if (mounted) setState(() => _loadingVillas = false);
    }
  }

  // =========================
  // Helpers
  // =========================
  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _isToday(DateTime d) {
    final t = _dateOnly(DateTime.now());
    return _dateOnly(d) == t;
  }

  String _weekdayAr(DateTime d) {
    // DateTime.weekday: Mon=1..Sun=7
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

  String _periodString(dynamic v) {
    return (v ?? '').toString().trim().toLowerCase();
  }

  bool _isBookedSlot(DateTime d, _Slot slot) {
    final key = _dateOnly(d);
    final set = _booked[key] ?? <_Slot>{};
    if (set.contains(_Slot.full)) return true;
    return set.contains(slot);
  }

  bool _isBlockedSlot(DateTime d, _Slot slot) {
    final key = _dateOnly(d);
    final set = _blocked[key] ?? <_Slot>{};
    if (set.contains(_Slot.full)) return true;
    return set.contains(slot);
  }

  void _addSlotTo(Map<DateTime, Set<_Slot>> map, DateTime d, _Slot slot) {
    final key = _dateOnly(d);
    map.putIfAbsent(key, () => <_Slot>{});
    if (slot == _Slot.full) {
      map[key]!
        ..remove(_Slot.morning)
        ..remove(_Slot.evening)
        ..add(_Slot.full);
    } else {
      if (!map[key]!.contains(_Slot.full)) {
        map[key]!.add(slot);
      }
    }
  }

  void _addPeriodTo(Map<DateTime, Set<_Slot>> map, DateTime d, String period) {
    final p = period.trim().toLowerCase();
    if (p == 'morning') {
      _addSlotTo(map, d, _Slot.morning);
      return;
    }
    if (p == 'evening') {
      _addSlotTo(map, d, _Slot.evening);
      return;
    }
    if (p == 'mixed') {
      _addSlotTo(map, d, _Slot.morning);
      _addSlotTo(map, d, _Slot.evening);
      return;
    }
    _addSlotTo(map, d, _Slot.full);
  }

  // =========================
  // DB: Load availability (bookings + holds + blocks)
  // =========================
  Future<void> _loadAvailabilityForCurrentMonth() async {
    final villaId = (_selectedVillaId ?? '').trim();
    if (villaId.isEmpty) {
      _booked.clear();
      _blocked.clear();
      if (mounted) setState(() {});
      return;
    }

    if (_availabilityLoading) return;

    setState(() => _availabilityLoading = true);

    try {
      _booked.clear();
      _blocked.clear();

      final start = DateTime(_monthAnchor.year, _monthAnchor.month, 1);
      final end = DateTime(_monthAnchor.year, _monthAnchor.month + 1, 0);

      final startStr = _fmtDate(start);
      final endStr = _fmtDate(end);

      final res = await _sb
          .from('v_villa_unavailable_slots')
          .select('villa_id, day, period, source')
          .eq('villa_id', villaId)
          .gte('day', startStr)
          .lte('day', endStr);

      if (res is List) {
        for (final r in res) {
          if (r is! Map) continue;

          final d = _tryParseDateOnly(r['day']);
          if (d == null) continue;

          final period = _periodString(r['period']);
          final source = (r['source'] ?? '').toString();

          if (source == 'block') {
            _addPeriodTo(_blocked, d, period.isEmpty ? 'full_day' : period);
          } else {
            _addPeriodTo(_booked, d, period.isEmpty ? 'full_day' : period);
          }
        }
      }

      if (mounted) setState(() {});
    } catch (_) {
      _showSnack('تعذر تحميل جدول التوفر.');
    } finally {
      if (mounted) setState(() => _availabilityLoading = false);
    }
  }

  // =========================
  // DB: Load bookings for host (pending + confirmed)
  // الحل النهائي: بدون الاعتماد على VIEW
  // Pending من booking_holds
  // Confirmed من bookings
  // =========================
  Future<void> _loadBookingsForHost() async {
    final uid = _userId;
    if (uid == null) return;

    if (_bookingsLoading) return;

    setState(() => _bookingsLoading = true);

    try {
      print('MY VILLAS COUNT: ${_villas.length}');
      print('MY VILLAS IDS: ${_villas.map((v) => v.id).toList()}');

      _pending.clear();
      _confirmed.clear();

      // هاي أهم نقطة: نحدد شاليهات الهوست من اللي محملينهم من جدول villas
      final myVillaIds =
          _villas.map((v) => v.id).where((id) => id.isNotEmpty).toList();
      if (myVillaIds.isEmpty) {
        if (mounted) setState(() {});
        return;
      }

      String? selected = _selectedVillaId;

      // أمان: إذا لأي سبب selected مش من شاليهات الهوست، اعتبره "كل شاليهاتك"
      if (selected != null && !myVillaIds.contains(selected)) {
        selected = null;
      }

      // ============ 1) Pending (booking_holds) ============
      try {
        var qHolds = _sb
            .from('booking_holds')
            .select(
              'id, villa_id, guest_id, booking_date, start_date, end_date, period, status, expires_at, created_at, '
              'decided_at, decided_by, rejection_reason, '
              'guest_first_name, guest_last_name, guest_email, guest_phone, '
              'total_amount, payment_method',
            )
            .eq('status', 'pending');

        if (selected != null) {
          qHolds = qHolds.eq('villa_id', selected);
        } else {
          qHolds = qHolds.inFilter('villa_id', myVillaIds);
        }

        qHolds.order('created_at', ascending: false);

        final holdsRes = await qHolds;

        debugPrint(
            'HOST uid=$_userId selected=$selected villas=${myVillaIds.length}');
        debugPrint('HOLDS len=${holdsRes is List ? holdsRes.length : -1}');

        if (holdsRes is List) {
          for (final r in holdsRes) {
            if (r is! Map) continue;
            final m = Map<String, dynamic>.from(r as Map);

            final vid = (m['villa_id'] ?? '').toString();
            final vName = _villas
                .firstWhere(
                  (v) => v.id == vid,
                  orElse: () => const _HostVilla(id: '', name: ''),
                )
                .name;

            final card = _HostBookingCard.fromHoldMap(
              m,
              villaNameOverride: vName,
              guestFirstOverride: (m['guest_first_name'] ?? '').toString(),
              guestLastOverride: (m['guest_last_name'] ?? '').toString(),
              guestPhoneOverride: (m['guest_phone'] ?? '').toString(),
              guestEmailOverride: (m['guest_email'] ?? '').toString(),
            );

            if (card.status.trim().toLowerCase() == 'pending') {
              _pending.add(card);
            }
          }
        }
      } catch (e) {
        _showDbError(e, prefix: 'HOLDS load failed');
      }

      // ============ 2) Confirmed (bookings) ============
      try {
        final base = _sb
            .from('bookings')
            .select(
              'id, villa_id, guest_id, user_id, start_date, end_date, period, total_amount, status, created_at, '
              'payment_method, '
              'guest_first_name, guest_last_name, guest_phone, guest_email',
            )
            .eq('status', 'confirmed');

        final q = (selected != null
                ? base.eq('villa_id', selected)
                : base.inFilter('villa_id', myVillaIds))
            .order('created_at', ascending: false);

        final bookingsRes = await q;

        if (bookingsRes is List) {
          for (final r in bookingsRes) {
            if (r is! Map) continue;
            final m = Map<String, dynamic>.from(r as Map);

            final vid = (m['villa_id'] ?? '').toString();
            final vName = _villas
                .firstWhere(
                  (v) => v.id == vid,
                  orElse: () => const _HostVilla(id: '', name: ''),
                )
                .name;

            final card = _HostBookingCard.fromBookingMap(
              m,
              villaNameOverride: vName,
              guestFirstOverride: (m['guest_first_name'] ?? '').toString(),
              guestLastOverride: (m['guest_last_name'] ?? '').toString(),
              guestPhoneOverride: (m['guest_phone'] ?? '').toString(),
              guestEmailOverride: (m['guest_email'] ?? '').toString(),
            );

            if (card.status.trim().toLowerCase() == 'confirmed') {
              _confirmed.add(card);
            }
          }
        }
      } catch (e) {
        _showDbError(e, prefix: 'BOOKINGS load failed');
      }

      if (mounted) setState(() {});
    } catch (_) {
      _showSnack('تعذر تحميل الحجوزات.');
    } finally {
      if (mounted) setState(() => _bookingsLoading = false);
    }
  }

  // =========================
  // DB: Confirm / Reject
  // Pending = booking_holds
  // Confirm: insert into bookings + delete hold
  // Reject: delete hold
  // =========================
  Future<void> _confirmBooking(_HostBookingCard b) async {
    if (!b.isHold) return;

    try {
      await _sb.rpc('rpc_confirm_hold', params: {
        'p_hold_id': b.id,
      });

      await _refreshAll();
      _showSnack('تم تأكيد الحجز.');
    } catch (e) {
      _showDbError(e, prefix: 'تعذر تأكيد الحجز');
    }
  }

  Future<void> _rejectBooking(_HostBookingCard b) async {
    if (!b.isHold) return;

    try {
      await _sb.rpc('rpc_reject_hold', params: {
        'p_hold_id': b.id,
        'p_reason': null,
      });

      await _refreshAll();
      _showSnack('تم رفض الحجز.');
    } catch (e) {
      _showDbError(e, prefix: 'تعذر رفض الحجز');
    }
  }

  // =========================
  // DB: Toggle block in villa_blocks
  // وجود سجل = مغلق، حذف السجل = مفتوح
  // =========================
  Future<void> _toggleBlockDb(DateTime d, _Slot slot) async {
    final villaId = (_selectedVillaId ?? '').trim();
    if (villaId.isEmpty) return;

    final day = _dateOnly(d);
    final dayStr = _fmtDate(day);

    String periodForSlot(_Slot s) {
      if (s == _Slot.morning) return 'morning';
      if (s == _Slot.evening) return 'evening';
      return 'full_day';
    }

    final period = periodForSlot(slot);

    // حماية: إذا محجوز لا تخليه يتسكر/يفتح من هون
    final booked = _isBookedSlot(day, slot) ||
        (slot == _Slot.full &&
            (_isBookedSlot(day, _Slot.morning) ||
                _isBookedSlot(day, _Slot.evening)));
    if (booked) {
      _showSnack('هذا الوقت محجوز ولا يمكن فتحه/إغلاقه من هنا.');
      return;
    }

    try {
      // إذا بدنا "full": نتأكد ما يكون في morning/evening blocks متفرقات
      if (slot == _Slot.full) {
        // هل في full موجود؟
        final fullRow = await _sb
            .from('villa_blocks')
            .select('id')
            .eq('villa_id', villaId)
            .eq('day', dayStr)
            .eq('period', 'full_day')
            .limit(1)
            .maybeSingle();

        final hasFull = fullRow != null && (fullRow['id'] != null);

        if (hasFull) {
          await _sb.from('villa_blocks').delete().eq('id', fullRow['id']);
        } else {
          // احذف morning/evening لو موجودات
          await _sb
              .from('villa_blocks')
              .delete()
              .eq('villa_id', villaId)
              .eq('day', dayStr)
              .inFilter('period', ['morning', 'evening']);

          await _sb.from('villa_blocks').insert({
            'villa_id': villaId,
            'day': dayStr,
            'period': 'full_day',
          });
        }

        await _loadAvailabilityForCurrentMonth();
        return;
      }

      // إذا في full block موجود، لازم يفتحه أول
      final fullExists = await _sb
          .from('villa_blocks')
          .select('id')
          .eq('villa_id', villaId)
          .eq('day', dayStr)
          .eq('period', 'full_day')
          .limit(1)
          .maybeSingle();

      final hasFull = fullExists != null && (fullExists['id'] != null);
      if (hasFull) {
        _showSnack('اليوم مغلق كامل. افتح الإغلاق الكامل أولاً.');
        return;
      }

      // Toggle morning/evening
      final existing = await _sb
          .from('villa_blocks')
          .select('id')
          .eq('villa_id', villaId)
          .eq('day', dayStr)
          .eq('period', period)
          .limit(1)
          .maybeSingle();

      final has = existing != null && (existing['id'] != null);

      if (has) {
        await _sb.from('villa_blocks').delete().eq('id', existing['id']);
      } else {
        await _sb.from('villa_blocks').insert({
          'villa_id': villaId,
          'day': dayStr,
          'period': period,
        });
      }

      await _loadAvailabilityForCurrentMonth();
    } catch (e) {
      _showDbError(e, prefix: 'فشل حفظ الإغلاق');
    }
  }

  // =========================
  // Bottom sheet day control
  // =========================
  void _openDaySheet(DateTime d) {
    final villaId = _selectedVillaId;
    if (villaId == null) return;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final day = _dateOnly(d);

        final bookedMorning = _isBookedSlot(day, _Slot.morning);
        final bookedEvening = _isBookedSlot(day, _Slot.evening);
        final bookedFull =
            _isBookedSlot(day, _Slot.full) || (bookedMorning && bookedEvening);

        final blockedMorning = _isBlockedSlot(day, _Slot.morning);
        final blockedEvening = _isBlockedSlot(day, _Slot.evening);
        final blockedFull = _isBlockedSlot(day, _Slot.full);

        Widget row({
          required String title,
          required bool booked,
          required bool blocked,
          required VoidCallback onToggle,
        }) {
          final stateText = booked
              ? 'محجوز'
              : blocked
                  ? 'مغلق'
                  : 'متاح';

          final color = booked
              ? const Color(0xFFB91C1C)
              : blocked
                  ? const Color(0xFF9A3412)
                  : const Color(0xFF15803D);

          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$title - $stateText',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  height: 38,
                  child: OutlinedButton(
                    onPressed: booked ? null : onToggle,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      backgroundColor: Colors.white,
                    ),
                    child: Text(
                      blocked ? 'فتح' : 'إغلاق',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: _textDark,
                      ),
                    ),
                  ),
                ),
              ],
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
                  'إدارة اليوم: ${_weekdayAr(day)} - ${_fmtDate(day)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: _textDark,
                  ),
                ),
                const SizedBox(height: 12),
                row(
                  title: 'اليوم كامل',
                  booked: bookedFull,
                  blocked: blockedFull,
                  onToggle: () async {
                    Navigator.pop(sheetCtx);
                    await _toggleBlockDb(day, _Slot.full);
                  },
                ),
                row(
                  title: 'صباحية',
                  booked: bookedFull || bookedMorning,
                  blocked: blockedFull || blockedMorning,
                  onToggle: () async {
                    Navigator.pop(sheetCtx);
                    await _toggleBlockDb(day, _Slot.morning);
                  },
                ),
                row(
                  title: 'مسائية',
                  booked: bookedFull || bookedEvening,
                  blocked: blockedFull || blockedEvening,
                  onToggle: () async {
                    Navigator.pop(sheetCtx);
                    await _toggleBlockDb(day, _Slot.evening);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===== Month navigation =====
  List<DateTime> _daysInMonth(DateTime anchor) {
    final first = DateTime(anchor.year, anchor.month, 1);
    final last = DateTime(anchor.year, anchor.month + 1, 0);
    final count = last.day;
    return List.generate(count, (i) => _dateOnly(first.add(Duration(days: i))));
  }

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
    _loadAvailabilityForCurrentMonth();
  }

  void _nextMonth() {
    setState(() {
      _monthAnchor = DateTime(_monthAnchor.year, _monthAnchor.month + 1, 1);
    });
    _loadAvailabilityForCurrentMonth();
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

    _loadAvailabilityForCurrentMonth();
  }

  // =========================
  // UI helpers
  // =========================
  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  void _showDbError(Object e, {String prefix = 'DB Error'}) {
    if (e is PostgrestException) {
      final msg = [
        '$prefix:',
        (e.message).toString(),
        if ((e.details ?? '').toString().trim().isNotEmpty)
          'details: ${e.details}',
        if ((e.hint ?? '').toString().trim().isNotEmpty) 'hint: ${e.hint}',
        if ((e.code ?? '').toString().trim().isNotEmpty) 'code: ${e.code}',
      ].join('\n');
      _showSnack(msg);
      return;
    }
    _showSnack('$prefix: $e');
  }

  Widget _card(
      {required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      padding: padding,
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
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _primary.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: _primary, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: _textDark,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: const TextStyle(
                    fontSize: 12,
                    color: _muted,
                    fontWeight: FontWeight.w600,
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

  Widget _chipTab(String label, bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: active ? _primary.withOpacity(0.12) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: active ? _primary : _border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.w900,
          color: active ? _primary : _textDark,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _emptyState(String title, String subtitle) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              color: _textDark,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: const TextStyle(
              color: _muted,
              fontWeight: FontWeight.w700,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }

  // =========================
  // Tabs UI
  // =========================

  Widget _topSelectorCard() {
    final selectedVilla =
        _villas.where((v) => v.id == _selectedVillaId).toList();
    final selectedName = _selectedVillaId == null
        ? 'كل شاليهاتك'
        : (selectedVilla.isNotEmpty ? selectedVilla.first.name : 'اختر شاليه');

    return _card(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'اختيار الشاليه',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _textDark,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: _selectedVillaId,
                      isExpanded: true,
                      icon:
                          const Icon(Icons.keyboard_arrow_down, color: _muted),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            'كل شاليهاتك',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: _textDark,
                            ),
                          ),
                        ),
                        ..._villas.map(
                          (v) => DropdownMenuItem<String?>(
                            value: v.id,
                            child: Text(
                              v.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: _textDark,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: _loadingVillas
                          ? null
                          : (val) async {
                              setState(() {
                                _selectedVillaId = val;
                              });
                              await _refreshAll();
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'المحدد: $selectedName',
                        style: const TextStyle(
                          color: _muted,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_loadingVillas) ...[
                      const SizedBox(width: 10),
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabsBar() {
    // بدل TabBar التقليدي، نخليها Chips بروفيشنال
    return AnimatedBuilder(
      animation: _tabCtrl,
      builder: (_, __) {
        final idx = _tabCtrl.index;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() => _tabCtrl.index = 0),
              child: _chipTab('توفر الحجوزات', idx == 0),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() => _tabCtrl.index = 1),
              child: _chipTab('قيد الانتظار', idx == 1),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() => _tabCtrl.index = 2),
              child: _chipTab('المؤكدة', idx == 2),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () {
                final vid = (_selectedVillaId ?? '').trim();

                if (_selectedVillaId == null || vid.isEmpty) {
                  _showSnack('اختار شاليه أولاً لعرض التحليلات.');
                  return;
                }

                final villa = _villas.firstWhere(
                  (v) => v.id == vid,
                  orElse: () => const _HostVilla(id: '', name: ''),
                );

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Directionality(
                      textDirection: TextDirection.rtl,
                      child: Scaffold(
                        backgroundColor: _bg,
                        appBar: AppBar(
                          backgroundColor: Colors.white,
                          elevation: 0,
                          iconTheme: const IconThemeData(color: _textDark),
                          title: const Text(
                            'تحليلات الشاليه',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: _textDark,
                            ),
                          ),
                        ),
                        body: Padding(
                          padding: const EdgeInsets.all(18),
                          child: HostAnalyticsTab(
                            sb: _sb,
                            villaId: vid,
                            villaName:
                                villa.name.isEmpty ? 'شاليه' : villa.name,
                            primary: _primary,
                            bg: _bg,
                            textDark: _textDark,
                            muted: _muted,
                            border: _border,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: _chipTab('التحليلات', false),
            ),
          ],
        );
      },
    );
  }

  // =========================
  // Availability UI (جدول التوفر)
  // =========================
  Widget _availabilityTab() {
    final id = _selectedVillaId;

    if (_villas.isEmpty && !_loadingVillas) {
      return _emptyState(
        'لا يوجد شاليهات',
        'أضف شاليه أولاً حتى تبدأ بإدارة التوفر والحجوزات.',
      );
    }

    if (id == null) {
      return _emptyState(
        'التوفر يحتاج شاليه محدد',
        'جدول توفر الحجوزات لازم شاليه واحد. اختر شاليه من الأعلى.',
      );
    }

    final daysAll = _daysInMonth(_monthAnchor);

    // تاريخ واقعي: بالشهر الحالي اعرض من اليوم وطالع (بدون الماضي)
    final today = _dateOnly(DateTime.now());
    final isCurrentMonth =
        _monthAnchor.year == today.year && _monthAnchor.month == today.month;

    final days = isCurrentMonth
        ? daysAll.where((d) => !d.isBefore(today)).toList()
        : daysAll;

    Color pillBg(_SlotState s) {
      if (s == _SlotState.booked) return const Color(0xFFFEE2E2);
      if (s == _SlotState.blocked) return const Color(0xFFFFEDD5);
      return const Color(0xFFDCFCE7);
    }

    Color pillBorder(_SlotState s) {
      if (s == _SlotState.booked) return const Color(0xFFFCA5A5);
      if (s == _SlotState.blocked) return const Color(0xFFFDBA74);
      return const Color(0xFF86EFAC);
    }

    Color pillText(_SlotState s) {
      if (s == _SlotState.booked) return const Color(0xFFB91C1C);
      if (s == _SlotState.blocked) return const Color(0xFF9A3412);
      return const Color(0xFF15803D);
    }

    _SlotState stateOf(DateTime d, _Slot slot) {
      if (_isBookedSlot(d, slot)) return _SlotState.booked;
      if (_isBlockedSlot(d, slot)) return _SlotState.blocked;
      return _SlotState.available;
    }

    String dateLabel(DateTime d) => _fmtDate(d);

    Widget pill(String label, _SlotState s) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: pillBg(s),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: pillBorder(s)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 12,
            color: pillText(s),
          ),
        ),
      );
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.calendar_month_outlined,
            title: 'التوفر والحجوزات',
            hint:
                'اضغط على أي يوم لإدارة الإغلاق (صباحية/مسائية/يوم كامل). المحجوز لا يمكن تغييره من هنا.',
            trailing: _availabilityLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                height: 40,
                child: OutlinedButton(
                  onPressed: _prevMonth,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    backgroundColor: Colors.white,
                  ),
                  child: const Text(
                    'السابق',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: _textDark,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _pickMonth,
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _border),
                    ),
                    child: Text(
                      _monthTitleAr(_monthAnchor),
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: _textDark,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 40,
                child: OutlinedButton(
                  onPressed: _nextMonth,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    backgroundColor: Colors.white,
                  ),
                  child: const Text(
                    'التالي',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: _textDark,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _border),
            ),
            child: Text(
              isCurrentMonth
                  ? 'يعرض من اليوم وطالع بالشهر الحالي. الألوان: أخضر متاح - برتقالي مغلق - أحمر محجوز'
                  : 'الألوان: أخضر متاح - برتقالي مغلق - أحمر محجوز',
              style: const TextStyle(
                color: _muted,
                fontWeight: FontWeight.w700,
                height: 1.6,
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (days.isEmpty)
            _emptyState(
              'لا يوجد أيام للعرض',
              'هذا الشهر انتهى. انتقل للشهر التالي أو اختر شهر مختلف.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: days.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final d = days[i];
                final sMorning = stateOf(d, _Slot.morning);
                final sEvening = stateOf(d, _Slot.evening);
                final sFull = stateOf(d, _Slot.full);

                final fullLabel = sFull == _SlotState.booked
                    ? 'اليوم محجوز'
                    : sFull == _SlotState.blocked
                        ? 'اليوم مغلق'
                        : 'اليوم متاح';

                final isToday = _isToday(d);

                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _openDaySheet(d),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          isToday ? _primary.withOpacity(0.06) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isToday ? _primary.withOpacity(0.55) : _border,
                        width: isToday ? 1.2 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_weekdayAr(d)} - ${dateLabel(d)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: _textDark,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                fullLabel,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: _muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            pill('صباحية', sMorning),
                            pill('مسائية', sEvening),
                          ],
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.chevron_left, color: _muted),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // =========================
  // Pending / Confirmed tabs (DB)
  // =========================
  Widget _pendingTab() {
    if (_bookingsLoading) {
      return _card(
        child: Row(
          children: const [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text(
              'جاري تحميل الحجوزات...',
              style: TextStyle(fontWeight: FontWeight.w900, color: _textDark),
            ),
          ],
        ),
      );
    }

    if (_pending.isEmpty) {
      return _emptyState(
        'لا يوجد طلبات حالياً',
        'عند وصول طلبات حجز جديدة، ستظهر هنا مع أزرار قبول ورفض وتفاصيل كاملة.',
      );
    }

    return Column(
      children: _pending.map((b) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _bookingCard(
            b,
            isPending: true,
          ),
        );
      }).toList(),
    );
  }

  Widget _confirmedTab() {
    if (_bookingsLoading) {
      return _card(
        child: Row(
          children: const [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text(
              'جاري تحميل الحجوزات...',
              style: TextStyle(fontWeight: FontWeight.w900, color: _textDark),
            ),
          ],
        ),
      );
    }

    if (_confirmed.isEmpty) {
      return _emptyState(
        'لا يوجد حجوزات مؤكدة حالياً',
        'عند تأكيد الحجوزات ستظهر هنا مع إمكانية عرض التفاصيل لاحقاً.',
      );
    }

    return Column(
      children: _confirmed.map((b) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _bookingCard(
            b,
            isPending: false,
          ),
        );
      }).toList(),
    );
  }

  Widget _bookingCard(_HostBookingCard b, {required bool isPending}) {
    Color badgeBg() =>
        isPending ? const Color(0xFFFFEDD5) : const Color(0xFFDCFCE7);
    Color badgeBorder() =>
        isPending ? const Color(0xFFFDBA74) : const Color(0xFF86EFAC);
    Color badgeText() =>
        isPending ? const Color(0xFF9A3412) : const Color(0xFF15803D);

    String periodAr(String p) {
      final x = p.trim().toLowerCase();
      if (x == 'morning') return 'صباحية';
      if (x == 'evening') return 'مسائية';
      if (x == 'mixed') return 'صباحية + مسائية';
      return 'اليوم كامل';
    }

    String dateLabel() {
      if (b.startDate == null && b.endDate == null) return '-';
      final s = b.startDate ?? b.endDate!;
      final e = b.endDate ?? b.startDate!;
      if (_fmtDate(s) == _fmtDate(e))
        return '${_weekdayAr(s)} - ${_fmtDate(s)}';
      return '${_fmtDate(s)} → ${_fmtDate(e)}';
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  b.villaName.isEmpty ? 'شاليه' : b.villaName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _textDark,
                    fontSize: 15,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: badgeBg(),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: badgeBorder()),
                ),
                child: Text(
                  isPending ? 'قيد الانتظار' : 'مؤكد',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: badgeText(),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _infoLine('اسم الزبون:', b.guestName.isEmpty ? '-' : b.guestName),
          _infoLine('رقم الهاتف:', b.guestPhone.isEmpty ? '-' : b.guestPhone),
          _infoLine('الإيميل:', b.guestEmail.isEmpty ? '-' : b.guestEmail),
          _infoLine('التاريخ:', dateLabel()),
          _infoLine('الفترة:', periodAr(b.period)),
          _infoLine(
              'السعر:',
              b.totalAmount == null
                  ? '-'
                  : '${b.totalAmount!.toStringAsFixed(0)}'),
          const SizedBox(height: 12),
          if (isPending)
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: () => _rejectBooking(b),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFFCA5A5)),
                        backgroundColor: const Color(0xFFFEE2E2),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'رفض',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFB91C1C),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: ElevatedButton(
                      onPressed: () => _confirmBooking(b),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'تأكيد',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _infoLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text(
            k,
            style: const TextStyle(
              color: _muted,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.left,
              style: const TextStyle(
                color: _textDark,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _analyticsTab() {
    return _emptyState(
      'التحليلات',
      'هذه الصفحة سيتم تنفيذها لاحقاً: عدد الحجوزات، الإيرادات، الأيام الأكثر طلباً، ونسب الإشغال.',
    );
  }

  Widget _body() {
    return Column(
      children: [
        _topSelectorCard(),
        const SizedBox(height: 12),
        _tabsBar(),
        const SizedBox(height: 12),
        AnimatedBuilder(
          animation: _tabCtrl,
          builder: (_, __) {
            final idx = _tabCtrl.index;
            if (idx == 0) return _availabilityTab();
            if (idx == 1) return _pendingTab();
            if (idx == 2) return _confirmedTab();
            return _analyticsTab();
          },
        ),
        const SizedBox(height: 18),
      ],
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
          iconTheme: const IconThemeData(color: _textDark),
          title: const Text(
            'إدارة الحجوزات',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: _textDark,
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'تحديث',
              onPressed: _loadingVillas
                  ? null
                  : () async {
                      await _loadMyVillas();
                      _applyInitialSelection();
                      await _refreshAll();
                    },
              icon: const Icon(Icons.refresh, color: _textDark),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: () async {
            await _loadMyVillas();
            if (_selectedVillaId != null &&
                !_villas.any((v) => v.id == _selectedVillaId)) {
              setState(() => _selectedVillaId = null);
            }
            await _refreshAll();
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(18),
            child: _body(),
          ),
        ),
      ),
    );
  }
}

// =========================
// Types
// =========================
enum _Slot { morning, evening, full }

enum _SlotState { available, booked, blocked }

class _HostVilla {
  final String id;
  final String name;

  const _HostVilla({required this.id, required this.name});
}

class _HostBookingCard {
  final String id;
  final String status;

  final String villaId;
  final String villaName;

  final DateTime? startDate;
  final DateTime? endDate;

  final String period;
  final double? totalAmount;

  final String guestId;
  final String guestFirstName;
  final String guestLastName;
  final String guestPhone;
  final String guestEmail;

  final String paymentMethod;

  final bool isHold;

  String get guestName {
    final a = guestFirstName.trim();
    final b = guestLastName.trim();
    final x = ('$a $b').trim();
    return x;
  }

  _HostBookingCard({
    required this.id,
    required this.status,
    required this.villaId,
    required this.villaName,
    required this.startDate,
    required this.endDate,
    required this.period,
    required this.totalAmount,
    required this.guestId,
    required this.guestFirstName,
    required this.guestLastName,
    required this.guestPhone,
    required this.guestEmail,
    required this.paymentMethod,
    required this.isHold,
  });

  static double? _toDoubleOrNull(dynamic v) {
    if (v == null) return null;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is num) return v.toDouble();
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    return double.tryParse(s);
  }

  static DateTime? _toDateOnlyOrNull(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return DateTime(v.year, v.month, v.day);
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final dt = DateTime.tryParse(s);
    if (dt == null) return null;
    return DateTime(dt.year, dt.month, dt.day);
  }

  factory _HostBookingCard.fromHoldMap(
    Map m, {
    String? villaNameOverride,
    String? guestFirstOverride,
    String? guestLastOverride,
    String? guestPhoneOverride,
    String? guestEmailOverride,
  }) {
    return _HostBookingCard(
      id: (m['id'] ?? '').toString(),
      status: (m['status'] ?? 'pending').toString(),
      villaId: (m['villa_id'] ?? '').toString(),
      villaName: (villaNameOverride ?? '').toString(),
      startDate: _toDateOnlyOrNull(m['start_date']),
      endDate: _toDateOnlyOrNull(m['end_date']),
      period: (m['period'] ?? 'full_day').toString(),
      totalAmount: _toDoubleOrNull(m['total_amount']),
      guestId: (m['guest_id'] ?? '').toString(),
      guestFirstName: (guestFirstOverride ?? '').toString(),
      guestLastName: (guestLastOverride ?? '').toString(),
      guestPhone: (guestPhoneOverride ?? '').toString(),
      guestEmail: (guestEmailOverride ?? '').toString(),
      paymentMethod: (m['payment_method'] ?? '').toString(),
      isHold: true,
    );
  }

  factory _HostBookingCard.fromBookingMap(
    Map m, {
    String? villaNameOverride,
    String? guestFirstOverride,
    String? guestLastOverride,
    String? guestPhoneOverride,
    String? guestEmailOverride,
  }) {
    return _HostBookingCard(
      id: (m['id'] ?? '').toString(),
      status: (m['status'] ?? '').toString(),
      villaId: (m['villa_id'] ?? '').toString(),
      villaName: (villaNameOverride ?? '').toString(),
      startDate: _toDateOnlyOrNull(m['start_date']),
      endDate: _toDateOnlyOrNull(m['end_date']),
      period: (m['period'] ?? 'full_day').toString(),
      totalAmount: _toDoubleOrNull(m['total_amount']),
      guestId: (m['guest_id'] ?? m['user_id'] ?? '').toString(),
      guestFirstName: (guestFirstOverride ?? '').toString(),
      guestLastName: (guestLastOverride ?? '').toString(),
      guestPhone: (guestPhoneOverride ?? '').toString(),
      guestEmail: (guestEmailOverride ?? '').toString(),
      paymentMethod: (m['payment_method'] ?? '').toString(),
      isHold: false,
    );
  }
}
