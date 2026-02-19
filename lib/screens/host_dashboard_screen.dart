import 'dart:io' show File;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'host_booking_management_screen.dart';

class HostDashboardScreen extends StatefulWidget {
  const HostDashboardScreen({super.key});

  @override
  State<HostDashboardScreen> createState() => _HostDashboardScreenState();
}

class _HostDashboardScreenState extends State<HostDashboardScreen> {
  // ===== Theme =====
  static const Color _primary = Color(0xFF7C5CFA);
  static const Color _bg = Color(0xFFF6F7FB);
  static const Color _textDark = Color(0xFF0B2A4A);
  static const Color _muted = Color(0xFF6B7280);
  static const Color _border = Color(0xFFE5E7EB);

  // ===== Storage =====
  static const String _mediaBucket = 'villa-media';

  final SupabaseClient _sb = Supabase.instance.client;

  // ===== Form =====
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  // ===== Media Picker =====
  final ImagePicker _picker = ImagePicker();

  // 5 image slots + 1 video slot (Sharb-like)
  final List<XFile?> _imageSlots =
      List<XFile?>.filled(5, null, growable: false);
  XFile? _videoSlot;
  int? _pendingCoverIndex; // 0..4 (for newly picked images)

  // legacy (kept for compatibility with existing methods)
  final List<XFile> _pickedImages = [];
  XFile? _pickedVideo;

  // Web previews cache
  final Map<String, Uint8List> _webBytesCache = {};

  // ===== Existing Media (DB) =====
  final List<_VillaMediaItem> _existingMedia = [];
  bool _loadingMedia = false;
  bool _savingMediaOps = false;

  // ===== Data (DB) =====
  final List<HostChalet> _chalets = [];

  bool _loadingChalets = false;
  bool _savingChalet = false;

  // ===== Selection / Mode =====
  String? _selectedChaletId; // null = إضافة شاليه جديد
  int _selectedIndex = -1;

  // ===== Controllers =====
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _guestsCtrl = TextEditingController();

  final TextEditingController _locationCtrl = TextEditingController();
  final TextEditingController _mapsCtrl = TextEditingController();
  final TextEditingController _detailsLocationCtrl = TextEditingController();
  // ===== New Contact Fields =====
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _facebookCtrl = TextEditingController();
  final TextEditingController _instagramCtrl = TextEditingController();

  final Set<String> _selectedAmenities = {};

  // ===== Amenities list =====
  final List<String> _amenities = const [
    'واي فاي',
    'موقف سيارات',
    'مسبح',
    'مطبخ',
    'جاكوزي',
    'تكييف',
    'تدفئة',
    'مدفأة',
    'غسالة',
    'تلفاز',
    'شواء',
    'حديقة',
    'تراس',
    'شرفة',
    'شاطئ خاص',
    'إطلالة على البحر',
    'إطلالة على الجبال',
    'إطلالة على المدينة',
    'مسموح بالحيوانات',
    'خدمة صف السيارات',
    'أمن',
    'غرف خالية من الدخان',
    'مناسب للكراسي المتحركة',
    'صالة ألعاب رياضية',
  ];

  // =========================================================
  // Pricing (DB-driven)
  // =========================================================

  static const List<String> _weekDaysAr = [
    'الأحد',
    'الإثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
  ];

  final Map<String, _DayPriceCtrls> _weekPriceCtrls = {
    for (final d in _weekDaysAr) d: _DayPriceCtrls(),
  };

  final List<_SpecialPrice> _specialPrices = [];
  final List<_DiscountPeriod> _discounts = [];

  bool _loadingPricing = false;
  bool _savingPricing = false;
  DateTime _pricePreviewDate =
      DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  // =========================================================
  // Availability / Bookings (UI MVP local demo)
  // =========================================================
  // Booked slots per chalet (cannot be changed by host here)
  final Map<String, Map<DateTime, Set<_Slot>>> _bookedByChalet = {};

  // Host blocks per chalet (host can close/open)
  final Map<String, Map<DateTime, Set<_Slot>>> _blockedByChalet = {};

  // Month navigation anchor (real dates)
  DateTime _monthAnchor =
      DateTime(DateTime.now().year, DateTime.now().month, 1);

  @override
  void initState() {
    super.initState();

    // أول ما يدخل: وضع إضافة جديد
    _switchToNewChalet();

    // حمّل شاليهات الهوست الحالي من الداتا بيس
    Future.microtask(_loadMyChaletsFromDb);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _guestsCtrl.dispose();
    _locationCtrl.dispose();
    _mapsCtrl.dispose();
    _detailsLocationCtrl.dispose();

    for (final e in _weekPriceCtrls.values) {
      e.dispose();
    }
    _phoneCtrl.dispose();
    _facebookCtrl.dispose();
    _instagramCtrl.dispose();

    super.dispose();
  }

  // =========================
  // DB helpers
  // =========================
  String? get _userId => _sb.auth.currentUser?.id;

  Future<void> _loadMyChaletsFromDb() async {
    final uid = _userId;
    if (uid == null) {
      _showSnack('لا يوجد مستخدم مسجل دخول.');
      return;
    }

    setState(() => _loadingChalets = true);

    try {
      final res = await _sb
          .from('villas')
          .select(
              'id, name, description, guests, location, location_details, google_maps_url, contact_phone, facebook_url, instagram_url, amenities, cover_image, rating, is_active, created_at')
          .eq('host_id', uid)
          .order('created_at', ascending: false);
      ;

      _chalets.clear();

      for (final r in (res as List)) {
        final m = Map<String, dynamic>.from(r as Map);

        final amenitiesRaw = m['amenities'];
        final Set<String> am = {};
        if (amenitiesRaw is List) {
          for (final x in amenitiesRaw) {
            if (x != null) am.add(x.toString());
          }
        } else if (amenitiesRaw is String && amenitiesRaw.trim().isNotEmpty) {
          // fallback لو مخزّن كنص
          am.addAll(
            amenitiesRaw
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty),
          );
        }

        _chalets.add(
          HostChalet(
            id: (m['id'] ?? '').toString(),
            name: (m['name'] ?? '').toString(),
            description: (m['description'] ?? '').toString(),
            guests: (m['guests'] is int)
                ? (m['guests'] as int)
                : int.tryParse((m['guests'] ?? '0').toString()) ?? 0,
            location: (m['location'] ?? '')?.toString().isEmpty == true
                ? null
                : (m['location'] ?? '').toString(),
            locationDetails:
                (m['location_details'] ?? '')?.toString().isEmpty == true
                    ? null
                    : (m['location_details'] ?? '').toString(),
            googleMapsUrl:
                (m['google_maps_url'] ?? '')?.toString().isEmpty == true
                    ? null
                    : (m['google_maps_url'] ?? '').toString(),
            contactPhone: (m['contact_phone'] ?? '')?.toString().isEmpty == true
                ? null
                : (m['contact_phone'] ?? '').toString(),
            facebookUrl: (m['facebook_url'] ?? '')?.toString().isEmpty == true
                ? null
                : (m['facebook_url'] ?? '').toString(),
            instagramUrl: (m['instagram_url'] ?? '')?.toString().isEmpty == true
                ? null
                : (m['instagram_url'] ?? '').toString(),
            amenities: am,
          ),
        );
      }

      if (mounted) setState(() {});

      // إذا فيه عناصر، اختار أول واحد تلقائيًا
      if (_chalets.isNotEmpty) {
        _selectExistingChalet(0);
      }
    } catch (_) {
      _showSnack('تعذر تحميل شاليهاتك من الداتا بيس.');
    } finally {
      if (mounted) setState(() => _loadingChalets = false);
    }
  }

  Future<String?> _insertChaletToDb({
    required String name,
    required String description,
    required int guests,
    String? location,
    String? googleMapsUrl,
    required Set<String> amenities,
  }) async {
    final uid = _userId;
    if (uid == null) return null;

    final payload = <String, dynamic>{
      'host_id': uid,
      'name': name,
      'description': description,
      'guests': guests,
      'location': location,
      'google_maps_url': googleMapsUrl,
      'contact_phone':
          _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
      'facebook_url':
          _facebookCtrl.text.trim().isEmpty ? null : _facebookCtrl.text.trim(),
      'instagram_url': _instagramCtrl.text.trim().isEmpty
          ? null
          : _instagramCtrl.text.trim(),
      'location_details': _detailsLocationCtrl.text.trim().isEmpty
          ? null
          : _detailsLocationCtrl.text.trim(),
      'amenities': amenities.toList(),
      'is_active': true,
    };

    final res = await _sb.from('villas').insert(payload).select('id').single();
    return (res['id'] ?? '').toString();
  }

  Future<void> _updateChaletToDb({
    required String chaletId,
    required String name,
    required String description,
    required int guests,
    String? location,
    String? googleMapsUrl,
    required Set<String> amenities,
  }) async {
    final uid = _userId;
    if (uid == null) return;

    final payload = <String, dynamic>{
      'name': name,
      'description': description,
      'guests': guests,
      'location': location,
      'location_details': _detailsLocationCtrl.text.trim().isEmpty
          ? null
          : _detailsLocationCtrl.text.trim(),
      'google_maps_url': googleMapsUrl,
      'contact_phone':
          _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
      'facebook_url':
          _facebookCtrl.text.trim().isEmpty ? null : _facebookCtrl.text.trim(),
      'instagram_url': _instagramCtrl.text.trim().isEmpty
          ? null
          : _instagramCtrl.text.trim(),
      'amenities': amenities.toList(),
    };

    await _sb
        .from('villas')
        .update(payload)
        .eq('id', chaletId)
        .eq('host_id', uid);
  }

  Future<void> _ensureWeeklyPricesRows(String villaId) async {
    // يضمن وجود صفوف لكل يوم (لو ما كانت موجودة)
    try {
      final existing = await _sb
          .from('villa_prices')
          .select('day_name')
          .eq('villa_id', villaId);

      final existingDays = <String>{};
      for (final r in (existing as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        final d = (m['day_name'] ?? '').toString();
        if (d.isNotEmpty) existingDays.add(d);
      }

      final missing = _weekDaysAr.where((d) => !existingDays.contains(d));
      if (missing.isEmpty) return;

      final rows = missing
          .map((d) => {
                'villa_id': villaId,
                'day_name': d,
                'morning': 0,
                'evening': 0,
                'full_day': 0,
              })
          .toList();

      await _sb.from('villa_prices').insert(rows);
    } catch (_) {
      // تجاهل: مش قاتل
    }
  }

  // =========================
  // Storage + villa_media
  // =========================
  String _safeName(String s) {
    var x = s.trim();
    if (x.isEmpty) return 'file';
    x = x.replaceAll(RegExp(r'[^a-zA-Z0-9\.\-_]'), '_');
    if (x.length > 80) x = x.substring(x.length - 80);
    return x;
  }

  Future<int> _getNextSortOrder(String villaId) async {
    try {
      final res = await _sb
          .from('villa_media')
          .select('sort_order')
          .eq('villa_id', villaId)
          .order('sort_order', ascending: false)
          .limit(1);

      if (res is List && res.isNotEmpty) {
        final m = Map<String, dynamic>.from(res.first as Map);
        final v = m['sort_order'];
        if (v is int) return v + 1;
        return (int.tryParse(v.toString()) ?? 0) + 1;
      }
    } catch (_) {}
    return 1;
  }

  Future<bool> _hasCoverAlready(String villaId) async {
    try {
      final res = await _sb
          .from('villa_media')
          .select('id')
          .eq('villa_id', villaId)
          .eq('is_cover', true)
          .limit(1);

      if (res is List && res.isNotEmpty) return true;
    } catch (_) {}
    return false;
  }

  String? _extractStoragePathFromPublicUrl(String url) {
    try {
      final marker = '/object/public/$_mediaBucket/';
      final idx = url.indexOf(marker);
      if (idx == -1) return null;
      return url.substring(idx + marker.length);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadMediaForSelected() async {
    final id = _selectedChaletId;
    if (id == null) return;

    setState(() {
      _loadingMedia = true;
    });

    try {
      final res = await _sb
          .from('villa_media')
          .select(
              'id, villa_id, url, media_type, is_cover, sort_order, created_at')
          .eq('villa_id', id)
          .order('sort_order', ascending: true);

      _existingMedia.clear();

      for (final r in (res as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        _existingMedia.add(
          _VillaMediaItem(
            id: (m['id'] ?? '').toString(),
            villaId: (m['villa_id'] ?? '').toString(),
            url: (m['url'] ?? '').toString(),
            mediaType: (m['media_type'] ?? 'image').toString(),
            isCover: (m['is_cover'] == true),
            sortOrder: (m['sort_order'] is int)
                ? (m['sort_order'] as int)
                : int.tryParse((m['sort_order'] ?? '0').toString()) ?? 0,
          ),
        );
      }

      if (mounted) setState(() {});
    } catch (_) {
      _showSnack('تعذر تحميل صور/فيديو الشاليه من الداتا بيس.');
    } finally {
      if (mounted) setState(() => _loadingMedia = false);
    }
  }

  Future<void> _deleteExistingMedia(_VillaMediaItem item) async {
    if (_savingMediaOps) return;

    final villaId = _selectedChaletId;
    final uid = _userId;
    if (villaId == null || uid == null) return;

    setState(() => _savingMediaOps = true);

    try {
      await _sb.from('villa_media').delete().eq('id', item.id);

      final path = _extractStoragePathFromPublicUrl(item.url);
      if (path != null && path.isNotEmpty) {
        try {
          await _sb.storage.from(_mediaBucket).remove([path]);
        } catch (_) {
          // تجاهل: ممكن policy تمنع الحذف أو الرابط مش مطابق
        }
      }

      // لو كانت Cover: عيّن Cover جديد لو فيه صور
      if (item.isCover) {
        final remaining = _existingMedia.where((e) => e.id != item.id).toList();
        _existingMedia
          ..clear()
          ..addAll(remaining);

        final firstImage = _existingMedia.firstWhere(
          (e) => e.mediaType == 'image',
          orElse: () => _VillaMediaItem(
            id: '',
            villaId: villaId,
            url: '',
            mediaType: 'image',
            isCover: false,
            sortOrder: 0,
          ),
        );

        if (firstImage.id.isNotEmpty) {
          try {
            await _sb
                .from('villa_media')
                .update({'is_cover': true}).eq('id', firstImage.id);

            await _sb
                .from('villa_media')
                .update({'is_cover': false})
                .eq('villa_id', villaId)
                .neq('id', firstImage.id)
                .eq('is_cover', true);

            await _sb
                .from('villas')
                .update({'cover_image': firstImage.url})
                .eq('id', villaId)
                .eq('host_id', uid);
          } catch (_) {}
        } else {
          try {
            await _sb
                .from('villas')
                .update({'cover_image': null})
                .eq('id', villaId)
                .eq('host_id', uid);
          } catch (_) {}
        }
      } else {
        _existingMedia.removeWhere((e) => e.id == item.id);
      }

      if (mounted) setState(() {});
      _showSnack('تم حذف الميديا.');
    } catch (_) {
      _showSnack('تعذر حذف الميديا.');
    } finally {
      if (mounted) setState(() => _savingMediaOps = false);
    }
  }

  Future<void> _setAsCover(_VillaMediaItem item) async {
    if (_savingMediaOps) return;

    final villaId = _selectedChaletId;
    final uid = _userId;
    if (villaId == null || uid == null) return;

    if (item.mediaType != 'image') {
      _showSnack('الغلاف لازم يكون صورة.');
      return;
    }

    setState(() => _savingMediaOps = true);

    try {
      await _sb
          .from('villa_media')
          .update({'is_cover': false}).eq('villa_id', villaId);
      await _sb
          .from('villa_media')
          .update({'is_cover': true}).eq('id', item.id);

      await _sb
          .from('villas')
          .update({'cover_image': item.url})
          .eq('id', villaId)
          .eq('host_id', uid);

      for (final m in _existingMedia) {
        m.isCover = (m.id == item.id);
      }

      if (mounted) setState(() {});
      _showSnack('تم تعيين الصورة كغلاف.');
    } catch (_) {
      _showSnack('تعذر تعيين الغلاف.');
    } finally {
      if (mounted) setState(() => _savingMediaOps = false);
    }
  }

  Future<void> _setAsCoverByUrl(String url) async {
    final villaId = _selectedChaletId;
    final uid = _userId;
    if (villaId == null || uid == null) return;

    setState(() => _savingMediaOps = true);

    try {
      await _sb
          .from('villa_media')
          .update({'is_cover': false}).eq('villa_id', villaId);

      await _sb
          .from('villa_media')
          .update({'is_cover': true})
          .eq('villa_id', villaId)
          .eq('url', url);

      await _sb
          .from('villas')
          .update({'cover_image': url})
          .eq('id', villaId)
          .eq('host_id', uid);

      for (final m in _existingMedia) {
        m.isCover = (m.mediaType == 'image' && m.url == url);
      }

      if (mounted) setState(() {});
    } catch (_) {
      // تجاهل
    } finally {
      if (mounted) setState(() => _savingMediaOps = false);
    }
  }

  Future<void> _replaceExistingMedia(_VillaMediaItem item) async {
    if (_savingMediaOps) return;

    final uid = _userId;
    final villaId = _selectedChaletId;
    if (uid == null || villaId == null) return;

    setState(() => _savingMediaOps = true);

    try {
      if (item.mediaType == 'image') {
        final picked = await _picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
        );
        if (picked == null) {
          setState(() => _savingMediaOps = false);
          return;
        }

        final bytes = await picked.readAsBytes();
        final fileName = _safeName(picked.name);
        final path =
            '$uid/$villaId/img_${DateTime.now().millisecondsSinceEpoch}-${fileName}';

        await _sb.storage.from(_mediaBucket).uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                upsert: true,
                cacheControl: '3600',
                contentType: 'image/jpeg',
              ),
            );

        final newUrl = _sb.storage.from(_mediaBucket).getPublicUrl(path);

        await _sb.from('villa_media').update({'url': newUrl}).eq('id', item.id);

        final oldPath = _extractStoragePathFromPublicUrl(item.url);
        if (oldPath != null && oldPath.isNotEmpty) {
          try {
            await _sb.storage.from(_mediaBucket).remove([oldPath]);
          } catch (_) {}
        }

        item.url = newUrl;

        if (item.isCover) {
          try {
            await _sb
                .from('villas')
                .update({'cover_image': newUrl})
                .eq('id', villaId)
                .eq('host_id', uid);
          } catch (_) {}
        }

        if (mounted) setState(() {});
        _showSnack('تم استبدال الصورة.');
        return;
      }

      final pickedVideo = await _picker.pickVideo(source: ImageSource.gallery);
      if (pickedVideo == null) {
        setState(() => _savingMediaOps = false);
        return;
      }

      final bytes = await pickedVideo.readAsBytes();
      final fileName = _safeName(pickedVideo.name);
      final path =
          '$uid/$villaId/vid_${DateTime.now().millisecondsSinceEpoch}_$fileName';

      await _sb.storage.from(_mediaBucket).uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              cacheControl: '3600',
              contentType: 'video/mp4',
            ),
          );

      final newUrl = _sb.storage.from(_mediaBucket).getPublicUrl(path);

      await _sb.from('villa_media').update({'url': newUrl}).eq('id', item.id);

      final oldPath = _extractStoragePathFromPublicUrl(item.url);
      if (oldPath != null && oldPath.isNotEmpty) {
        try {
          await _sb.storage.from(_mediaBucket).remove([oldPath]);
        } catch (_) {}
      }

      item.url = newUrl;

      if (mounted) setState(() {});
      _showSnack('تم استبدال الفيديو.');
    } catch (_) {
      _showSnack('تعذر استبدال الميديا.');
    } finally {
      if (mounted) setState(() => _savingMediaOps = false);
    }
  }

  Future<void> _uploadSelectedMediaToDb(String villaId) async {
    final uid = _userId;
    if (uid == null) return;

    final pickedImages = _imageSlots.whereType<XFile>().toList();
    final pickedVideo = _videoSlot;

    final hasAny = pickedImages.isNotEmpty || pickedVideo != null;
    if (!hasAny) return;

    try {
      final startSort = await _getNextSortOrder(villaId);

      final rows = <Map<String, dynamic>>[];
      final uploadedImageUrls = <String>[];
      String? uploadedVideoUrl;

      var sort = startSort;

      // Images
      for (var i = 0; i < pickedImages.length; i++) {
        final f = pickedImages[i];
        final bytes = await f.readAsBytes();

        final fileName = _safeName(f.name);
        final path =
            '$uid/$villaId/img_${DateTime.now().millisecondsSinceEpoch}-${i}-$fileName';

        await _sb.storage.from(_mediaBucket).uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                upsert: true,
                cacheControl: '3600',
                contentType: 'image/jpeg',
              ),
            );

        final url = _sb.storage.from(_mediaBucket).getPublicUrl(path);

        rows.add({
          'villa_id': villaId,
          'url': url,
          'media_type': 'image',
          'is_cover': false,
          'sort_order': sort,
        });

        uploadedImageUrls.add(url);
        sort += 1;
      }

      // Video (optional)
      if (pickedVideo != null) {
        final v = pickedVideo;
        final bytes = await v.readAsBytes();

        final fileName = _safeName(v.name);
        final path =
            '$uid/$villaId/vid_${DateTime.now().millisecondsSinceEpoch}_$fileName';

        await _sb.storage.from(_mediaBucket).uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                upsert: true,
                cacheControl: '3600',
                contentType: 'video/mp4',
              ),
            );

        final url = _sb.storage.from(_mediaBucket).getPublicUrl(path);

        rows.add({
          'villa_id': villaId,
          'url': url,
          'media_type': 'video',
          'is_cover': false,
          'sort_order': sort,
        });

        uploadedVideoUrl = url;
        sort += 1;
      }

      if (rows.isNotEmpty) {
        await _sb.from('villa_media').insert(rows);
      }

      // Cover selection (Sharb-like): if user chose a cover among the 5 slots
      if (_pendingCoverIndex != null) {
        final idx = _pendingCoverIndex!;
        final url = (idx >= 0 && idx < uploadedImageUrls.length)
            ? uploadedImageUrls[idx]
            : null;
        if (url != null && url.trim().isNotEmpty) {
          await _setAsCoverByUrl(url);
        }
      } else {
        // Fallback: if there is no cover at all, set first uploaded image
        final coverExists = await _hasCoverAlready(villaId);
        if (!coverExists && uploadedImageUrls.isNotEmpty) {
          await _setAsCoverByUrl(uploadedImageUrls.first);
        }
      }

      setState(() {
        for (var i = 0; i < _imageSlots.length; i++) {
          _imageSlots[i] = null;
        }
        _videoSlot = null;
        _pendingCoverIndex = null;

        _pickedImages.clear();
        _pickedVideo = null;
        _webBytesCache.clear();
      });

      await _loadMediaForSelected();

      _showSnack('تم رفع الميديا وحفظها بنجاح.');
    } catch (_) {
      _showSnack(
          'تعذر رفع الميديا. تأكد من bucket والسياسات وجدول villa_media.');
    }
  }

  // =========================
  // Mode switching
  // =========================
  void _switchToNewChalet() {
    setState(() {
      _selectedChaletId = null;
      _selectedIndex = -1;

      _nameCtrl.clear();
      _descCtrl.clear();
      _guestsCtrl.clear();
      _locationCtrl.clear();
      _mapsCtrl.clear();
      _phoneCtrl.clear();
      _facebookCtrl.clear();
      _instagramCtrl.clear();

      _selectedAmenities.clear();

      for (var i = 0; i < _imageSlots.length; i++) {
        _imageSlots[i] = null;
      }
      _videoSlot = null;
      _pendingCoverIndex = null;

      _pickedImages.clear();
      _pickedVideo = null;
      _webBytesCache.clear();

      _existingMedia.clear();

      _clearPricingUI();
    });
  }

  void _clearPricingUI() {
    for (final d in _weekDaysAr) {
      _weekPriceCtrls[d]!.morning.clear();
      _weekPriceCtrls[d]!.evening.clear();
      _weekPriceCtrls[d]!.full.clear();
    }
    _specialPrices.clear();
    _discounts.clear();
  }

  void _selectExistingChalet(int index) async {
    if (index < 0 || index >= _chalets.length) return;

    final c = _chalets[index];
    setState(() {
      _selectedIndex = index;
      _selectedChaletId = c.id;

      _nameCtrl.text = c.name;
      _descCtrl.text = c.description;
      _guestsCtrl.text = c.guests.toString();

      _locationCtrl.text = c.location ?? '';
      _mapsCtrl.text = c.googleMapsUrl ?? '';
      _phoneCtrl.text = c.contactPhone ?? '';
      _facebookCtrl.text = c.facebookUrl ?? '';
      _instagramCtrl.text = c.instagramUrl ?? '';

      _detailsLocationCtrl.text = c.locationDetails ?? '';

      _selectedAmenities
        ..clear()
        ..addAll(c.amenities);

      for (var i = 0; i < _imageSlots.length; i++) {
        _imageSlots[i] = null;
      }
      _videoSlot = null;
      _pendingCoverIndex = null;

      _pickedImages.clear();
      _pickedVideo = null;
      _webBytesCache.clear();

      _monthAnchor = DateTime(DateTime.now().year, DateTime.now().month, 1);

      _existingMedia.clear();

      _clearPricingUI();
    });

    await _loadPricingForSelected();
    await _loadMediaForSelected();
  }

  // =========================
  // Pricing: Load / Save (Supabase)
  // =========================
  Future<void> _loadPricingForSelected() async {
    final id = _selectedChaletId;
    if (id == null) return;

    setState(() => _loadingPricing = true);

    try {
      await _ensureWeeklyPricesRows(id);

      // weekly prices
      final weekly = await _sb
          .from('villa_prices')
          .select('day_name, morning, evening, full_day')
          .eq('villa_id', id);

      final Map<String, Map<String, dynamic>> byDay = {};
      for (final r in (weekly as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        final day = (m['day_name'] ?? '').toString();
        if (day.isEmpty) continue;
        byDay[day] = m;
      }

      // fill UI with weekly prices
      for (final d in _weekDaysAr) {
        final row = byDay[d];
        if (row == null) continue;

        _weekPriceCtrls[d]!.morning.text = (row['morning'] ?? '').toString();
        _weekPriceCtrls[d]!.evening.text = (row['evening'] ?? '').toString();
        _weekPriceCtrls[d]!.full.text = (row['full_day'] ?? '').toString();
      }

      // special prices (period override)
      final specials = await _sb
          .from('villa_special_prices')
          .select('id, title, start_date, end_date, morning, evening, full_day')
          .eq('villa_id', id)
          .order('start_date', ascending: true);

      _specialPrices.clear();
      for (final r in (specials as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        _specialPrices.add(
          _SpecialPrice(
            id: (m['id'] ?? '').toString(),
            title: (m['title'] ?? '').toString(),
            startDate: _parseDate(m['start_date']),
            endDate: _parseDate(m['end_date']),
            morning: (m['morning'] ?? 0).toString(),
            evening: (m['evening'] ?? 0).toString(),
            full: (m['full_day'] ?? 0).toString(),
            isActive: true,
          ),
        );
      }
      // discounts (period percent)
      final discounts = await _sb
          .from('villa_discounts')
          .select('id, title, start_date, end_date, percent, is_active')
          .eq('villa_id', id)
          .order('start_date', ascending: true);

      _discounts.clear();
      for (final r in (discounts as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        _discounts.add(
          _DiscountPeriod(
            id: (m['id'] ?? '').toString(),
            title: (m['title'] ?? '').toString(),
            startDate: _parseDate(m['start_date']),
            endDate: _parseDate(m['end_date']),
            percent: (m['percent'] ?? 0).toString(),
            isActive: (m['is_active'] == true),
          ),
        );
      }

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('PRICING LOAD ERROR: $e');
      _showSnack('فشل تحميل التسعير. راجع الكونسول.');
    } finally {
      if (mounted) setState(() => _loadingPricing = false);
    }
  }

  DateTime _parseDate(dynamic v) {
    if (v == null) return _dateOnly(DateTime.now());
    final s = v.toString();
    final dt = DateTime.tryParse(s);
    if (dt == null) return _dateOnly(DateTime.now());
    return DateTime(dt.year, dt.month, dt.day);
  }

  Future<void> _savePricingForSelected() async {
    final id = _selectedChaletId;
    if (id == null) return;

    setState(() => _savingPricing = true);

    try {
      // Validate weekly
      for (final d in _weekDaysAr) {
        final c = _weekPriceCtrls[d]!;
        final m = num.tryParse(c.morning.text.trim());
        final e = num.tryParse(c.evening.text.trim());
        final f = num.tryParse(c.full.text.trim());

        if (m == null || e == null || f == null) {
          _showSnack('تأكد من إدخال أسعار صحيحة لكل يوم (صباحية/مسائية/كامل).');
          setState(() => _savingPricing = false);
          return;
        }
      }

      // Upsert weekly
      final weeklyRows = _weekDaysAr.map((d) {
        final c = _weekPriceCtrls[d]!;
        return {
          'villa_id': id,
          'day_name': d,
          'morning': num.parse(c.morning.text.trim()),
          'evening': num.parse(c.evening.text.trim()),
          'full_day': num.parse(c.full.text.trim()),
        };
      }).toList();

      await _sb.from('villa_prices').upsert(
            weeklyRows,
            onConflict: 'villa_id,day_name',
          );

      // Validate specials
      for (final sp in _specialPrices) {
        if (sp.title.trim().isEmpty) {
          _showSnack('اسم الفترة الخاصة مطلوب.');
          setState(() => _savingPricing = false);
          return;
        }

        if (sp.endDate.isBefore(sp.startDate)) {
          _showSnack('تاريخ النهاية لازم يكون بعد تاريخ البداية.');
          setState(() => _savingPricing = false);
          return;
        }

        final m = num.tryParse(sp.morning.trim());
        final e = num.tryParse(sp.evening.trim());
        final f = num.tryParse(sp.full.trim());
        if (m == null || e == null || f == null) {
          _showSnack('أسعار الفترة الخاصة لازم تكون أرقام صحيحة.');
          setState(() => _savingPricing = false);
          return;
        }
      }

      // Upsert specials
      final specialRows = _specialPrices.map((sp) {
        final payload = <String, dynamic>{
          'villa_id': id,
          'title': sp.title.trim(),
          'start_date': _fmtDate(sp.startDate),
          'end_date': _fmtDate(sp.endDate),
          'morning': num.parse(sp.morning.trim()),
          'evening': num.parse(sp.evening.trim()),
          'full_day': num.parse(sp.full.trim()),
        };

        if (sp.id.trim().isNotEmpty) {
          payload['id'] = sp.id.trim();
        }

        return payload;
      }).toList();

      if (specialRows.isNotEmpty) {
        await _sb.from('villa_special_prices').upsert(
              specialRows,
              onConflict: 'id',
            );
      }
      // Validate discounts
      for (final d in _discounts) {
        if (d.title.trim().isEmpty) {
          _showSnack('اسم فترة الخصم مطلوب.');
          setState(() => _savingPricing = false);
          return;
        }
// Prevent overlap between active discount periods (final guard)
        final activeDiscounts = _discounts.where((d) => d.isActive).toList();

        for (var i = 0; i < activeDiscounts.length; i++) {
          for (var j = i + 1; j < activeDiscounts.length; j++) {
            final a = activeDiscounts[i];
            final b = activeDiscounts[j];

            if (_rangesOverlap(
                a.startDate, a.endDate, b.startDate, b.endDate)) {
              _showSnack('يوجد تداخل بين فترات الخصم. عدّل التواريخ.');
              setState(() => _savingPricing = false);
              return;
            }
          }
        }

        if (d.endDate.isBefore(d.startDate)) {
          _showSnack('تاريخ نهاية الخصم لازم يكون بعد البداية.');
          setState(() => _savingPricing = false);
          return;
        }

        final p = num.tryParse(d.percent.trim());
        if (p == null || p < 0 || p > 100) {
          _showSnack('نسبة الخصم لازم تكون رقم بين 0 و 100.');
          setState(() => _savingPricing = false);
          return;
        }
      }

// Upsert discounts
      final discountRows = _discounts.map((d) {
        final payload = <String, dynamic>{
          'villa_id': id,
          'title': d.title.trim(),
          'start_date': _fmtDate(d.startDate),
          'end_date': _fmtDate(d.endDate),
          'percent': num.parse(d.percent.trim()),
          'is_active': d.isActive,
        };

        if (d.id.trim().isNotEmpty) {
          payload['id'] = d.id.trim();
        }

        return payload;
      }).toList();

      if (discountRows.isNotEmpty) {
        await _sb.from('villa_discounts').upsert(
              discountRows,
              onConflict: 'id',
            );
      }

      _showSnack('تم حفظ التسعير بنجاح.');
    } catch (_) {
      _showSnack('تعذر حفظ التسعير. تأكد من أسماء الجداول/الأعمدة.');
    } finally {
      if (mounted) setState(() => _savingPricing = false);
    }
  }

  Future<void> _deleteSpecialPrice(_SpecialPrice sp) async {
    final id = _selectedChaletId;
    if (id == null) return;

    if (sp.id.trim().isEmpty) {
      setState(() => _specialPrices.remove(sp));
      return;
    }

    try {
      await _sb.from('villa_special_prices').delete().eq('id', sp.id.trim());
      setState(() => _specialPrices.remove(sp));
      _showSnack('تم حذف الفترة.');
    } catch (_) {
      _showSnack('تعذر حذف الفترة.');
    }
  }

  // =========================
  // Media picking (Sharb-like)
  // =========================
  Future<void> _pickImageForSlot(int index) async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (!mounted) return;
      if (picked == null) return;

      setState(() {
        _imageSlots[index] = picked;
        if (_pendingCoverIndex == null) {
          _pendingCoverIndex = index;
        }
      });
    } catch (_) {
      _showSnack('تعذر اختيار الصورة.');
    }
  }

  Future<void> _pickVideoSlot() async {
    try {
      final vid = await _picker.pickVideo(source: ImageSource.gallery);
      if (!mounted) return;
      if (vid == null) return;

      setState(() {
        _videoSlot = vid;
      });

      _showSnack('تم اختيار الفيديو. تأكد أن مدته لا تتجاوز 1:30 دقيقة.');
    } catch (_) {
      _showSnack('تعذر اختيار الفيديو.');
    }
  }

  void _removeImageSlot(int index) {
    setState(() {
      final f = _imageSlots[index];
      if (f != null) {
        _webBytesCache.remove(f.path);
      }
      _imageSlots[index] = null;
      if (_pendingCoverIndex == index) {
        _pendingCoverIndex = null;
        for (var i = 0; i < _imageSlots.length; i++) {
          if (_imageSlots[i] != null) {
            _pendingCoverIndex = i;
            break;
          }
        }
      }
    });
  }

  void _removeVideoSlot() {
    setState(() {
      _videoSlot = null;
    });
  }

  void _selectCoverSlot(int index) {
    setState(() {
      _pendingCoverIndex = index;
    });
  }

  Future<Uint8List?> _getWebBytes(XFile f) async {
    if (!kIsWeb) return null;
    final cached = _webBytesCache[f.path];
    if (cached != null) return cached;
    final b = await f.readAsBytes();
    _webBytesCache[f.path] = b;
    return b;
  }

  // =========================
  // Save (DB + UI list)
  // =========================
  void _saveChalet() async {
    if (_savingChalet) return;

    final uid = _userId;
    if (uid == null) {
      _showSnack('لا يوجد مستخدم مسجل دخول.');
      return;
    }

    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _showSnack('اكتب اسم الشاليه.');
      return;
    }

    final desc = _descCtrl.text.trim();
    final guests = int.tryParse(_guestsCtrl.text.trim()) ?? 0;

    setState(() => _savingChalet = true);

    try {
      if (_selectedChaletId == null) {
        // 1) إنشاء الفيلا أولاً (بدون أعمدة التسعير داخل villas)
        final newId = await _insertChaletToDb(
          name: name,
          description: desc,
          guests: guests,
          location: _locationCtrl.text.trim().isEmpty
              ? null
              : _locationCtrl.text.trim(),
          googleMapsUrl:
              _mapsCtrl.text.trim().isEmpty ? null : _mapsCtrl.text.trim(),
          amenities: {..._selectedAmenities},
        );

        if (newId == null || newId.trim().isNotEmpty == false) {
          _showSnack('تعذر إضافة الشاليه.');
          return;
        }

        final newChalet = HostChalet(
          id: newId,
          name: name,
          description: desc,
          guests: guests,
          location: _locationCtrl.text.trim().isEmpty
              ? null
              : _locationCtrl.text.trim(),
          googleMapsUrl:
              _mapsCtrl.text.trim().isEmpty ? null : _mapsCtrl.text.trim(),
          amenities: {..._selectedAmenities},
        );

        setState(() {
          _chalets.insert(0, newChalet);
          _selectedChaletId = newId;
          _selectedIndex = 0;
        });

        _bookedByChalet.putIfAbsent(newId, () => {});
        _blockedByChalet.putIfAbsent(newId, () => {});

        // 2) حفظ التسعير مباشرة بعد إنشاء الفيلا (حتى يظهر وقت الإضافة)
        await _savePricingForSelected();

        // 3) رفع الميديا (صور/فيديو) + حفظها بجدول villa_media + تعيين cover_image
        await _uploadSelectedMediaToDb(newId);

        // 4) تأكيد صفوف الأسبوع موجودة + إعادة تحميل التسعير من الداتا بيس
        await _ensureWeeklyPricesRows(newId);
        await _loadPricingForSelected();

        await _loadMediaForSelected();

        _showSnack('تمت إضافة الشاليه.');
        return;
      }

      final chaletId = _selectedChaletId!;
      await _updateChaletToDb(
        chaletId: chaletId,
        name: name,
        description: desc,
        guests: guests,
        location: _locationCtrl.text.trim().isEmpty
            ? null
            : _locationCtrl.text.trim(),
        googleMapsUrl:
            _mapsCtrl.text.trim().isEmpty ? null : _mapsCtrl.text.trim(),
        amenities: {..._selectedAmenities},
      );

      final idx = _chalets.indexWhere((e) => e.id == chaletId);
      if (idx != -1) {
        setState(() {
          _chalets[idx] = _chalets[idx].copyWith(
            name: name,
            description: desc,
            guests: guests,
            location: _locationCtrl.text.trim().isEmpty
                ? null
                : _locationCtrl.text.trim(),
            locationDetails: _detailsLocationCtrl.text.trim().isEmpty
                ? null
                : _detailsLocationCtrl.text.trim(),
            googleMapsUrl:
                _mapsCtrl.text.trim().isEmpty ? null : _mapsCtrl.text.trim(),
            amenities: {..._selectedAmenities},
          );
        });
      }

      // حفظ التسعير أثناء التعديل أيضاً
      await _savePricingForSelected();

      // رفع أي ميديا مختارة أثناء التعديل أيضاً
      await _uploadSelectedMediaToDb(chaletId);

      await _loadMediaForSelected();

      _showSnack('تم حفظ التعديلات.');
    } catch (_) {
      _showSnack('تعذر الحفظ. تأكد من أعمدة جدول villas.');
    } finally {
      if (mounted) setState(() => _savingChalet = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  // =========================
  // Availability helpers
  // =========================
  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
  bool _rangesOverlap(
      DateTime aStart, DateTime aEnd, DateTime bStart, DateTime bEnd) {
    return !aEnd.isBefore(bStart) && !bEnd.isBefore(aStart);
  }

  Map<DateTime, Set<_Slot>> _bookedMapForSelected() {
    final id = _selectedChaletId;
    if (id == null) return {};
    return _bookedByChalet.putIfAbsent(id, () => {});
  }

  Map<DateTime, Set<_Slot>> _blockedMapForSelected() {
    final id = _selectedChaletId;
    if (id == null) return {};
    return _blockedByChalet.putIfAbsent(id, () => {});
  }

  bool _isBookedSlot(DateTime d, _Slot slot) {
    final key = _dateOnly(d);
    final s = _bookedMapForSelected()[key] ?? {};
    if (s.contains(_Slot.full)) return true;
    return s.contains(slot);
  }

  bool _isBlockedSlot(DateTime d, _Slot slot) {
    final key = _dateOnly(d);
    final s = _blockedMapForSelected()[key] ?? {};
    if (s.contains(_Slot.full)) return true;
    return s.contains(slot);
  }

  bool _isAvailableSlot(DateTime d, _Slot slot) {
    if (_isBookedSlot(d, slot)) return false;
    if (_isBlockedSlot(d, slot)) return false;
    return true;
  }

  void _toggleBlock(DateTime d, _Slot slot) {
    final id = _selectedChaletId;
    if (id == null) return;

    final key = _dateOnly(d);

    if (_isBookedSlot(key, slot)) {
      _showSnack('هذا الوقت محجوز ولا يمكن فتحه/إغلاقه من هنا.');
      return;
    }

    setState(() {
      final map = _blockedByChalet.putIfAbsent(id, () => {});
      final set = map.putIfAbsent(key, () => <_Slot>{});

      if (slot == _Slot.full) {
        if (set.contains(_Slot.full)) {
          set.remove(_Slot.full);
        } else {
          set
            ..remove(_Slot.morning)
            ..remove(_Slot.evening)
            ..add(_Slot.full);
        }
      } else {
        if (set.contains(_Slot.full)) {
          _showSnack('اليوم مغلق كامل. افتح الإغلاق الكامل أولًا.');
          return;
        }
        if (set.contains(slot)) {
          set.remove(slot);
        } else {
          set.add(slot);
        }
      }

      if (set.isEmpty) {
        map.remove(key);
      }
    });
  }

  void _openDaySheet(DateTime d) {
    if (_selectedChaletId == null) return;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final day = _dateOnly(d);
        final dayName = _weekDaysAr[day.weekday % 7];
        final ctrls = _weekPriceCtrls[dayName];

        final baseMorning =
            num.tryParse(ctrls?.morning.text.trim() ?? '0') ?? 0;
        final baseEvening =
            num.tryParse(ctrls?.evening.text.trim() ?? '0') ?? 0;
        final baseFull = num.tryParse(ctrls?.full.text.trim() ?? '0') ?? 0;

        final basePrices = <String, num>{
          'morning': baseMorning,
          'evening': baseEvening,
          'full': baseFull,
        };

        final priceMorning = _calculateFinalPrice(
          date: day,
          slot: _Slot.morning,
          basePrices: basePrices,
          specials: _specialPrices,
          discounts: _discounts,
        );

        final priceEvening = _calculateFinalPrice(
          date: day,
          slot: _Slot.evening,
          basePrices: basePrices,
          specials: _specialPrices,
          discounts: _discounts,
        );

        final priceFull = _calculateFinalPrice(
          date: day,
          slot: _Slot.full,
          basePrices: basePrices,
          specials: _specialPrices,
          discounts: _discounts,
        );

        final bookedMorning = _isBookedSlot(day, _Slot.morning);
        final bookedEvening = _isBookedSlot(day, _Slot.evening);
        final bookedFull = _isBookedSlot(day, _Slot.full);

        final blockedMorning = _isBlockedSlot(day, _Slot.morning);
        final blockedEvening = _isBlockedSlot(day, _Slot.evening);
        final blockedFull = _isBlockedSlot(day, _Slot.full);

        Widget row({
          required String title,
          required bool booked,
          required bool blocked,
          required num price,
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
                    '$title - $stateText | السعر: ${_money(price)}\$',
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
                  'إدارة اليوم: ${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: _textDark,
                  ),
                ),
                const SizedBox(height: 12),
                row(
                  title: 'اليوم كامل',
                  booked: bookedFull || (bookedMorning && bookedEvening),
                  blocked: blockedFull,
                  price: priceFull,
                  onToggle: () {
                    Navigator.pop(sheetCtx);

                    _toggleBlock(day, _Slot.full);
                  },
                ),
                row(
                  title: 'صباحية',
                  booked: bookedFull || bookedMorning,
                  blocked: blockedFull || blockedMorning,
                  price: priceMorning,
                  onToggle: () {
                    Navigator.pop(sheetCtx);

                    _toggleBlock(day, _Slot.morning);
                  },
                ),
                row(
                  title: 'مسائية',
                  booked: bookedFull || bookedEvening,
                  blocked: blockedFull || blockedEvening,
                  price: priceEvening,
                  onToggle: () {
                    Navigator.pop(sheetCtx);

                    _toggleBlock(day, _Slot.evening);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===== Real month navigation =====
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
  }

  void _nextMonth() {
    setState(() {
      _monthAnchor = DateTime(_monthAnchor.year, _monthAnchor.month + 1, 1);
    });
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
  }

  // =========================
  // Date / Money
  // =========================
  String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String _money(num v) => v.toStringAsFixed(v % 1 == 0 ? 0 : 2);

  num _calculateFinalPrice({
    required DateTime date,
    required _Slot slot, // morning / evening / full
    required Map<String, num> basePrices, // من أسعار الأسبوع
    required List<_SpecialPrice> specials,
    required List<_DiscountPeriod> discounts,
  }) {
    final day = _dateOnly(date);

    // 1️⃣ السعر الأساسي حسب اليوم والوقت
    num base;
    if (slot == _Slot.morning) {
      base = basePrices['morning'] ?? 0;
    } else if (slot == _Slot.evening) {
      base = basePrices['evening'] ?? 0;
    } else {
      base = basePrices['full'] ?? 0;
    }

    // 2️⃣ الزيادة (Special Price = زيادة)
    num increase = 0;
    for (final sp in specials) {
      if (!sp.isActive) continue;

      if (!day.isBefore(sp.startDate) && !day.isAfter(sp.endDate)) {
        if (slot == _Slot.morning) {
          increase += num.tryParse(sp.morning) ?? 0;
        } else if (slot == _Slot.evening) {
          increase += num.tryParse(sp.evening) ?? 0;
        } else {
          increase += num.tryParse(sp.full) ?? 0;
        }
      }
    }

    num priceAfterIncrease = base + increase;

    // 3️⃣ الخصم (نسبة مئوية)
    num discountPercent = 0;
    for (final d in discounts) {
      if (!d.isActive) continue;

      if (!day.isBefore(d.startDate) && !day.isAfter(d.endDate)) {
        discountPercent = num.tryParse(d.percent.toString()) ?? 0;
        break; // خصم واحد فقط
      }
    }

    if (discountPercent > 0) {
      priceAfterIncrease = priceAfterIncrease * (1 - (discountPercent / 100));
    }

    return priceAfterIncrease;
  }

// =========================
// UI helpers
// =========================

  // =========================
  // UI helpers
  // =========================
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

  InputDecoration _fieldDec({
    required String label,
    String? hint,
    IconData? icon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: icon == null
          ? null
          : Icon(icon, color: _muted.withOpacity(0.8), size: 18),
      filled: true,
      fillColor: const Color(0xFFF9FAFB),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  Widget _outlinedIconBtn({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 42,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18, color: _primary),
        label: Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: _primary,
          ),
        ),
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          backgroundColor: Colors.white,
        ),
      ),
    );
  }

  Widget _primaryBtn({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 44,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18, color: Colors.white),
        label: Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
      ),
    );
  }

  // =========================
  // Sidebar
  // =========================
  Widget _sidebar() {
    return _card(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'شاليهاتي',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: _textDark,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'ابدأ بإضافة شاليه جديد، أو اختر شاليه للتعديل.',
            style: TextStyle(
              fontSize: 13,
              height: 1.6,
              color: _muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: _primaryBtn(
              label: 'إضافة شاليه جديد',
              icon: Icons.add,
              onTap: _switchToNewChalet,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: _outlinedIconBtn(
              label: 'إدارة الحجوزات',
              icon: Icons.calendar_month_outlined,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => HostBookingManagementScreen(
                      initialVillaId: _selectedChaletId,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          if (_loadingChalets)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _border),
              ),
              child: const Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'جارٍ تحميل شاليهاتك...',
                    style: TextStyle(
                      color: _muted,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            )
          else if (_chalets.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _border),
              ),
              child: const Text(
                'لا يوجد شاليهات بعد. ابدأ بإضافة شاليه جديد.',
                style: TextStyle(
                  color: _muted,
                  fontWeight: FontWeight.w700,
                  height: 1.6,
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: _chalets.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, index) {
                  final c = _chalets[index];
                  final selected = c.id == _selectedChaletId;

                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _selectExistingChalet(index),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: selected
                            ? _primary.withOpacity(0.10)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border:
                            Border.all(color: selected ? _primary : _border),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selected ? Icons.home_rounded : Icons.home_outlined,
                            color: selected ? _primary : _muted,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              c.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: selected ? _primary : _textDark,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (selected)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: _primary,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text(
                                'محدد',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  // =========================
  // Pricing UI (weekly + special periods)
  // =========================
  Widget _pricingSection() {
    final isNew = _selectedChaletId == null;

    const double _dayColW = 150;
    const double _priceColW = 120;
    const double _tableMinW = _dayColW + (_priceColW * 3);

    Widget priceField(TextEditingController c, String hint) {
      return TextFormField(
        controller: c,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.w900, color: _textDark),
        decoration: InputDecoration(
          hintText: hint,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _primary, width: 1.5),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
      );
    }

    Widget headerCell(String text,
        {double? width, TextAlign align = TextAlign.center}) {
      return SizedBox(
        width: width,
        child: Text(
          text,
          textAlign: align,
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            color: _textDark,
          ),
        ),
      );
    }

    Widget dayCell(String text) {
      return SizedBox(
        width: _dayColW,
        child: Text(
          text,
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            color: _textDark,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    Widget priceCell(TextEditingController ctrl) {
      return SizedBox(
        width: _priceColW,
        child: priceField(ctrl, '0'),
      );
    }

    Widget actionsBar(BuildContext context) {
      if (isNew) return const SizedBox.shrink();

      final w = MediaQuery.of(context).size.width;
      final compact = w < 520;

      final refreshBtn = SizedBox(
        height: 40,
        child: OutlinedButton.icon(
          onPressed: _loadingPricing ? null : _loadPricingForSelected,
          icon: const Icon(Icons.refresh, size: 18, color: _primary),
          label: const Text(
            'تحديث',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: _primary,
            ),
          ),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: _border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            backgroundColor: Colors.white,
          ),
        ),
      );

      final saveBtn = SizedBox(
        height: 40,
        child: ElevatedButton.icon(
          onPressed: (_loadingPricing || _savingPricing)
              ? null
              : _savePricingForSelected,
          icon: _savingPricing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined, size: 18, color: Colors.white),
          label: Text(
            _savingPricing ? 'جارٍ الحفظ' : 'حفظ التسعير',
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: _primary,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      );

      if (!compact) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            refreshBtn,
            const SizedBox(width: 10),
            saveBtn,
          ],
        );
      }

      return SizedBox(
        width: 210,
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.end,
          children: [
            SizedBox(width: 210, child: refreshBtn),
            SizedBox(width: 210, child: saveBtn),
          ],
        ),
      );
    }

    Widget weeklyTable() {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _border),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: _tableMinW),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        headerCell('اليوم',
                            width: _dayColW, align: TextAlign.start),
                        const SizedBox(width: 10),
                        headerCell('صباحية', width: _priceColW),
                        const SizedBox(width: 10),
                        headerCell('مسائية', width: _priceColW),
                        const SizedBox(width: 10),
                        headerCell('كامل', width: _priceColW),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  ..._weekDaysAr.map((d) {
                    final c = _weekPriceCtrls[d]!;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border),
                        ),
                        child: Row(
                          children: [
                            dayCell(d),
                            const SizedBox(width: 10),
                            priceCell(c.morning),
                            const SizedBox(width: 10),
                            priceCell(c.evening),
                            const SizedBox(width: 10),
                            priceCell(c.full),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: Icons.attach_money,
            title: 'التسعير',
            hint: isNew
                ? 'حدد أسعار أيام الأسبوع + فترات أسعار خاصة. سيتم حفظ التسعير تلقائيًا عند الضغط على "إضافة".'
                : 'حدد أسعار أيام الأسبوع + أضف فترات أسعار خاصة (تغلب على الأسبوعي).',
            trailing: actionsBar(context),
          ),
          const SizedBox(height: 14),
          if (!isNew && _loadingPricing)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _border),
              ),
              child: const Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'جارٍ تحميل التسعير...',
                    style: TextStyle(
                      color: _muted,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            const Text(
              'أسعار أيام الأسبوع',
              style: TextStyle(
                fontSize: 13,
                color: _muted,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            weeklyTable(),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'معاينة السعر النهائي (أساسي + زيادة − خصم%)',
                    style: TextStyle(
                      fontSize: 13,
                      color: _muted,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () async {
                            final now = DateTime.now();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _pricePreviewDate,
                              firstDate: DateTime(now.year - 2, 1, 1),
                              lastDate: DateTime(now.year + 10, 12, 31),
                              helpText: 'اختار تاريخ للمعاينة',
                            );
                            if (picked == null) return;
                            setState(() {
                              _pricePreviewDate = _dateOnly(picked);
                            });
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _border),
                            ),
                            child: Text(
                              'التاريخ: ${_fmtDate(_pricePreviewDate)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: _textDark,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Builder(
                    builder: (_) {
                      final day = _dateOnly(_pricePreviewDate);
                      final dayName = _weekDaysAr[day.weekday % 7];
                      final ctrls = _weekPriceCtrls[dayName];

                      final baseMorning =
                          num.tryParse(ctrls?.morning.text.trim() ?? '0') ?? 0;
                      final baseEvening =
                          num.tryParse(ctrls?.evening.text.trim() ?? '0') ?? 0;
                      final baseFull =
                          num.tryParse(ctrls?.full.text.trim() ?? '0') ?? 0;

                      final basePrices = <String, num>{
                        'morning': baseMorning,
                        'evening': baseEvening,
                        'full': baseFull,
                      };

                      final pm = _calculateFinalPrice(
                        date: day,
                        slot: _Slot.morning,
                        basePrices: basePrices,
                        specials: _specialPrices,
                        discounts: _discounts,
                      );

                      final pe = _calculateFinalPrice(
                        date: day,
                        slot: _Slot.evening,
                        basePrices: basePrices,
                        specials: _specialPrices,
                        discounts: _discounts,
                      );

                      final pf = _calculateFinalPrice(
                        date: day,
                        slot: _Slot.full,
                        basePrices: basePrices,
                        specials: _specialPrices,
                        discounts: _discounts,
                      );

                      return Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _pill('صباحية: ${_money(pm)}\$'),
                          _pill('مسائية: ${_money(pe)}\$'),
                          _pill('كامل: ${_money(pf)}\$'),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'فترات أسعار خاصة',
                    style: TextStyle(
                      fontSize: 13,
                      color: _muted,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                _outlinedIconBtn(
                  label: 'إضافة فترة',
                  icon: Icons.add,
                  onTap: _openAddSpecialPriceSheet,
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_specialPrices.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _border),
                ),
                child: const Text(
                  'لا يوجد فترات أسعار خاصة. يمكنك إضافة فترة (مثال: عيد/موسم).',
                  style: TextStyle(
                    color: _muted,
                    fontWeight: FontWeight.w700,
                    height: 1.6,
                  ),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _specialPrices.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final sp = _specialPrices[i];
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                sp.title.isEmpty ? 'فترة بدون اسم' : sp.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: _textDark,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () => _openEditSpecialPriceSheet(sp),
                              icon: const Icon(Icons.edit_outlined,
                                  color: _primary),
                              tooltip: 'تعديل',
                            ),
                            IconButton(
                              onPressed: () => _deleteSpecialPrice(sp),
                              icon: const Icon(Icons.delete_outline,
                                  color: Color(0xFFB91C1C)),
                              tooltip: 'حذف',
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_fmtDate(sp.startDate)} → ${_fmtDate(sp.endDate)}',
                          style: const TextStyle(
                            color: _muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _pill('زيادة صباحية: +${sp.morning}\$'),
                            _pill('زيادة مسائية: +${sp.evening}\$'),
                            _pill('زيادة يوم كامل: +${sp.full}\$'),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        ],
      ),
    );
  }

  Widget _pill(String t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _border),
      ),
      child: Text(
        t,
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          color: _textDark,
          fontSize: 12,
        ),
      ),
    );
  }

  Future<void> _openAddSpecialPriceSheet() async {
    final sp = _SpecialPrice(
      id: '',
      title: '',
      startDate: _dateOnly(DateTime.now()),
      endDate: _dateOnly(DateTime.now()),
      morning: '0',
      evening: '0',
      full: '0',
      isActive: true,
    );

    final result = await _openSpecialPriceEditor(
      initial: sp,
      isEdit: false,
    );

    if (!mounted) return;
    if (result == null) return;

    setState(() {
      _specialPrices.add(result);
    });
  }

  Future<void> _openEditSpecialPriceSheet(_SpecialPrice sp) async {
    final copy = _SpecialPrice(
      id: sp.id,
      title: sp.title,
      startDate: sp.startDate,
      endDate: sp.endDate,
      morning: sp.morning,
      evening: sp.evening,
      full: sp.full,
      isActive: sp.isActive,
    );

    final result = await _openSpecialPriceEditor(
      initial: copy,
      isEdit: true,
    );

    if (!mounted) return;
    if (result == null) return;

    setState(() {
      sp.title = result.title;
      sp.startDate = result.startDate;
      sp.endDate = result.endDate;
      sp.morning = result.morning;
      sp.evening = result.evening;
      sp.full = result.full;
      sp.isActive = result.isActive;
    });
  }

  Future<_SpecialPrice?> _openSpecialPriceEditor({
    required _SpecialPrice initial,
    required bool isEdit,
  }) async {
    final titleCtrl = TextEditingController(text: initial.title);
    final morningCtrl = TextEditingController(text: initial.morning);
    final eveningCtrl = TextEditingController(text: initial.evening);
    final fullCtrl = TextEditingController(text: initial.full);

    DateTime start = initial.startDate;
    DateTime end = initial.endDate;
    bool active = initial.isActive;

    final result = await showModalBottomSheet<_SpecialPrice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Future<void> pickStart() async {
              final picked = await showDatePicker(
                context: sheetCtx,
                initialDate: start,
                firstDate: DateTime(DateTime.now().year - 2, 1, 1),
                lastDate: DateTime(DateTime.now().year + 10, 12, 31),
                helpText: 'تاريخ البداية',
              );
              if (picked == null) return;
              if (!Navigator.of(sheetCtx).mounted) return;

              setSheetState(() {
                start = _dateOnly(picked);
                if (end.isBefore(start)) end = start;
              });
            }

            Future<void> pickEnd() async {
              final picked = await showDatePicker(
                context: sheetCtx,
                initialDate: end,
                firstDate: DateTime(DateTime.now().year - 2, 1, 1),
                lastDate: DateTime(DateTime.now().year + 10, 12, 31),
                helpText: 'تاريخ النهاية',
              );
              if (picked == null) return;
              if (!Navigator.of(sheetCtx).mounted) return;

              setSheetState(() {
                end = _dateOnly(picked);
              });
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  16 + MediaQuery.of(sheetCtx).viewInsets.bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isEdit ? 'تعديل فترة خاصة' : 'إضافة فترة خاصة',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: _textDark,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: titleCtrl,
                        decoration: _fieldDec(
                          label: 'اسم الفترة',
                          hint: 'مثال: عيد الفطر',
                          icon: Icons.event_outlined,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: pickStart,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF9FAFB),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _border),
                                ),
                                child: Text(
                                  'بداية: ${_fmtDate(start)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: _textDark,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: pickEnd,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF9FAFB),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _border),
                                ),
                                child: Text(
                                  'نهاية: ${_fmtDate(end)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: _textDark,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: morningCtrl,
                              keyboardType: TextInputType.number,
                              decoration: _fieldDec(
                                label: 'زيادة صباحية',
                                hint: 'مثال: 300',
                                icon: Icons.wb_sunny_outlined,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: eveningCtrl,
                              keyboardType: TextInputType.number,
                              decoration: _fieldDec(
                                label: 'زيادة مسائية',
                                hint: 'مثال: 350',
                                icon: Icons.nightlight_outlined,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: fullCtrl,
                              keyboardType: TextInputType.number,
                              decoration: _fieldDec(
                                label: 'زيادة يوم كامل',
                                hint: 'مثال: 500',
                                icon: Icons.payments_outlined,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'تفعيل الفترة',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: _textDark,
                              ),
                            ),
                          ),
                          Switch(
                            value: active,
                            onChanged: (v) => setSheetState(() => active = v),
                            activeColor: _primary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _primaryBtn(
                              label: 'حفظ',
                              icon: Icons.save_outlined,
                              onTap: () {
                                final title = titleCtrl.text.trim();
                                final m = num.tryParse(morningCtrl.text.trim());
                                final e = num.tryParse(eveningCtrl.text.trim());
                                final f = num.tryParse(fullCtrl.text.trim());

                                if (title.isEmpty) {
                                  _showSnack('اكتب اسم الفترة.');
                                  return;
                                }
                                if (end.isBefore(start)) {
                                  _showSnack(
                                      'تاريخ النهاية لازم يكون بعد البداية.');
                                  return;
                                }
                                if (m == null || e == null || f == null) {
                                  _showSnack('اكتب أسعار صحيحة (أرقام).');
                                  return;
                                }

                                final out = _SpecialPrice(
                                  id: initial.id,
                                  title: title,
                                  startDate: start,
                                  endDate: end,
                                  morning: m.toString(),
                                  evening: e.toString(),
                                  full: f.toString(),
                                  isActive: active,
                                );

                                Navigator.pop(sheetCtx, out);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _outlinedIconBtn(
                              label: 'إلغاء',
                              icon: Icons.close,
                              onTap: () => Navigator.pop(sheetCtx),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    return result;
  }

  Future<void> _openAddDiscountSheet() async {
    final d = _DiscountPeriod(
      id: '',
      title: '',
      startDate: _dateOnly(DateTime.now()),
      endDate: _dateOnly(DateTime.now()),
      percent: '0',
      isActive: true,
    );

    final result = await _openDiscountEditor(
      initial: d,
      isEdit: false,
    );

    if (!mounted) return;
    if (result == null) return;

    setState(() {
      _discounts.add(result);
    });
  }

  Future<void> _openEditDiscountSheet(_DiscountPeriod d) async {
    final copy = _DiscountPeriod(
      id: d.id,
      title: d.title,
      startDate: d.startDate,
      endDate: d.endDate,
      percent: d.percent,
      isActive: d.isActive,
    );

    final result = await _openDiscountEditor(
      initial: copy,
      isEdit: true,
    );

    if (!mounted) return;
    if (result == null) return;

    setState(() {
      d.title = result.title;
      d.startDate = result.startDate;
      d.endDate = result.endDate;
      d.percent = result.percent;
      d.isActive = result.isActive;
    });
  }

  Future<void> _deleteDiscount(_DiscountPeriod d) async {
    final villaId = _selectedChaletId;
    if (villaId == null) return;

    if (d.id.trim().isEmpty) {
      setState(() => _discounts.remove(d));
      return;
    }

    try {
      await _sb.from('villa_discounts').delete().eq('id', d.id.trim());
      setState(() => _discounts.remove(d));
      _showSnack('تم حذف فترة الخصم.');
    } catch (_) {
      _showSnack('تعذر حذف فترة الخصم.');
    }
  }

  Future<_DiscountPeriod?> _openDiscountEditor({
    required _DiscountPeriod initial,
    required bool isEdit,
  }) async {
    final titleCtrl = TextEditingController(text: initial.title);
    final percentCtrl = TextEditingController(text: initial.percent);

    DateTime start = initial.startDate;
    DateTime end = initial.endDate;
    bool active = initial.isActive;

    final result = await showModalBottomSheet<_DiscountPeriod>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (_, setSheetState) {
            Future<void> pickStart() async {
              final picked = await showDatePicker(
                context: sheetCtx,
                initialDate: start,
                firstDate: DateTime(DateTime.now().year - 2, 1, 1),
                lastDate: DateTime(DateTime.now().year + 10, 12, 31),
                helpText: 'بداية الخصم',
              );
              if (picked == null) return;

              setSheetState(() {
                start = _dateOnly(picked);
                if (end.isBefore(start)) end = start;
              });
            }

            Future<void> pickEnd() async {
              final picked = await showDatePicker(
                context: sheetCtx,
                initialDate: end,
                firstDate: DateTime(DateTime.now().year - 2, 1, 1),
                lastDate: DateTime(DateTime.now().year + 10, 12, 31),
                helpText: 'نهاية الخصم',
              );
              if (picked == null) return;
              if (!Navigator.of(sheetCtx).mounted) return;

              setSheetState(() {
                end = _dateOnly(picked);
              });
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  16 + MediaQuery.of(sheetCtx).viewInsets.bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isEdit ? 'تعديل فترة خصم' : 'إضافة فترة خصم',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: _textDark,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: titleCtrl,
                        decoration: _fieldDec(
                          label: 'اسم الخصم',
                          hint: 'مثال: خصم الشتوية',
                          icon: Icons.percent_outlined,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: pickStart,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF9FAFB),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _border),
                                ),
                                child: Text(
                                  'بداية: ${_fmtDate(start)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: _textDark,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: pickEnd,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF9FAFB),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _border),
                                ),
                                child: Text(
                                  'نهاية: ${_fmtDate(end)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: _textDark,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: percentCtrl,
                        keyboardType: TextInputType.number,
                        decoration: _fieldDec(
                          label: 'نسبة الخصم %',
                          hint: 'مثال: 5',
                          icon: Icons.percent,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'تفعيل الخصم',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: _textDark,
                              ),
                            ),
                          ),
                          Switch(
                            value: active,
                            onChanged: (v) => setSheetState(() => active = v),
                            activeColor: _primary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _primaryBtn(
                              label: 'حفظ',
                              icon: Icons.save_outlined,
                              onTap: () {
                                final title = titleCtrl.text.trim();
                                final p = num.tryParse(percentCtrl.text.trim());

                                if (title.isEmpty) {
                                  _showSnack('اكتب اسم الخصم.');
                                  return;
                                }
                                if (end.isBefore(start)) {
                                  _showSnack(
                                      'تاريخ نهاية الخصم لازم يكون بعد البداية.');
                                  return;
                                }
                                if (p == null || p < 0 || p > 100) {
                                  _showSnack(
                                      'نسبة الخصم لازم تكون رقم بين 0 و 100.');
                                  return;
                                }

                                if (active) {
                                  for (final other in _discounts) {
                                    if (!other.isActive) continue;

                                    if (isEdit &&
                                        initial.id.trim().isNotEmpty) {
                                      if (other.id == initial.id) continue;
                                    }

                                    if (_rangesOverlap(start, end,
                                        other.startDate, other.endDate)) {
                                      _showSnack(
                                          'الفترة بتتداخل مع فترة خصم ثانية. عدّل التواريخ.');
                                      return;
                                    }
                                  }
                                }

                                final out = _DiscountPeriod(
                                  id: initial.id,
                                  title: title,
                                  startDate: start,
                                  endDate: end,
                                  percent: p.toString(),
                                  isActive: active,
                                );

                                Navigator.pop(sheetCtx, out);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _outlinedIconBtn(
                              label: 'إلغاء',
                              icon: Icons.close,
                              onTap: () => Navigator.pop(sheetCtx),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    return result;
  }

  // =========================
  // Availability UI section
  // =========================
  Widget _availabilitySection() {
    final id = _selectedChaletId;
    if (id == null) return const SizedBox.shrink();

    final days = _daysInMonth(_monthAnchor);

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

    String dateLabel(DateTime d) {
      final y = d.year.toString().padLeft(4, '0');
      final m = d.month.toString().padLeft(2, '0');
      final day = d.day.toString().padLeft(2, '0');
      return '$y-$m-$day';
    }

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
          Row(
            children: [
              Expanded(
                child: _sectionHeader(
                  icon: Icons.calendar_month_outlined,
                  title: 'التوفر والحجوزات',
                  hint:
                      'اضغط على أي يوم لإدارة الإغلاق (صباحية/مسائية/يوم كامل). المحجوز لا يمكن تغييره من هنا.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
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
              const SizedBox(width: 10),
              SizedBox(
                height: 40,
                child: OutlinedButton.icon(
                  onPressed: _pickMonth,
                  icon: const Icon(Icons.calendar_today_outlined,
                      size: 18, color: _primary),
                  label: const Text(
                    'اختيار شهر',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: _primary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    backgroundColor: Colors.white,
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
            child: const Text(
              'الألوان: أخضر متاح - برتقالي مغلق - أحمر محجوز',
              style: TextStyle(
                color: _muted,
                fontWeight: FontWeight.w700,
                height: 1.6,
              ),
            ),
          ),
          const SizedBox(height: 12),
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

              return InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _openDaySheet(d),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${dateLabel(d)} - $fullLabel',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: _textDark,
                          ),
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
  // Media UI helpers (Sharb-like)
  // =========================
  Widget _mediaGrid() {
    final id = _selectedChaletId;
    final isNew = id == null;

    if (_loadingMedia) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _border),
        ),
        child: const Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text(
              'جارٍ تحميل الميديا...',
              style: TextStyle(
                color: _muted,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
    }

    final existingImages = _existingMedia
        .where((e) => e.mediaType == 'image')
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final existingVideo = _existingMedia
        .where((e) => e.mediaType == 'video')
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    _VillaMediaItem? existingImageAt(int idx) {
      if (idx < 0 || idx >= existingImages.length) return null;
      return existingImages[idx];
    }

    _VillaMediaItem? existingVideoItem() {
      if (existingVideo.isEmpty) return null;
      return existingVideo.first;
    }

    final w = MediaQuery.of(context).size.width;
    final crossAxisCount = w >= 700 ? 3 : 2;

    Widget xBtn(VoidCallback onTap) {
      return InkWell(
        onTap: _savingMediaOps ? null : onTap,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.92),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _border),
          ),
          child: const Icon(Icons.close, size: 16, color: _textDark),
        ),
      );
    }

    Widget coverBadge({required bool selected}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? _primary : Colors.white.withOpacity(0.92),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? _primary : _border),
        ),
        child: Text(
          selected ? 'غلاف' : 'تعيين غلاف',
          style: TextStyle(
            color: selected ? Colors.white : _textDark,
            fontWeight: FontWeight.w900,
            fontSize: 11,
          ),
        ),
      );
    }

    Widget emptyTile({required String label, required VoidCallback onTap}) {
      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _savingMediaOps ? null : onTap,
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _border),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: _primary.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _border),
                  ),
                  child: const Icon(Icons.add, color: _primary, size: 22),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget imageTile({
      required int index,
      _VillaMediaItem? existing,
      XFile? local,
    }) {
      final isLocal = existing == null && local != null;
      final isExisting = existing != null;

      final isCoverExisting = isExisting && existing.isCover;
      final isCoverLocal = isLocal && _pendingCoverIndex == index;
      final isCover = isCoverExisting || isCoverLocal;

      Widget imgChild() {
        if (isExisting) {
          return Image.network(
            existing.url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) {
              return const Center(
                child: Icon(Icons.broken_image_outlined, color: _muted),
              );
            },
          );
        }

        if (isLocal && local != null) {
          if (kIsWeb) {
            return FutureBuilder<Uint8List?>(
              future: _getWebBytes(local!),
              builder: (_, snap) {
                final b = snap.data;
                if (b == null) {
                  return const Center(
                    child: Text(
                      'تحميل...',
                      style: TextStyle(
                        color: _muted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  );
                }
                return Image.memory(b, fit: BoxFit.cover);
              },
            );
          }

          return Image.file(
            File(local!.path),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) {
              return const Center(
                child: Icon(Icons.broken_image_outlined, color: _muted),
              );
            },
          );
        }

        return const SizedBox.shrink();
      }

      final VoidCallback onTap = () {
        if (isExisting) {
          _setAsCover(existing);
          return;
        }
        if (isLocal) {
          _selectCoverSlot(index);
          return;
        }
        _pickImageForSlot(index);
      };

      final VoidCallback onDelete = () {
        if (isExisting) {
          _deleteExistingMedia(existing);
          return;
        }
        _removeImageSlot(index);
      };

      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: isCover ? _primary : _border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                imgChild(),
                Positioned(
                  top: 10,
                  left: 10,
                  child: xBtn(onDelete),
                ),
                Positioned(
                  bottom: 10,
                  right: 10,
                  child: InkWell(
                    onTap: () {
                      if (isExisting) {
                        _setAsCover(existing);
                        return;
                      }
                      if (isLocal) {
                        _selectCoverSlot(index);
                        return;
                      }
                      _pickImageForSlot(index);
                    },
                    child: coverBadge(selected: isCover),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget videoTile({
      _VillaMediaItem? existing,
      XFile? local,
    }) {
      final isExisting = existing != null;
      final isLocal = existing == null && local != null;

      final VoidCallback onTap = () {
        if (isExisting) {
          _replaceExistingMedia(existing);
          return;
        }
        _pickVideoSlot();
      };

      final VoidCallback onDelete = () {
        if (isExisting) {
          _deleteExistingMedia(existing);
          return;
        }
        _removeVideoSlot();
      };

      Widget content() {
        if (isExisting) {
          return Container(
            alignment: Alignment.center,
            child: const Icon(
              Icons.play_circle_outline,
              size: 54,
              color: _primary,
            ),
          );
        }
        if (isLocal) {
          return Container(
            alignment: Alignment.center,
            child: const Icon(
              Icons.play_circle_outline,
              size: 54,
              color: _primary,
            ),
          );
        }
        return const SizedBox.shrink();
      }

      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                content(),
                Positioned(
                  top: 10,
                  left: 10,
                  child: xBtn(onDelete),
                ),
                Positioned(
                  bottom: 10,
                  right: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: _border),
                    ),
                    child: const Text(
                      'فيديو',
                      style: TextStyle(
                        color: _textDark,
                        fontWeight: FontWeight.w900,
                        fontSize: 11,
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

    final tiles = <Widget>[];

    for (var i = 0; i < 5; i++) {
      final ex = existingImageAt(i);
      final loc = _imageSlots[i];
      if (ex != null) {
        tiles.add(imageTile(index: i, existing: ex, local: null));
      } else if (loc != null) {
        tiles.add(imageTile(index: i, existing: null, local: loc));
      } else {
        tiles.add(emptyTile(
            label: 'صورة ${i + 1}', onTap: () => _pickImageForSlot(i)));
      }
    }

    final exVid = existingVideoItem();
    if (exVid != null) {
      tiles.add(videoTile(existing: exVid, local: null));
    } else if (_videoSlot != null) {
      tiles.add(videoTile(existing: null, local: _videoSlot));
    } else {
      tiles.add(emptyTile(label: 'فيديو', onTap: _pickVideoSlot));
    }

    final hasAnyExisting = _existingMedia.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasAnyExisting)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _border),
            ),
            child: const Text(
              'يمكنك حذف أي صورة واستبدالها بصورة جديدة.',
              style: TextStyle(
                color: _muted,
                fontWeight: FontWeight.w700,
                height: 1.6,
              ),
            ),
          ),
        if (hasAnyExisting) const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: tiles.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.0,
          ),
          itemBuilder: (_, i) => tiles[i],
        ),
      ],
    );
  }

  // =========================
  // Main content
  // =========================
  Widget _main() {
    final isNew = _selectedChaletId == null;

    return Form(
      key: _formKey,
      child: Column(
        children: [
          _card(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isNew
                            ? 'إضافة شاليه جديد'
                            : 'تعديل: ${_chalets[_selectedIndex].name}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: _textDark,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'املأ البيانات وارفع الصور/الفيديو وحدد الأسعار والموقع والمرافق.',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: _muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _primaryBtn(
                  label: _savingChalet ? 'جارٍ الحفظ' : 'حفظ',
                  icon: Icons.save_outlined,
                  onTap: _savingChalet ? () {} : _saveChalet,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  icon: Icons.info_outline,
                  title: 'معلومات الشاليه',
                  hint: 'الاسم، الوصف، والسعة.',
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _nameCtrl,
                  decoration: _fieldDec(
                    label: 'اسم الشاليه',
                    hint: 'مثال: شاليه فاخر بإطلالة على البحر',
                    icon: Icons.home_outlined,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _descCtrl,
                  maxLines: 4,
                  decoration: _fieldDec(
                    label: 'وصف الشاليه',
                    hint: 'اكتب وصفًا تفصيليًا…',
                    icon: Icons.description_outlined,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _guestsCtrl,
                  keyboardType: TextInputType.number,
                  decoration: _fieldDec(
                    label: 'عدد الضيوف',
                    hint: 'مثال: 12',
                    icon: Icons.people_outline,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: _fieldDec(
                    label: 'رقم الهاتف للتواصل',
                    hint: 'مثال: +970599000000',
                    icon: Icons.phone_outlined,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _facebookCtrl,
                  decoration: _fieldDec(
                    label: 'رابط فيسبوك',
                    hint: 'https://facebook.com/yourpage',
                    icon: Icons.facebook,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _instagramCtrl,
                  decoration: _fieldDec(
                    label: 'رابط انستجرام',
                    hint: 'https://instagram.com/yourpage',
                    icon: Icons.camera_alt_outlined,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _pricingSection(),
          const SizedBox(height: 14),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  icon: Icons.perm_media_outlined,
                  title: 'الميديا',
                  hint: 'اختر 5 صور وفيديو واحد',
                  trailing: (!isNew)
                      ? SizedBox(
                          height: 38,
                          child: OutlinedButton.icon(
                            onPressed:
                                _loadingMedia ? null : _loadMediaForSelected,
                            icon: const Icon(Icons.refresh,
                                size: 18, color: _primary),
                            label: const Text(
                              'تحديث',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: _primary,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: _border),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              backgroundColor: Colors.white,
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: 14),
                _mediaGrid(),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  icon: Icons.percent,
                  title: 'فترات الخصم',
                  hint:
                      'خصم واحد % على فترة كاملة (يؤثر على صباحي/مسائي/كامل).',
                  trailing: _outlinedIconBtn(
                    label: 'إضافة فترة خصم',
                    icon: Icons.add,
                    onTap: _openAddDiscountSheet,
                  ),
                ),
                const SizedBox(height: 14),
                if (_discounts.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _border),
                    ),
                    child: const Text(
                      'لا يوجد فترات خصم بعد. أضف فترة (مثال: خصم 5% للأسبوع القادم).',
                      style: TextStyle(
                        color: _muted,
                        fontWeight: FontWeight.w700,
                        height: 1.6,
                      ),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _discounts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final d = _discounts[i];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    d.title.isEmpty ? 'خصم بدون اسم' : d.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      color: _textDark,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _openEditDiscountSheet(d),
                                  icon: const Icon(Icons.edit_outlined,
                                      color: _primary),
                                  tooltip: 'تعديل',
                                ),
                                IconButton(
                                  onPressed: () => _deleteDiscount(d),
                                  icon: const Icon(Icons.delete_outline,
                                      color: Color(0xFFB91C1C)),
                                  tooltip: 'حذف',
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${_fmtDate(d.startDate)} → ${_fmtDate(d.endDate)}',
                              style: const TextStyle(
                                color: _muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            _pill('خصم: -${d.percent}%'),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  icon: Icons.location_on_outlined,
                  title: 'الموقع',
                  hint: 'العنوان ورابط خرائط جوجل',
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _locationCtrl,
                  decoration: _fieldDec(
                    label: 'الموقع',
                    hint: 'مثال: طولكرم - فلسطين',
                    icon: Icons.place_outlined,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _detailsLocationCtrl,
                  maxLines: 2,
                  decoration: _fieldDec(
                    label: 'تفاصيل الموقع',
                    hint: 'أدخل الموقع التفصيلي',
                    icon: Icons.my_location_outlined,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _mapsCtrl,
                  decoration: _fieldDec(
                    label: 'رابط خرائط جوجل',
                    hint: 'الصق رابط المشاركة من Google Maps',
                    icon: Icons.link_outlined,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader(
                  icon: Icons.checklist_outlined,
                  title: 'المرافق',
                  hint: 'اختار المرافق المتوفرة بالشاليه',
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: _amenities.map((a) {
                    final selected = _selectedAmenities.contains(a);
                    return FilterChip(
                      label: Text(
                        a,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: selected ? _primary : _textDark,
                        ),
                      ),
                      selected: selected,
                      onSelected: (v) {
                        setState(() {
                          if (v) {
                            _selectedAmenities.add(a);
                          } else {
                            _finalRemoveAmenity(a);
                          }
                        });
                      },
                      selectedColor: _primary.withOpacity(0.12),
                      checkmarkColor: _primary,
                      backgroundColor: const Color(0xFFF9FAFB),
                      side: const BorderSide(color: _border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _primaryBtn(
                  label: isNew ? 'إضافة' : 'حفظ',
                  icon: isNew ? Icons.add_circle_outline : Icons.save_outlined,
                  onTap: _savingChalet ? () {} : _saveChalet,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _outlinedIconBtn(
                  label: 'تفريغ البيانات',
                  icon: Icons.refresh,
                  onTap: _switchToNewChalet,
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
        ],
      ),
    );
  }

  void _finalRemoveAmenity(String a) {
    _selectedAmenities.remove(a);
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
          centerTitle: false,
          iconTheme: const IconThemeData(color: _textDark),
          title: const Text(
            'منصة المضيفين',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: _textDark,
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'تحديث البيانات',
              onPressed: _loadingChalets ? null : _loadMyChaletsFromDb,
              icon: const Icon(Icons.refresh, color: _textDark),
            ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, c) {
            final isWide = c.maxWidth >= 1100;

            if (isWide) {
              return Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    SizedBox(width: 360, child: _sidebar()),
                    const SizedBox(width: 16),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _main(),
                      ),
                    ),
                  ],
                ),
              );
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  SizedBox(height: 420, child: _sidebar()),
                  const SizedBox(height: 16),
                  _main(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// =========================
// Availability types
// =========================
enum _Slot { morning, evening, full }

enum _SlotState { available, booked, blocked }

// =========================
// Pricing helpers (controllers + model)
// =========================
class _DayPriceCtrls {
  final TextEditingController morning = TextEditingController();
  final TextEditingController evening = TextEditingController();
  final TextEditingController full = TextEditingController();

  void dispose() {
    morning.dispose();
    evening.dispose();
    full.dispose();
  }
}

class _SpecialPrice {
  String id;
  String title;
  DateTime startDate;
  DateTime endDate;
  String morning;
  String evening;
  String full;
  bool isActive;

  _SpecialPrice({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.morning,
    required this.evening,
    required this.full,
    required this.isActive,
  });
}

class _DiscountPeriod {
  String id;
  String title;
  DateTime startDate;
  DateTime endDate;
  String percent;
  bool isActive;

  _DiscountPeriod({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.percent,
    required this.isActive,
  });
}

// =========================
// Media model
// =========================
class _VillaMediaItem {
  final String id;
  final String villaId;
  String url;
  final String mediaType;
  bool isCover;
  final int sortOrder;

  _VillaMediaItem({
    required this.id,
    required this.villaId,
    required this.url,
    required this.mediaType,
    required this.isCover,
    required this.sortOrder,
  });
}

// =========================
// Model
// =========================
class HostChalet {
  final String id;
  final String name;
  final String description;
  final int guests;

  final String? location;
  final String? googleMapsUrl;
  final String? locationDetails;
  final String? contactPhone;
  final String? facebookUrl;
  final String? instagramUrl;

  final Set<String> amenities;

  const HostChalet({
    required this.id,
    required this.name,
    required this.description,
    required this.guests,
    this.location,
    this.googleMapsUrl,
    this.locationDetails, // ⭐ ضيف هاي
    this.contactPhone,
    this.facebookUrl,
    this.instagramUrl,
    required this.amenities,
  });

  HostChalet copyWith({
    String? name,
    String? description,
    int? guests,
    String? location,
    String? locationDetails,
    String? contactPhone,
    String? facebookUrl,
    String? instagramUrl,
    String? googleMapsUrl,
    Set<String>? amenities,
  }) {
    return HostChalet(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      guests: guests ?? this.guests,
      location: location ?? this.location,
      locationDetails: locationDetails ?? this.locationDetails,
      contactPhone: contactPhone ?? this.contactPhone,
      facebookUrl: facebookUrl ?? this.facebookUrl,
      instagramUrl: instagramUrl ?? this.instagramUrl,
      googleMapsUrl: googleMapsUrl ?? this.googleMapsUrl,
      amenities: amenities ?? this.amenities,
    );
  }
}
