import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();

  final _fullName = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _obscurePass = true;
  bool _obscureConfirm = true;
  bool _isFormValid = false;

  bool _loading = false;
  bool _submitted = false;

  String _role = 'guest'; // guest | host

  SupabaseClient get _sb => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _fullName.addListener(_checkForm);
    _phone.addListener(_checkForm);
    _email.addListener(_checkForm);
    _address.addListener(_checkForm);
    _password.addListener(_checkForm);
    _confirmPassword.addListener(_checkForm);
  }

  @override
  void dispose() {
    _fullName.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  void _checkForm() {
    if (!_submitted) return;

    final valid = _formKey.currentState?.validate() ?? false;
    if (valid != _isFormValid) {
      setState(() => _isFormValid = valid);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  InputDecoration _dec(String hint) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: Theme.of(context).colorScheme.primary,
          width: 1.4,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.4),
      ),
    );
  }

  Future<void> _register() async {
    if (_loading) return;

    setState(() {
      _submitted = true;
    });

    final ok = _formKey.currentState?.validate() ?? false;

    setState(() {
      _isFormValid = ok;
    });

    if (!ok) {
      _snack('تأكد من البيانات');
      return;
    }

    setState(() => _loading = true);

    try {
      final email = _email.text.trim();
      final password = _password.text;
      final fullName = _fullName.text.trim();
      final phone = _phone.text.trim();
      final address = _address.text.trim();

      final res = await _sb.auth.signUp(
        email: email,
        password: password,
        data: {
          'full_name': fullName,
          'phone': phone,
          'address': address,
          'role': _role, // guest | host
        },
      );

      final session = res.session;
      final user = res.user;

      if (user == null) {
        _snack('صار خطأ بالتسجيل، جرّب مرة ثانية');
        return;
      }

      if (session == null) {
        _snack('تم إنشاء الحساب. افحص بريدك لتأكيد الإيميل ثم سجل دخول');
      } else {
        if (_role == 'host') {
          _snack('تم إنشاء حساب مضيف بنجاح');
        } else {
          _snack('تم إنشاء حساب زائر بنجاح');
        }
      }

      if (!mounted) return;

      setState(() {
        _submitted = false;
        _isFormValid = false;
      });

      _formKey.currentState?.reset();

      _password.clear();
      _confirmPassword.clear();

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } on AuthException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('صار خطأ غير متوقع، جرّب مرة ثانية');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF5F6F8),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 18,
                        offset: Offset(0, 10),
                      )
                    ],
                  ),
                  child: Form(
                    key: _formKey,
                    autovalidateMode: _submitted
                        ? AutovalidateMode.onUserInteraction
                        : AutovalidateMode.disabled,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'إنشاء حساب جديد',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B2A4A),
                          ),
                        ),
                        const SizedBox(height: 18),
                        TextFormField(
                          controller: _fullName,
                          decoration: _dec('الاسم الكامل'),
                          textInputAction: TextInputAction.next,
                          validator: (v) => v == null || v.trim().length < 3
                              ? 'أدخل اسم صحيح'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _phone,
                          keyboardType: TextInputType.phone,
                          decoration: _dec('رقم الهاتف'),
                          textInputAction: TextInputAction.next,
                          validator: (v) {
                            final val = (v ?? '').trim();
                            if (val.length < 9) return 'رقم هاتف غير صحيح';
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          decoration: _dec('البريد الإلكتروني'),
                          textInputAction: TextInputAction.next,
                          validator: (v) => v != null &&
                                  RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$')
                                      .hasMatch(v.trim())
                              ? null
                              : 'بريد إلكتروني غير صالح',
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _address,
                          decoration: _dec('العنوان (اختياري)'),
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          obscureText: _obscurePass,
                          decoration: _dec('كلمة المرور').copyWith(
                            suffixIcon: TextButton(
                              onPressed: () =>
                                  setState(() => _obscurePass = !_obscurePass),
                              child: Text(
                                _obscurePass ? 'إظهار' : 'إخفاء',
                                style: TextStyle(
                                  color: primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          textInputAction: TextInputAction.next,
                          validator: (v) => (v != null && v.length >= 6)
                              ? null
                              : 'كلمة المرور ضعيفة',
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _confirmPassword,
                          obscureText: _obscureConfirm,
                          decoration: _dec('تأكيد كلمة المرور').copyWith(
                            suffixIcon: TextButton(
                              onPressed: () => setState(
                                  () => _obscureConfirm = !_obscureConfirm),
                              child: Text(
                                _obscureConfirm ? 'إظهار' : 'إخفاء',
                                style: TextStyle(
                                  color: primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          textInputAction: TextInputAction.done,
                          validator: (v) => (v == _password.text)
                              ? null
                              : 'كلمتا المرور غير متطابقتين',
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: RadioListTile<String>(
                                value: 'guest',
                                groupValue: _role,
                                onChanged: _loading
                                    ? null
                                    : (v) => setState(() => _role = v!),
                                title: const Text('تسجيل كضيف'),
                              ),
                            ),
                            Expanded(
                              child: RadioListTile<String>(
                                value: 'host',
                                groupValue: _role,
                                onChanged: _loading
                                    ? null
                                    : (v) => setState(() => _role = v!),
                                title: const Text('تسجيل كمضيف'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton(
                            onPressed: !_loading ? _register : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primary,
                              disabledBackgroundColor: primary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                const Text(
                                  'تسجيل',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                                if (_loading)
                                  const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.6,
                                      color: Colors.white,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'لديك حساب بالفعل؟ ',
                              style: TextStyle(
                                color: Color(0xFF6B7280),
                                fontSize: 14,
                              ),
                            ),
                            GestureDetector(
                              onTap: () {
                                Navigator.pushAndRemoveUntil(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const LoginScreen(),
                                  ),
                                  (_) => false,
                                );
                              },
                              child: Text(
                                'تسجيل الدخول',
                                style: TextStyle(
                                  color: primary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
