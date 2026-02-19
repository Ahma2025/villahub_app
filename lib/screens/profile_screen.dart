import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:postgrest/postgrest.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'login_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

enum _ProfileTab { personal, security }

class _ProfileScreenState extends State<ProfileScreen> {
  // ========= Supabase =========
  SupabaseClient get _sb => Supabase.instance.client;

  // ========= UI =========
  _ProfileTab _tab = _ProfileTab.personal;

  Color get _bg => const Color(0xFFF8F9FB);
  Color get _card => Colors.white;
  Color get _primary => const Color(0xFF2563EB);
  Color get _muted => const Color(0xFF6B7280);
  Color get _text => const Color(0xFF0B2A4A);

  // ========= Personal Data =========
  final _personalKey = GlobalKey<FormState>();
  bool _personalEdit = false;

  final _name = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();

  // Host bank fields
  final _bankName = TextEditingController();
  final _bankAccountNumber = TextEditingController();

  // Host deposit amount
  final _depositAmount = TextEditingController();

  bool _loadingProfile = true;
  bool _savingProfile = false;

  // role + avatar
  String _role = 'guest';
  String? _avatarPath;
  String? _avatarSignedUrl;
  bool _uploadingAvatar = false;

  // ========= Security =========
  final _securityKey = GlobalKey<FormState>();
  bool _ob1 = true, _ob2 = true, _ob3 = true;
  final _currentPass = TextEditingController();
  final _newPass = TextEditingController();
  final _confirmPass = TextEditingController();

  bool _savingPassword = false;

  // ========= Logout =========
  bool _loggingOut = false;

  // ========= Delete Account =========
  bool _deletingAccount = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final user = _sb.auth.currentUser;
    if (user == null) {
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
      return;
    }

    await _loadProfile();
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _email.dispose();
    _phone.dispose();
    _address.dispose();

    _bankName.dispose();
    _bankAccountNumber.dispose();
    _depositAmount.dispose();

    _currentPass.dispose();
    _newPass.dispose();
    _confirmPass.dispose();

    super.dispose();
  }

  // ========= Helpers =========
  InputDecoration _dec(String hint, {Widget? suffix}) {
    return InputDecoration(
      hintText: hint,
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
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
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.4),
      ),
    );
  }

  Widget _cardBox({required Widget child, EdgeInsets? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 16,
            offset: Offset(0, 10),
          )
        ],
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: child,
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  bool get _isHost => _role.trim().toLowerCase() == 'host';

  // ========= Privacy Policy =========
  Future<void> _openPrivacyPolicy() async {
    final url =
        Uri.parse('https://ahma2025.github.io/villahub-privacy-policy/');
    try {
      final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!ok) _toast('تعذر فتح رابط سياسة الخصوصية');
    } catch (_) {
      _toast('تعذر فتح رابط سياسة الخصوصية');
    }
  }

  // ========= Avatar =========
  Future<void> _refreshAvatarUrl() async {
    final p = _avatarPath;
    if (p == null || p.trim().isEmpty) {
      if (mounted) setState(() => _avatarSignedUrl = null);
      return;
    }

    try {
      final signed =
          await _sb.storage.from('avatars').createSignedUrl(p, 60 * 60);
      if (!mounted) return;
      setState(() => _avatarSignedUrl = signed);
    } catch (_) {
      if (!mounted) return;
      setState(() => _avatarSignedUrl = null);
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_uploadingAvatar) return;

    final user = _sb.auth.currentUser;
    if (user == null) {
      _toast('انتهت الجلسة، سجل دخول من جديد');
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
      return;
    }

    try {
      final picker = ImagePicker();
      final x = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 900,
        imageQuality: 85,
      );
      if (x == null) return;

      setState(() => _uploadingAvatar = true);

      final bytes = await x.readAsBytes();
      if (bytes.isEmpty) {
        _toast('فشل اختيار الصورة');
        return;
      }

      final path = '${user.id}/avatar.jpg';

      await _sb.storage.from('avatars').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );

      await _sb.from('profiles').update({
        'avatar_path': path,
      }).eq('id', user.id);

      _avatarPath = path;
      await _refreshAvatarUrl();

      _toast('تم تحديث الصورة');
      if (mounted) setState(() {});
    } on StorageException catch (e) {
      _toast(e.message);
    } on PostgrestException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('صار خطأ أثناء رفع الصورة');
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  // ========= DB: Load Profile =========
  Future<void> _loadProfile() async {
    setState(() => _loadingProfile = true);

    try {
      final user = _sb.auth.currentUser;
      if (user == null) {
        if (!mounted) return;
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (_) => false,
        );
        return;
      }

      // email from auth
      _email.text = user.email ?? '';

      // profile row
      final profile = await _sb
          .from('profiles')
          .select(
            'full_name,username,phone,address,role,bank_name,bank_account_number,deposit_amount,avatar_path',
          )
          .eq('id', user.id)
          .maybeSingle();

      _name.text = (profile?['full_name'] ?? '').toString();
      _username.text = (profile?['username'] ?? '').toString();
      _phone.text = (profile?['phone'] ?? '').toString();
      _address.text = (profile?['address'] ?? '').toString();

      _role = (profile?['role'] ?? 'guest').toString();

      _bankName.text = (profile?['bank_name'] ?? '').toString();
      _bankAccountNumber.text =
          (profile?['bank_account_number'] ?? '').toString();

      final dep = profile?['deposit_amount'];
      if (dep == null) {
        _depositAmount.text = '200';
      } else {
        _depositAmount.text = dep.toString();
        if (_depositAmount.text.trim().isEmpty) _depositAmount.text = '200';
      }

      _avatarPath = (profile?['avatar_path'] ?? '').toString().trim();
      if (_avatarPath != null && _avatarPath!.isEmpty) _avatarPath = null;

      await _refreshAvatarUrl();
    } catch (_) {
      _toast('صار خطأ بتحميل البيانات');
    } finally {
      if (mounted) setState(() => _loadingProfile = false);
    }
  }

  // ========= DB: Save Profile =========
  Future<void> _savePersonal() async {
    if (_savingProfile) return;

    final ok = _personalKey.currentState?.validate() ?? false;
    if (!ok) return;

    final user = _sb.auth.currentUser;
    if (user == null) {
      _toast('انتهت الجلسة، سجل دخول من جديد');
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
      return;
    }

    setState(() => _savingProfile = true);

    try {
      final payload = <String, dynamic>{
        'full_name': _name.text.trim(),
        'username': _username.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
      };

      if (_isHost) {
        payload['bank_name'] = _bankName.text.trim();
        payload['bank_account_number'] = _bankAccountNumber.text.trim();

        final dep = int.tryParse(_depositAmount.text.trim()) ?? 200;
        payload['deposit_amount'] = dep <= 0 ? 200 : dep;
      }

      await _sb.from('profiles').update(payload).eq('id', user.id);

      if (!mounted) return;
      setState(() => _personalEdit = false);
      _toast('تم حفظ البيانات');
    } on PostgrestException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('صار خطأ أثناء الحفظ');
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  // ========= Auth: Logout =========
  Future<void> _logout() async {
    if (_loggingOut) return;

    setState(() => _loggingOut = true);

    try {
      final user = _sb.auth.currentUser;
      if (user != null) {
        final fcmToken = await FirebaseMessaging.instance.getToken();
        if (fcmToken != null && fcmToken.isNotEmpty) {
          await _sb
              .from('device_tokens')
              .update({'is_active': false})
              .eq('user_id', user.id)
              .eq('token', fcmToken);
        }
      }

      await _sb.auth.signOut();

      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } on AuthException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast(e.toString());
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  // ========= Auth: Change Password =========
  Future<void> _savePassword() async {
    if (_savingPassword) return;

    final ok = _securityKey.currentState?.validate() ?? false;
    if (!ok) return;

    setState(() => _savingPassword = true);

    try {
      await _sb.auth.updateUser(
        UserAttributes(password: _newPass.text.trim()),
      );

      _currentPass.clear();
      _newPass.clear();
      _confirmPass.clear();

      _toast('تم تغيير كلمة المرور');
    } on AuthException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('صار خطأ أثناء تغيير كلمة المرور');
    } finally {
      if (mounted) setState(() => _savingPassword = false);
    }
  }

  // ========= Delete Account (requires backend) =========
  Future<void> _deleteAccount() async {
    if (_deletingAccount) return;

    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('تأكيد حذف الحساب'),
          content: const Text(
            'تحذير: هذا الإجراء لا يمكن التراجع عنه.\nسيتم حذف حسابك وجميع بياناتك نهائياً.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFB91C1C),
                elevation: 0,
              ),
              child: const Text('حذف نهائي'),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    setState(() => _deletingAccount = true);

    try {
      await _sb.auth.refreshSession();

      final session = _sb.auth.currentSession;
      print(_sb.auth.currentSession?.accessToken);

      final accessToken = session?.accessToken ?? '';

      if (accessToken.isEmpty) {
        _toast('انتهت الجلسة، سجل دخول من جديد');
        return;
      }

      final res = await _sb.functions.invoke(
        'delete-account',
        headers: {
          'authorization': 'Bearer $accessToken',
        },
      );

      if (res.status != 200) {
        final msg = (res.data is Map && (res.data as Map).containsKey('error'))
            ? (res.data['error']?.toString() ?? 'فشل حذف الحساب')
            : 'فشل حذف الحساب';
        _toast(msg);
        return;
      }

      await _sb.auth.signOut();

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } catch (e) {
      _toast('فشل حذف الحساب: ${e.toString()}');
    } finally {
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  // ========= Layout =========
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final isWide = w >= 980;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: Text(
            'حسابي',
            style: TextStyle(
              color: _text,
              fontWeight: FontWeight.w900,
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => Navigator.pop(context),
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
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _mainArea()),
                          const SizedBox(width: 18),
                          SizedBox(width: 320, child: _sideMenu()),
                        ],
                      )
                    : Column(
                        children: [
                          _sideMenu(),
                          const SizedBox(height: 14),
                          _mainArea(),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sideMenu() {
    return _cardBox(
      child: Column(
        children: [
          _menuBtn(
            label: 'البيانات الشخصية',
            icon: Icons.person,
            active: _tab == _ProfileTab.personal,
            onTap: () => setState(() => _tab = _ProfileTab.personal),
          ),
          const SizedBox(height: 10),
          _menuBtn(
            label: 'إعدادات الحماية',
            icon: Icons.lock,
            active: _tab == _ProfileTab.security,
            onTap: () => setState(() => _tab = _ProfileTab.security),
          ),
        ],
      ),
    );
  }

  Widget _menuBtn({
    required String label,
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF1F5F9) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: Colors.black87),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mainArea() {
    switch (_tab) {
      case _ProfileTab.personal:
        return _personalView();
      case _ProfileTab.security:
        return _securityView();
    }
  }

  Widget _personalView() {
    if (_loadingProfile) {
      return _cardBox(
        child: const SizedBox(
          height: 220,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    'البيانات الشخصية',
                    style: TextStyle(
                      color: _text,
                      fontWeight: FontWeight.w900,
                      fontSize: 20,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: (_savingProfile || _uploadingAvatar)
                        ? null
                        : () => setState(() => _personalEdit = !_personalEdit),
                    child: Text(
                      _personalEdit ? 'إلغاء' : 'تعديل',
                      style: TextStyle(
                          fontWeight: FontWeight.w900, color: _primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Stack(
                    alignment: Alignment.bottomLeft,
                    children: [
                      CircleAvatar(
                        radius: 34,
                        backgroundColor: const Color(0xFFE5E7EB),
                        backgroundImage: (_avatarSignedUrl != null)
                            ? NetworkImage(_avatarSignedUrl!)
                            : null,
                        child: (_avatarSignedUrl == null)
                            ? const Icon(Icons.person,
                                size: 34, color: Colors.black54)
                            : null,
                      ),
                      Positioned(
                        left: 0,
                        bottom: 0,
                        child: InkWell(
                          onTap: (_uploadingAvatar || _savingProfile)
                              ? null
                              : _pickAndUploadAvatar,
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              border:
                                  Border.all(color: const Color(0xFFE5E7EB)),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x14000000),
                                  blurRadius: 10,
                                  offset: Offset(0, 6),
                                )
                              ],
                            ),
                            child: _uploadingAvatar
                                ? Padding(
                                    padding: const EdgeInsets.all(7),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: _primary,
                                    ),
                                  )
                                : const Icon(Icons.camera_alt_outlined,
                                    size: 18, color: Colors.black87),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _isHost ? 'حساب هوست' : 'حساب زبون',
                      style: TextStyle(
                        color: _muted,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Form(
                key: _personalKey,
                child: Column(
                  children: [
                    _rowField(
                      label: 'الاسم',
                      controller: _name,
                      enabled: _personalEdit && !_savingProfile,
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'الاسم مطلوب' : null,
                    ),
                    _rowField(
                      label: 'اسم المستخدم',
                      controller: _username,
                      enabled: _personalEdit && !_savingProfile,
                    ),
                    _rowField(
                      label: 'عنوان البريد الإلكتروني',
                      controller: _email,
                      enabled: false,
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return 'البريد مطلوب';
                        if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                            .hasMatch(t)) {
                          return 'البريد غير صحيح';
                        }
                        return null;
                      },
                    ),
                    _rowField(
                      label: 'رقم الهاتف',
                      controller: _phone,
                      enabled: _personalEdit && !_savingProfile,
                    ),
                    _rowField(
                      label: 'العنوان',
                      controller: _address,
                      enabled: _personalEdit && !_savingProfile,
                    ),
                    if (_isHost) ...[
                      const SizedBox(height: 6),
                      _rowField(
                        label: 'اسم البنك',
                        controller: _bankName,
                        enabled: _personalEdit && !_savingProfile,
                      ),
                      _rowField(
                        label: 'رقم الحساب البنكي',
                        controller: _bankAccountNumber,
                        enabled: _personalEdit && !_savingProfile,
                      ),
                      _rowField(
                        label: 'قيمة العربون (بالشيكل)',
                        controller: _depositAmount,
                        enabled: _personalEdit && !_savingProfile,
                        keyboardType: TextInputType.number,
                        validator: (v) {
                          final t = (v ?? '').trim();
                          if (t.isEmpty) return 'قيمة العربون مطلوبة';
                          final n = int.tryParse(t);
                          if (n == null) return 'أدخل رقم صحيح';
                          if (n <= 0) return 'لازم تكون أكبر من 0';
                          return null;
                        },
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (_personalEdit)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: 170,
                          height: 48,
                          child: ElevatedButton(
                            onPressed: _savingProfile ? null : _savePersonal,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _primary,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _savingProfile
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'حفظ التغييرات',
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
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _cardBox(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'تسجيل الخروج من الحساب',
                  style: TextStyle(
                    color: _text,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  onPressed: _loggingOut ? null : _logout,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFB91C1C),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _loggingOut
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'تسجيل الخروج',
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

  Widget _rowField({
    required String label,
    required TextEditingController controller,
    required bool enabled,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    final hint = controller.text.trim().isEmpty ? '—' : controller.text.trim();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: Color(0xFF111827),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: controller,
              enabled: enabled,
              validator: validator,
              keyboardType: keyboardType,
              decoration: _dec(hint).copyWith(
                hintText: hint,
                hintStyle:
                    TextStyle(color: _muted, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _securityView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'إعدادات الحماية',
                style: TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w900,
                  fontSize: 20,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'تغيير كلمة المرور',
                style: TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 10),
              Form(
                key: _securityKey,
                child: Column(
                  children: [
                    TextFormField(
                      controller: _currentPass,
                      obscureText: _ob1,
                      decoration: _dec(
                        'كلمة المرور الحالية',
                        suffix: TextButton(
                          onPressed: () => setState(() => _ob1 = !_ob1),
                          child: Text(
                            _ob1 ? 'إظهار' : 'إخفاء',
                            style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      validator: (v) {
                        if ((v ?? '').trim().isEmpty) {
                          return 'كلمة المرور الحالية مطلوبة';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _newPass,
                      obscureText: _ob2,
                      decoration: _dec(
                        'كلمة المرور الجديدة',
                        suffix: TextButton(
                          onPressed: () => setState(() => _ob2 = !_ob2),
                          child: Text(
                            _ob2 ? 'إظهار' : 'إخفاء',
                            style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return 'كلمة المرور الجديدة مطلوبة';
                        if (t.length < 6) return 'كلمة المرور قصيرة';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _confirmPass,
                      obscureText: _ob3,
                      decoration: _dec(
                        'تأكيد كلمة المرور الجديدة',
                        suffix: TextButton(
                          onPressed: () => setState(() => _ob3 = !_ob3),
                          child: Text(
                            _ob3 ? 'إظهار' : 'إخفاء',
                            style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return 'التأكيد مطلوب';
                        if (t != _newPass.text.trim()) {
                          return 'كلمتا المرور غير متطابقتين';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 160,
                        height: 46,
                        child: ElevatedButton(
                          onPressed: _savingPassword ? null : _savePassword,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _primary,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _savingPassword
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'حفظ التغييرات',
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
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: _openPrivacyPolicy,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFE5E7EB)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                    label: const Text(
                      'سياسة الخصوصية',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Divider(),
              const SizedBox(height: 10),
              Text(
                'حذف الحساب',
                style: TextStyle(
                  color: _text,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'تحذير: هذا الإجراء لا يمكن التراجع عنه. سيتم حذف جميع بياناتك نهائياً.',
                style: TextStyle(
                  color: _muted,
                  fontWeight: FontWeight.w700,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 160,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _deletingAccount ? null : _deleteAccount,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFB91C1C),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _deletingAccount
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'حذف الحساب',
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
        ),
      ],
    );
  }
}
