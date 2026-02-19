import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CheckoutArgs {
  final String? villaId;

  final String villaName;
  final String location;
  final String imageUrl;

  final String date;
  final String periodLabel;

  // مجموع سعر الحجز (بدون رسوم/ضرائب)
  final double basePrice;

  // yyyy-mm-dd
  final List<String> bookingDates;

  // yyyy-mm-dd -> morning/evening/full
  final Map<String, String> periodByDate;

  const CheckoutArgs({
    this.villaId,
    required this.villaName,
    required this.location,
    required this.imageUrl,
    required this.date,
    required this.periodLabel,
    required this.basePrice,
    required this.bookingDates,
    this.periodByDate = const {},
  });
}

class CheckoutScreen extends StatefulWidget {
  final CheckoutArgs args;

  const CheckoutScreen({super.key, required this.args});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // ====== Supabase ======
  final SupabaseClient _sb = Supabase.instance.client;

  // ====== Guest Form Controllers ======
  final _formKey = GlobalKey<FormState>();

  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();

  // ====== UI State ======
  String _paymentMethod = 'cod'; // cod

  // For enabling button live
  bool _guestValid = false;

  bool _submitting = false;

  Color get _primary => const Color(0xFF6D4CF6);
  Color get _green => const Color(0xFF16A34A);

  @override
  void initState() {
    super.initState();

    for (final c in [
      _firstName,
      _lastName,
      _email,
      _phone,
      _address,
    ]) {
      c.addListener(_recalcValidity);
    }

    _paymentMethod = 'cod';
    _prefillFromProfile();
    _recalcValidity();
  }

  Future<void> _prefillFromProfile() async {
    final user = _sb.auth.currentUser;
    if (user == null) return;

    // email from auth
    _email.text = (user.email ?? '').trim();

    try {
      final prof = await _sb
          .from('profiles')
          .select('full_name, phone, address')
          .eq('id', user.id)
          .maybeSingle();

      if (prof != null) {
        final fullName = (prof['full_name'] ?? '').toString().trim();

        if (fullName.isNotEmpty) {
          final parts = fullName
              .split(RegExp(r'\s+'))
              .where((e) => e.trim().isNotEmpty)
              .toList();
          if (parts.isNotEmpty) {
            _firstName.text = parts.first;
            _lastName.text = parts.length > 1 ? parts.sublist(1).join(' ') : '';
          }
        }

        final phone = (prof['phone'] ?? '').toString().trim();
        if (phone.isNotEmpty) _phone.text = phone;

        final address = (prof['address'] ?? '').toString().trim();
        if (address.isNotEmpty) _address.text = address;
      }
    } catch (_) {
      // ignore: keep fields editable even if profile fetch fails
    } finally {
      _recalcValidity();
    }
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  void _recalcValidity() {
    final guestOk = _validateGuestSilently();

    if (!mounted) return;
    setState(() {
      _guestValid = guestOk;
    });
  }

  bool _validateGuestSilently() {
    if (_firstName.text.trim().isEmpty) return false;
    if (_lastName.text.trim().isEmpty) return false;
    if (!_isValidEmail(_email.text.trim())) return false;
    if (!_isValidPhone(_phone.text.trim())) return false;
    if (_address.text.trim().isEmpty) return false;
    return true;
  }

  // ====== totals (service/tax = 0) ======
  double get _subTotal => widget.args.basePrice;
  double get _serviceFee => 0;
  double get _tax => 0;
  double get _total => _round2(_subTotal + _serviceFee + _tax);

  double _round2(double v) => double.parse(v.toStringAsFixed(2));
  String _money(double v) => v.toStringAsFixed(v % 1 == 0 ? 0 : 2);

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
        borderSide: BorderSide(color: _primary, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.4),
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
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

  Widget _summaryLine(String k, String v, {Color? valueColor, FontWeight? fw}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              k,
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Text(
            v,
            style: TextStyle(
              color: valueColor ?? const Color(0xFF111827),
              fontWeight: fw ?? FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  bool get _canSubmit {
    if (_submitting) return false;
    if (!_guestValid) return false;
    return true;
  }

  String _periodCodeFromLabel(String label) {
    final t = label.replaceAll('أ', 'ا').replaceAll('إ', 'ا').trim();
    if (t.contains('صباح')) return 'morning';
    if (t.contains('مساء')) return 'evening';
    if (t.contains('كامل') || t.contains('24')) return 'full_day';
    return 'full_day';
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

  bool _isConflict(String existingPeriod, String newPeriod) {
    final e = existingPeriod.trim().toLowerCase();
    final n = newPeriod.trim().toLowerCase();

    final ex =
        (e == 'morning' || e == 'evening' || e == 'full_day') ? e : 'full_day';
    final nn =
        (n == 'morning' || n == 'evening' || n == 'full_day') ? n : 'full_day';

    if (ex == 'full_day') return true;
    if (nn == 'full_day') return true;

    return ex == nn;
  }

  Future<void> _submit() async {
    if (_submitting) return;

    final guestOk = _formKey.currentState?.validate() ?? false;
    if (!guestOk) {
      _scrollToTopSnack('تأكد من تعبئة بيانات الضيف بشكل صحيح.');
      return;
    }

    final villaId = (widget.args.villaId ?? '').trim();
    if (villaId.isEmpty) {
      _scrollToTopSnack('مفقود villaId.');
      return;
    }

    final user = _sb.auth.currentUser;
    if (user == null) {
      _scrollToTopSnack('لازم تسجل دخول قبل ما تكمل الحجز.');
      return;
    }

    final dateStrings = widget.args.bookingDates
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    if (dateStrings.isEmpty) {
      _scrollToTopSnack('ما في تواريخ للحجز.');
      return;
    }

    setState(() => _submitting = true);

    try {
      final expiresAt =
          DateTime.now().add(const Duration(hours: 1)).toIso8601String();

      final guestPayload = <String, dynamic>{
        'guest_first_name': _firstName.text.trim(),
        'guest_last_name': _lastName.text.trim(),
        'guest_email': _email.text.trim(),
        'guest_phone': _phone.text.trim(),
        'guest_address': _address.text.trim(),
      };

      final fallbackPeriod = _periodCodeFromLabel(widget.args.periodLabel);

      final rows = <Map<String, dynamic>>[];
      for (final d in dateStrings) {
        String period = (widget.args.periodByDate[d] ?? fallbackPeriod).trim();

        if (period.isEmpty) {
          period = 'full_day';
        }

        // 🔥 أهم سطر
        if (period == 'full') {
          period = 'full_day';
        }

        rows.add({
          'villa_id': villaId,
          'user_id': user.id,
          'guest_id': user.id,
          'status': 'pending',
          'period': period.isEmpty ? 'full_day' : period,
          'booking_date': d,
          'start_date': d,
          'end_date': d,
          'expires_at': expiresAt,
          'total_amount': _subTotal,
          'payment_method': _paymentMethod, // 'cod'
          'created_at': DateTime.now().toIso8601String(),
          ...guestPayload,
        });
      }

      await _sb.from('booking_holds').insert(rows);

      if (!mounted) return;

      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('تم إرسال الطلب'),
          content: const Text(
            'تم إرسال طلبك إلى المضيف لتأكيد طلبك يرجى دفع عربون ستصلك اشعار بطريقة الدفع يرجى دفع العربون قبل 4 ساعات',
          ),
          actions: [
            TextButton(
              onPressed: () {
                final messenger = ScaffoldMessenger.of(context);
                messenger.clearSnackBars();
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('تم إرسال طلب الحجز'),
                    duration: Duration(seconds: 2),
                  ),
                );
                Navigator.pop(context);
                Navigator.of(context)
                    .pushNamedAndRemoveUntil('/', (route) => false);
              },
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _scrollToTopSnack('صار خطأ بالحفظ: ${e.toString()}');
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  void _scrollToTopSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final user = _sb.auth.currentUser;
    if (user == null) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFFF8F9FB),
          appBar: AppBar(
            backgroundColor: Colors.white,
            elevation: 0,
            title: const Text(
              'إكمال الحجز',
              style: TextStyle(
                color: Color(0xFF0B2A4A),
                fontWeight: FontWeight.w900,
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: _submitting ? null : () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_forward, size: 18),
                label: const Text(
                  'رجوع',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: const Center(
            child: Text(
              'لازم تسجل دخول عشان تقدر تحجز',
              style: TextStyle(
                color: Color(0xFF0B2A4A),
                fontWeight: FontWeight.w900,
                fontSize: 16,
              ),
            ),
          ),
        ),
      );
    }

    final w = MediaQuery.of(context).size.width;
    final isWide = w >= 980;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8F9FB),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'إكمال الحجز',
            style: TextStyle(
              color: Color(0xFF0B2A4A),
              fontWeight: FontWeight.w900,
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: _submitting ? null : () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: const Text(
                'رجوع',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          children: [
            Center(
              child: Column(
                children: const [
                  SizedBox(height: 6),
                  Text(
                    'إكمال الحجز',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0B2A4A),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'راجع تفاصيلك لتأكيد الحجز',
                    style: TextStyle(
                      color: Color(0xFF6B7280),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            isWide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 360, child: _bookingSummaryCard()),
                      const SizedBox(width: 18),
                      Expanded(child: _rightFormArea()),
                    ],
                  )
                : Column(
                    children: [
                      _bookingSummaryCard(),
                      const SizedBox(height: 18),
                      _rightFormArea(),
                    ],
                  ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _bookingSummaryCard() {
    return _card(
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
          const SizedBox(height: 12),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 70,
                  height: 70,
                  color: Colors.black12,
                  child: Image.network(
                    widget.args.imageUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Center(
                      child: Icon(Icons.image_not_supported),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.args.villaName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF111827),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.args.location,
                      style: const TextStyle(
                        color: Color(0xFF6B7280),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(),
          _summaryLine('التاريخ', widget.args.date),
          _summaryLine('الفترة', widget.args.periodLabel),
          const Divider(),
          _summaryLine('المجموع الفرعي', _money(_subTotal)),
          _summaryLine('رسوم الخدمة', _money(_serviceFee)),
          _summaryLine('الضرائب', _money(_tax)),
          const Divider(),
          _summaryLine(
            'المجموع',
            _money(_total),
            valueColor: _green,
          ),
        ],
      ),
    );
  }

  Widget _rightFormArea() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'معلومات الضيف',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0B2A4A),
                ),
              ),
              const SizedBox(height: 14),
              Form(
                key: _formKey,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _firstName,
                            decoration: _inputDec(hint: '* الاسم الأول'),
                            validator: (v) {
                              if ((v ?? '').trim().isEmpty) {
                                return 'الاسم الأول مطلوب';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _lastName,
                            decoration: _inputDec(hint: '* اسم العائلة'),
                            validator: (v) {
                              if ((v ?? '').trim().isEmpty) {
                                return 'اسم العائلة مطلوب';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _phone,
                            keyboardType: TextInputType.phone,
                            decoration: _inputDec(hint: '* رقم الهاتف'),
                            validator: (v) {
                              final t = (v ?? '').trim();
                              if (t.isEmpty) return 'رقم الهاتف مطلوب';
                              if (!_isValidPhone(t)) {
                                return 'رقم الهاتف غير صحيح';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _email,
                            keyboardType: TextInputType.emailAddress,
                            decoration: _inputDec(hint: '* البريد الإلكتروني'),
                            validator: (v) {
                              final t = (v ?? '').trim();
                              if (t.isEmpty) return 'البريد الإلكتروني مطلوب';
                              if (!_isValidEmail(t)) {
                                return 'البريد الإلكتروني غير صحيح';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _address,
                      decoration: _inputDec(hint: '* العنوان'),
                      validator: (v) {
                        if ((v ?? '').trim().isEmpty) {
                          return 'العنوان مطلوب';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 52,
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _canSubmit ? _submit : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _green,
                          disabledBackgroundColor: const Color(0xFFBFC4CA),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white),
                                ),
                              )
                            : Text(
                                'تأكيد الحجز - ${_money(_total)}',
                                style: const TextStyle(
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
          ),
        ),
      ],
    );
  }

  bool _isValidEmail(String v) {
    final r = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
    return r.hasMatch(v);
  }

  bool _isValidPhone(String v) {
    final digits = v.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 9 || digits.length > 15) return false;
    return true;
  }
}
