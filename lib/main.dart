import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'firebase_options.dart'; // ينتج من: flutterfire configure
import 'dashboard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'مساحة العاملة',
    theme: ThemeData(scaffoldBackgroundColor: cream, colorSchemeSeed: green, useMaterial3: true),
    builder: (c, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    home: const AuthGate(),
  );
}

// ---------- تسجيل الدخول وفحص الصلاحية ----------
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  Widget _message(String text) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text),
          TextButton(
            onPressed: () => FirebaseAuth.instance.signOut(),
            child: const Text('تسجيل الخروج'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final user = authSnapshot.data;
        if (user == null) return const LoginPage();

        final phone = user.phoneNumber;
        if (phone == null) {
          return const Scaffold(
            body: Center(child: Text('رقم الهاتف غير متاح')),
          );
        }

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('users').doc(phone).snapshots(),
          builder: (context, userSnapshot) {
            if (userSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }

            if (userSnapshot.hasError) {
              return const Scaffold(
                body: Center(child: Text('حدث خطأ أثناء تحميل بيانات الحساب')),
              );
            }

            if (!userSnapshot.hasData || !userSnapshot.data!.exists) {
              return _message('هذا الرقم غير مسجل لدينا');
            }

            final data = userSnapshot.data!.data() ?? {};
            final role = (data['role'] ?? '').toString();
            final name = (data['name'] ?? '').toString();

            if (data['active'] == false) {
              return _message('هذا الحساب غير مفعل');
            }

            switch (role) {
              case 'owner':
              case 'supervisor':
              case 'worker':
                return RoleDashboard(role: role, uid: phone, name: name);
              default:
                return _message('صلاحية الحساب غير صحيحة');
            }
          },
        );
      },
    );
  }
}

// ---------- صفحة تسجيل الدخول ----------
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final phoneC = TextEditingController(), otpC = TextEditingController();
  final otpFocus = FocusNode();
  final auth = FirebaseAuth.instance;
  String? verificationId;
  int? resendToken;
  bool otpStep = false, loading = false;
  String err = '', phone = '';
  int secs = 0;
  Timer? timer;

  @override
  void dispose() {
    timer?.cancel();
    phoneC.dispose();
    otpC.dispose();
    otpFocus.dispose();
    super.dispose();
  }

  // 010xxxxxxxx -> +2010xxxxxxxx
  String normalize(String s) {
    var d = s.replaceAll(RegExp(r'[\s\-]'), '');
    if (d.startsWith('+')) return d;
    if (d.startsWith('00')) return '+${d.substring(2)}';
    if (d.startsWith('0')) d = d.substring(1);
    return '+20$d';
  }

  void startTimer() {
    timer?.cancel();
    setState(() => secs = 60);
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (secs <= 1) t.cancel();
      if (mounted) setState(() => secs = secs - 1);
    });
  }

  Future<void> sendCode({bool resend = false}) async {
    phone = normalize(phoneC.text);
    if (phone.length < 12) {
      setState(() => err = 'اكتبي رقم هاتف صحيح');
      return;
    }
    setState(() {
      loading = true;
      err = '';
    });
    await auth.verifyPhoneNumber(
      phoneNumber: phone,
      timeout: const Duration(seconds: 60),
      forceResendingToken: resend ? resendToken : null,
      verificationCompleted: (cred) async {
        try {
          await auth.signInWithCredential(cred); // تحقق تلقائي على بعض أجهزة أندرويد
        } catch (_) {}
      },
      verificationFailed: (e) {
        if (!mounted) return;
        setState(() {
          loading = false;
          err = e.code == 'invalid-phone-number'
              ? 'رقم الهاتف غير صحيح'
              : e.code == 'too-many-requests'
              ? 'محاولات كثيرة، حاولي لاحقًا'
              : 'تعذر إرسال الكود (${e.code})';
        });
      },
      codeSent: (id, token) {
        if (!mounted) return;
        verificationId = id;
        resendToken = token;
        otpC.clear();
        setState(() {
          loading = false;
          otpStep = true;
        });
        startTimer();
        WidgetsBinding.instance.addPostFrameCallback((_) => otpFocus.requestFocus());
      },
      codeAutoRetrievalTimeout: (id) => verificationId = id,
    );
  }

  Future<void> verify() async {
    final code = otpC.text.trim();
    if (code.length != 6) {
      setState(() => err = 'اكتبي الكود المكون من 6 أرقام');
      return;
    }
    setState(() {
      loading = true;
      err = '';
    });
    try {
      await auth.signInWithCredential(PhoneAuthProvider.credential(verificationId: verificationId!, smsCode: code));
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        err = e.code == 'invalid-verification-code'
            ? 'الكود غير صحيح'
            : e.code == 'session-expired'
            ? 'انتهت صلاحية الكود، أعيدي الإرسال'
            : 'حدث خطأ (${e.code})';
      });
    }
  }

  // ---------- عناصر التصميم ----------
  Widget _bgCircle(double size, double? top, double? bottom, double? left, double? right) => Positioned(
    top: top,
    bottom: bottom,
    left: left,
    right: right,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x33C9A56B), width: 1.5), color: const Color(0x0DC9A56B)),
    ),
  );

  Widget _logo() => Container(
    width: 96,
    height: 96,
    decoration: BoxDecoration(
      color: green2,
      shape: BoxShape.circle,
      border: Border.all(color: gold, width: 2.5),
      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(0, 10))],
    ),
    child: const Icon(Icons.auto_awesome, color: gold, size: 46),
  );

  InputDecoration _fieldDeco({String? hint, Widget? prefix}) => InputDecoration(
    hintText: hint,
    prefixIcon: prefix,
    filled: true,
    fillColor: cream,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFE3E3E0))),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: gold, width: 2)),
  );

  Widget _phoneField() => Directionality(
    textDirection: TextDirection.ltr,
    child: TextField(
      controller: phoneC,
      keyboardType: TextInputType.phone,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 1),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-]'))],
      onSubmitted: (_) => loading ? null : sendCode(),
      decoration: _fieldDeco(
        hint: '010 1234 5678',
        prefix: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 14),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('🇪🇬', style: TextStyle(fontSize: 20)),
            SizedBox(width: 6),
            Text('+20', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: green)),
            SizedBox(width: 10),
            SizedBox(height: 24, child: VerticalDivider(width: 1, color: Color(0xFFD5D5D2))),
          ]),
        ),
      ),
    ),
  );

  Widget _otpBoxes() {
    final len = otpC.text.length;
    return GestureDetector(
      onTap: () => otpFocus.requestFocus(),
      child: Stack(children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < 6; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 46,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i < len ? const Color(0xFFFBF4E9) : cream,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == len ? gold : (i < len ? gold.withOpacity(0.5) : const Color(0xFFE3E3E0)), width: i == len ? 2 : 1.5),
                ),
                child: Text(i < len ? otpC.text[i] : '', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: green)),
              ),
          ]),
        ),
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            child: TextField(
              controller: otpC,
              focusNode: otpFocus,
              keyboardType: TextInputType.number,
              maxLength: 6,
              enableInteractiveSelection: false,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (v) {
                setState(() => err = '');
                if (v.length == 6 && !loading) verify();
              },
            ),
          ),
        ),
      ]),
    );
  }

  Widget _card() {
    final mm = (secs ~/ 60).toString().padLeft(2, '0'), ss = (secs % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 14))],
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(otpStep ? 'أدخلي كود التحقق' : 'تسجيل الدخول',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: green)),
          const SizedBox(height: 6),
          Text(otpStep ? 'أرسلنا كودًا من 6 أرقام إلى' : 'اكتبي رقم هاتفك وسنرسل لك كود تحقق',
              textAlign: TextAlign.center, style: const TextStyle(color: mute, fontSize: 14)),
          if (otpStep)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(phone, textAlign: TextAlign.center, style: const TextStyle(color: green, fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ),
          const SizedBox(height: 22),
          if (otpStep) _otpBoxes() else _phoneField(),
          if (otpStep) ...[
            const SizedBox(height: 14),
            Center(
              child: secs > 0
                  ? Text('إعادة الإرسال بعد $mm:$ss', style: const TextStyle(color: mute, fontWeight: FontWeight.w700))
                  : TextButton(
                  onPressed: loading ? null : () => sendCode(resend: true),
                  child: const Text('إعادة إرسال الكود', style: TextStyle(color: Color(0xFF8A6A35), fontWeight: FontWeight.w800))),
            ),
          ],
          if (err.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: const Color(0xFFFDECEC), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                const Icon(Icons.error_outline, color: Color(0xFFD64545), size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(err, style: const TextStyle(color: Color(0xFFD64545), fontWeight: FontWeight.w600, fontSize: 13))),
              ]),
            ),
          const SizedBox(height: 20),
          SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: green,
                foregroundColor: gold,
                disabledBackgroundColor: green.withOpacity(0.6),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: gold, width: 1.5)),
              ),
              onPressed: loading ? null : (otpStep ? verify : sendCode),
              child: loading
                  ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: gold))
                  : Text(otpStep ? 'تأكيد' : 'إرسال الكود', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ),
          if (otpStep)
            TextButton(
              onPressed: () {
                timer?.cancel();
                setState(() {
                  otpStep = false;
                  err = '';
                  otpC.clear();
                });
              },
              child: const Text('تغيير الرقم', style: TextStyle(color: mute, fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [green2, green, Color(0xFF14281C)]),
        ),
        child: Stack(children: [
          _bgCircle(260, -80, null, null, -90),
          _bgCircle(200, null, -60, -70, null),
          _bgCircle(90, 180, null, 30, null),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _logo(),
                  const SizedBox(height: 18),
                  const Text('مصنع اليسر', style: TextStyle(color: gold, fontSize: 30, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text('أهلاً بكِ، سجّلي دخولك للمتابعة', style: TextStyle(color: Color(0xFF9FC7A8), fontSize: 15)),
                  const SizedBox(height: 28),
                  _card(),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}