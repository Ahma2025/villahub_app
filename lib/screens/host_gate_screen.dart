import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'host_dashboard_screen.dart';

class HostGateScreen extends StatefulWidget {
  const HostGateScreen({super.key});

  @override
  State<HostGateScreen> createState() => _HostGateScreenState();
}

class _HostGateScreenState extends State<HostGateScreen> {
  final SupabaseClient _sb = Supabase.instance.client;

  Future<String> _loadHostStatus() async {
    final user = _sb.auth.currentUser;
    if (user == null) return 'no_user';

    // عدّل اسم الجدول/العمود حسب الداتا بيس عندك
    final res = await _sb
        .from('profiles')
        .select('host_status')
        .eq('id', user.id)
        .maybeSingle();

    final status = (res?['host_status'] ?? 'pending').toString();
    return status;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _loadHostStatus(),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final status = (snap.data ?? 'pending').toLowerCase();

        if (status == 'approved') {
          return const HostDashboardScreen();
        }

        // pending / rejected / anything else
        return const HostPendingScreen();
      },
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
        backgroundColor: const Color(0xFFF6F7FB),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'قيد المراجعة',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0B2A4A),
            ),
          ),
        ),
        body: Padding(
          padding: const EdgeInsets.all(18),
          child: Center(
            child: Container(
              width: 520,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5E7EB)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0A000000),
                    blurRadius: 16,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.hourglass_top_rounded,
                      size: 54, color: Color(0xFF7C5CFA)),
                  SizedBox(height: 12),
                  Text(
                    'حسابك كمضيف قيد المراجعة من قبل الإدارة',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0B2A4A),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'تم استلام طلبك، وسيتم تفعيله فور الانتهاء من المراجعة. في حال احتجت أي مساعدة أو استفسار، يمكنك التواصل مع الدعم على الرقم التالي:',
                    style: TextStyle(
                      height: 1.7,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF6B7280),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: 10),
                  Text(
                    '0599039704',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF7C5CFA),
                    ),
                    textAlign: TextAlign.center,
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
