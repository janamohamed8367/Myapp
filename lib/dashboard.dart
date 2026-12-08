import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

// ---------- الألوان والحالات (انقليها هنا وامسحيها من main.dart) ----------
const green = Color(0xFF1F3D2B), green2 = Color(0xFF2C5238), gold = Color(0xFFC9A56B);
const cream = Color(0xFFF3F3F1), mute = Color(0xFF7B857E);

const statuses = {
  'inprogress': ['جاري التنفيذ', 0xFFC9B08A],
  'delivered': ['تم التسليم', 0xFF4AA3DD],
  'accepted': ['مقبولة', 0xFF3F9A4F],
  'returned': ['مرتجعة', 0xFFE8827F],
};

typedef Piece = Map<String, dynamic>;

class Mini {
  final String value, label;
  final Color color;
  const Mini(this.value, this.label, this.color);
}

// ---------- إعدادات كل دور ----------
class RoleConfig {
  final String appTitle, badge, welcomeSub, heroTitle, heroSub, statsTitle, statsSub, emptyText;
  final String Function(String name) greeting;
  final String heroUnit;
  final num Function(List<Piece>) heroValue;
  final List<Mini> Function(List<Piece>) minis;
  final List<String> tabs; // مفاتيح الحالات اللي هتظهر كتابات
  final bool seesAll; // المشرف والمالك بيشوفوا كل القطع
  final bool canReview; // المشرف يقدر يقبل/يرجّع

  const RoleConfig({
    required this.appTitle,
    required this.badge,
    required this.greeting,
    required this.welcomeSub,
    required this.heroTitle,
    required this.heroSub,
    required this.heroUnit,
    required this.heroValue,
    required this.minis,
    required this.statsTitle,
    required this.statsSub,
    required this.emptyText,
    required this.tabs,
    this.seesAll = false,
    this.canReview = false,
  });
}

int _count(List<Piece> p, String k) => p.where((e) => e['status'] == k).length;
num _sumUnpaid(List<Piece> p) =>
    p.where((e) => e['status'] == 'accepted' && e['paid'] != true).fold<num>(0, (a, e) => a + (e['price'] ?? 0));

const orange = Color(0xFFF0A67A), lightGreen = Color(0xFF7ED58F);

final configs = <String, RoleConfig>{
  'worker': RoleConfig(
    appTitle: 'مساحة العاملة',
    badge: 'عاملة',
    greeting: (n) => 'مرحباً، $n (العاملة)',
    welcomeSub: 'متابعة القطع المسندة إليكِ ورصيد محفظتك',
    heroTitle: 'رصيد محفظتك',
    heroSub: 'أرباح معتمدة من القطع المقبولة وجاهزة للصرف',
    heroUnit: 'ج.م',
    heroValue: _sumUnpaid,
    minis: (p) => [
      Mini('${_count(p, 'inprogress')}', 'قيد التنفيذ', orange),
      Mini('${_count(p, 'accepted')}', 'مقبولة', lightGreen),
      Mini('${_count(p, 'returned')}', 'مرتجعة', orange),
    ],
    statsTitle: 'إحصائيات إنتاجي ومهامي',
    statsSub: 'ملخص حالة القطع المسندة إليكِ',
    emptyText: 'لا توجد قطع في هذه الحالة',
    tabs: ['inprogress', 'returned', 'accepted'],
  ),
  'supervisor': RoleConfig(
    appTitle: 'مساحة المشرف',
    badge: 'مشرف',
    greeting: (n) => 'مرحباً، $n (المشرف)',
    welcomeSub: 'متابعة العاملات ومراجعة جودة القطع',
    heroTitle: 'بانتظار مراجعتك',
    heroSub: 'قطع سلّمتها العاملات وتنتظر القبول أو الإرجاع',
    heroUnit: 'قطعة',
    heroValue: (p) => _count(p, 'delivered'),
    minis: (p) => [
      Mini('${_count(p, 'inprogress')}', 'قيد التنفيذ', orange),
      Mini('${_count(p, 'accepted')}', 'مقبولة', lightGreen),
      Mini('${_count(p, 'returned')}', 'مرتجعة', orange),
    ],
    statsTitle: 'إحصائيات الإنتاج والجودة',
    statsSub: 'ملخص حالة كل القطع',
    emptyText: 'لا توجد قطع في هذه الحالة',
    tabs: ['delivered', 'inprogress', 'returned'],
    seesAll: true,
    canReview: true,
  ),
  'owner': RoleConfig(
    appTitle: 'لوحة المالك',
    badge: 'مالك',
    greeting: (n) => 'مرحباً، $n (المالك)',
    welcomeSub: 'نظرة عامة على الإنتاج والحسابات',
    heroTitle: 'مستحقات العاملات',
    heroSub: 'إجمالي القطع المقبولة التي لم تُصرف بعد',
    heroUnit: 'ج.م',
    heroValue: _sumUnpaid,
    minis: (p) => [
      Mini('${p.length}', 'إجمالي القطع', orange),
      Mini('${_count(p, 'accepted')}', 'مقبولة', lightGreen),
      Mini('${_count(p, 'returned')}', 'مرتجعة', orange),
    ],
    statsTitle: 'أداء الإنتاج الكلي',
    statsSub: 'ملخص حالة كل القطع في الورشة',
    emptyText: 'لا توجد قطع في هذه الحالة',
    tabs: ['inprogress', 'accepted', 'returned'],
    seesAll: true,
  ),
};

// ---------- الداش بورد المشترك ----------
class RoleDashboard extends StatefulWidget {
  final String role, uid, name; // role: worker | supervisor | owner
  const RoleDashboard({super.key, required this.role, required this.uid, required this.name});
  @override
  State<RoleDashboard> createState() => _RoleDashboardState();
}

class _RoleDashboardState extends State<RoleDashboard> {
  late String tab = cfg.tabs.first;
  int navIndex = 0;

  RoleConfig get cfg => configs[widget.role]!;

  BoxDecoration cardDeco() => BoxDecoration(
      color: Colors.white, borderRadius: BorderRadius.circular(22), border: Border.all(color: const Color(0xFFECECEC)));

  Widget iconBox(IconData i, {Color bg = const Color(0xFFECEEEA), Color fg = green, double r = 23}) =>
      Container(width: 46, height: 46, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(r)), child: Icon(i, color: fg));

  Query<Map<String, dynamic>> get piecesQuery {
    final c = FirebaseFirestore.instance.collection('pieces');
    return cfg.seesAll ? c : c.where('workerId', isEqualTo: widget.uid);
  }

  Future<void> review(String id, String status) =>
      FirebaseFirestore.instance.collection('pieces').doc(id).update({'status': status});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _appBar(),
      body: navIndex == 0 ? _home() : const Center(child: Text('قريباً...', style: TextStyle(color: mute, fontSize: 18))),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: green,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30), side: const BorderSide(color: gold, width: 2)),
        onPressed: () {},
        icon: const Icon(Icons.smart_toy, color: gold),
        label: const Text('مساعد AI', style: TextStyle(color: gold, fontWeight: FontWeight.w800, fontSize: 18)),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navIndex,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: green,
        unselectedItemColor: mute,
        backgroundColor: Colors.white,
        onTap: (i) => setState(() => navIndex = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'الرئيسية'),
          BottomNavigationBarItem(icon: Icon(Icons.dashboard_outlined), label: 'المخزن'),
          BottomNavigationBarItem(icon: Icon(Icons.fact_check_outlined), label: 'الجودة'),
          BottomNavigationBarItem(icon: Icon(Icons.account_balance_wallet_outlined), label: 'الحسابات'),
          BottomNavigationBarItem(icon: Icon(Icons.settings_outlined), label: 'الإعدادات'),
        ],
      ),
    );
  }

  PreferredSizeWidget _appBar() => AppBar(
    backgroundColor: cream,
    elevation: 0,
    scrolledUnderElevation: 0,
    titleSpacing: 16,
    title: Row(children: [
      Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(color: green, shape: BoxShape.circle, border: Border.all(color: gold, width: 2)),
          child: const Icon(Icons.auto_awesome, color: gold)),
      const SizedBox(width: 10),
      Text(cfg.appTitle, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22)),
    ]),
    actions: [
      StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('notifications')
            .where('userId', isEqualTo: widget.uid)
            .where('read', isEqualTo: false)
            .snapshots(),
        builder: (c, n) => Badge(
          isLabelVisible: (n.data?.size ?? 0) > 0,
          label: Text('${n.data?.size ?? 0}'),
          child: IconButton(icon: const Icon(Icons.notifications_none, size: 28), onPressed: () {}),
        ),
      ),
      const SizedBox(width: 8),
      IconButton(icon: const Icon(Icons.logout), onPressed: FirebaseAuth.instance.signOut),
    ],
  );

  Widget _home() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: piecesQuery.snapshots(),
      builder: (c, s) {
        final pieces = s.data?.docs.map((d) => <String, dynamic>{...d.data(), 'id': d.id}).toList() ?? <Piece>[];
        int count(String k) => _count(pieces, k);
        final rows = pieces.where((p) => p['status'] == tab).toList();
        final maxC = [for (final k in statuses.keys) count(k)].fold<int>(1, (a, b) => b > a ? b : a);

        return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 100), children: [
          _welcome(),
          const SizedBox(height: 16),
          _hero(pieces),
          const SizedBox(height: 16),
          _stats(pieces, count, maxC),
          const SizedBox(height: 16),
          _tabs(count),
          const SizedBox(height: 14),
          _list(rows),
        ]);
      },
    );
  }

  Widget _welcome() => Container(
    padding: const EdgeInsets.all(16),
    decoration: cardDeco(),
    child: Row(children: [
      iconBox(Icons.auto_fix_high),
      const SizedBox(width: 12),
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cfg.greeting(widget.name), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(cfg.welcomeSub, style: const TextStyle(color: mute, fontSize: 13)),
          ])),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFFBF4E9), border: Border.all(color: gold, width: 1.5), borderRadius: BorderRadius.circular(20)),
        child: Text(cfg.badge, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF8A6A35))),
      ),
    ]),
  );

  Widget _hero(List<Piece> pieces) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [green2, green]),
        borderRadius: BorderRadius.circular(26)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(cfg.heroTitle, style: const TextStyle(color: Colors.white, fontSize: 18))),
        Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.account_balance_wallet_outlined, color: gold)),
      ]),
      const SizedBox(height: 8),
      Text('${cfg.heroValue(pieces).toStringAsFixed(0)} ${cfg.heroUnit}',
          style: const TextStyle(color: gold, fontSize: 44, fontWeight: FontWeight.w800)),
      Text(cfg.heroSub, style: const TextStyle(color: Color(0xFF9FC7A8), fontSize: 14)),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(18)),
        child: Row(children: [for (final m in cfg.minis(pieces)) _mini(m)]),
      ),
    ]),
  );

  Widget _mini(Mini m) => Expanded(
    child: Column(children: [
      Text(m.value, style: TextStyle(color: m.color, fontSize: 22, fontWeight: FontWeight.w800)),
      Text(m.label, style: const TextStyle(color: Color(0xFFB9D3BF), fontSize: 14)),
    ]),
  );

  Widget _stats(List<Piece> pieces, int Function(String) count, int maxC) => Container(
    padding: const EdgeInsets.all(16),
    decoration: cardDeco(),
    child: Column(children: [
      Row(children: [
        iconBox(Icons.bar_chart, r: 12),
        const SizedBox(width: 12),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(cfg.statsTitle, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              Text(cfg.statsSub, style: const TextStyle(color: mute, fontSize: 13)),
            ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          decoration: BoxDecoration(color: const Color(0xFFEAF6EC), border: Border.all(color: const Color(0xFFA8D5B0)), borderRadius: BorderRadius.circular(20)),
          child: Text('${pieces.length} قطعة', style: const TextStyle(color: Color(0xFF3F9A4F), fontWeight: FontWeight.w700, fontSize: 13)),
        ),
      ]),
      const SizedBox(height: 14),
      SizedBox(
        height: 160,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final k in ['returned', 'accepted', 'delivered', 'inprogress'])
            Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Text('${count(k)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  AnimatedContainer(
                      duration: const Duration(milliseconds: 400),
                      width: 40,
                      height: 6 + count(k) / maxC * 90,
                      decoration: BoxDecoration(color: Color(statuses[k]![1] as int), borderRadius: BorderRadius.circular(6))),
                  const SizedBox(height: 6),
                  Text(statuses[k]![0] as String, style: const TextStyle(color: mute, fontSize: 12)),
                ])),
        ]),
      ),
    ]),
  );

  Widget _tabs(int Function(String) count) => Row(children: [
    for (final k in cfg.tabs)
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: GestureDetector(
            onTap: () => setState(() => tab = k),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: tab == k ? green : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE3E3E0))),
              child: Text('${_tabLabel(k)} (${count(k)})',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: tab == k ? Colors.white : Colors.black87)),
            ),
          ),
        ),
      ),
  ]);

  String _tabLabel(String k) => switch (k) {
    'inprogress' => 'قيد التنفيذ',
    'delivered' => 'بانتظار المراجعة',
    'accepted' => 'المقبولة',
    'returned' => 'مرتجعة',
    _ => k,
  };

  Widget _list(List<Piece> rows) => Container(
    padding: const EdgeInsets.all(16),
    decoration: cardDeco(),
    child: rows.isEmpty
        ? Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
            child: Column(children: [
              const Icon(Icons.assignment_outlined, size: 40, color: mute),
              Text(cfg.emptyText, style: const TextStyle(color: mute)),
            ])))
        : Column(children: [
      for (final p in rows)
        Column(children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p['title'] ?? 'قطعة'),
            subtitle: Text('${p['orderNo'] ?? ''}'),
            trailing: Text('${p['price'] ?? 0} ج.م', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          if (cfg.canReview && p['status'] == 'delivered')
            Row(children: [
              Expanded(
                  child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF3F9A4F)),
                      onPressed: () => review(p['id'], 'accepted'),
                      child: const Text('قبول'))),
              const SizedBox(width: 8),
              Expanded(
                  child: OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFE8827F)),
                      onPressed: () => review(p['id'], 'returned'),
                      child: const Text('إرجاع'))),
            ]),
          const Divider(height: 20),
        ]),
    ]),
  );
}
