import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_config.dart';
import '../../services/pairing.dart';
import '../../services/phone_account.dart';
import '../../services/pos_api_service.dart';
import '../../widgets/motion.dart';
import 'mobile_pair_screen.dart';
import 'mobile_theme.dart';

/// Who is on this phone, and the lock (owner, 3 Dec 2026). No account yet: pick your name (staff registered on the
/// PC), type your PIN once. Then the phone opens with fingerprint/face (or the PIN), and locks again after
/// Settings → Phone → "Lock the phone after" minutes in the background.
class PhoneSession extends ChangeNotifier {
  static final instance = PhoneSession();
  PhoneAccount? account;
  bool locked = true;
  PhoneAccountStore? _store;
  VoidCallback? _signOut;

  /// Settings → My account: sign this person out (the next one signs in with their PIN).
  void signOut() => _signOut?.call();

  /// Settings → My account: fingerprint on/off for this person on this phone.
  void setBiometric(bool on) {
    final a = account;
    if (a == null) return;
    account = a.copyWith(biometric: on);
    _store?.save(account!);
    notifyListeners();
  }

  void lock() {
    if (account == null || locked) return;
    locked = true;
    notifyListeners();
  }

  void _set(PhoneAccount? a, {required bool locked}) {
    account = a;
    this.locked = locked;
    notifyListeners();
  }
}

class PhoneGate extends StatefulWidget {
  final PosApiService api;
  final Widget child;
  final PhoneAccountStore? store;
  final PairingStore? pairing;

  /// Developer preview only (scripts/phone_preview.sh): 'signin' / 'lock' show those screens; anything else opens the
  /// app with the saved account, so the page hooks can be screenshotted without typing a PIN each time.
  final String? previewPage;
  const PhoneGate({super.key, required this.api, required this.child, this.store, this.pairing, this.previewPage});

  @override
  State<PhoneGate> createState() => _PhoneGateState();
}

class _PhoneGateState extends State<PhoneGate> with WidgetsBindingObserver {
  late final PhoneAccountStore _store = widget.store ?? PhoneAccountStore.device();
  late final PairingStore _pairing = widget.pairing ?? PairingStore.device();
  final _session = PhoneSession.instance;
  DateTime? _away;
  String? _notice; // why the person has to sign in again

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_changed);
    _session._store = _store;
    _session._signOut = _switchPerson;
    final saved = _store.load();
    _session._set(widget.previewPage == 'signin' ? null : saved, locked: true);
    if (widget.previewPage != null && widget.previewPage != 'signin' && widget.previewPage != 'lock' && saved != null) _opened(saved);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) _away ??= DateTime.now();
    if (s == AppLifecycleState.resumed) {
      final away = _away;
      _away = null;
      if (away != null && DateTime.now().difference(away) >= AppConfig.instance.lockAfter) _session.lock();
    }
  }

  /// Unlocked on the phone: refresh the server session with the device key (quietly; offline is fine).
  Future<void> _opened(PhoneAccount a) async {
    _session._set(a, locked: false);
    try {
      await _pairing.load()?.applyTo(widget.api);
    } catch (_) {}
    try {
      await widget.api.resumePhone(a.deviceId, a.deviceKey);
    } on PhoneSignedOut catch (e) {
      _store.clear();
      _notice = e.message;
      _session._set(null, locked: true);
    } catch (_) {
      // shop out of reach: the phone works offline; the session is refreshed at the next unlock
    }
  }

  void _switchPerson() {
    _store.clear();
    widget.api.clearSession();
    _notice = null;
    _session._set(null, locked: true);
  }

  @override
  Widget build(BuildContext context) {
    final a = _session.account;
    final Widget page;
    if (a == null) {
      page = _SignIn(key: const ValueKey('sign_in'), api: widget.api, store: _store, pairing: _pairing, notice: _notice, onDone: _opened);
    } else if (_session.locked) {
      page = _LockScreen(key: ValueKey('lock_${a.deviceId}'), account: a, store: _store, onOpen: _opened, onSwitch: _switchPerson,
          onSignOut: (why) {
            _switchPerson();
            setState(() => _notice = why);
          });
    } else {
      page = KeyedSubtree(key: const ValueKey('app'), child: widget.child);
    }
    return AnimatedSwitcher(duration: Zinc.mid, switchInCurve: Zinc.ease, child: page);
  }
}

// ---------------------------------------------------------------- sign in (first time)

class _SignIn extends StatefulWidget {
  final PosApiService api;
  final PhoneAccountStore store;
  final PairingStore pairing;
  final String? notice;
  final Future<void> Function(PhoneAccount) onDone;
  const _SignIn({super.key, required this.api, required this.store, required this.pairing, required this.onDone, this.notice});

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  List<({String id, String name, String role, bool owner})>? _people;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => (_people = null, _error = null));
    try {
      await widget.pairing.load()?.applyTo(widget.api);
    } catch (_) {}
    try {
      final s = await widget.api.getSecurityStatus().timeout(const Duration(seconds: 10));
      final people = [
        if ('${s['owner_username'] ?? ''}'.isNotEmpty)
          (id: '${s['owner_username']}', name: '${s['owner_name'] ?? s['owner_username']}', role: 'Owner', owner: true),
        for (final c in (s['cashiers'] as List? ?? const []).whereType<Map>())
          if ('${c['status'] ?? 'Active'}' == 'Active')
            (id: '${c['id']}', name: '${c['name']}', role: '${c['designation'] ?? 'Staff'}', owner: false),
      ];
      if (mounted) setState(() => _people = people);
    } catch (e) {
      if (mounted) setState(() => _error = "Can't reach the shop. Connect to the shop's Wi-Fi, or pair with the POS.");
    }
  }

  Future<void> _pair() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('Pair with the POS')),
        body: SafeArea(
          child: MobilePairScreen(
            apiService: widget.api,
            store: widget.pairing,
            cameraSupported: Platform.isAndroid || Platform.isIOS,
            onPaired: (_) => Navigator.of(ctx).maybePop(),
          ),
        ),
      ),
    ));
    if (mounted) _load();
  }

  Future<void> _pick(({String id, String name, String role, bool owner}) p) async {
    final a = await Navigator.of(context).push<PhoneAccount>(MaterialPageRoute(
      builder: (_) => _SecretPage(api: widget.api, store: widget.store, person: p),
    ));
    if (a == null || !mounted) return;
    var acc = a;
    if (await PhoneBiometrics.available() && mounted) {
      final use = await showModalBottomSheet<bool>(
        context: context,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.fingerprint, size: 56, color: Zinc.accent),
              const SizedBox(height: 12),
              Text('Open with your fingerprint?', style: TextStyle(color: Zinc.text, fontSize: 20, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text('Next time, touch the sensor instead of typing your PIN. The PIN still works.',
                  textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
              const SizedBox(height: 20),
              FilledButton(
                key: const ValueKey('bio_yes'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Use fingerprint'),
              ),
              TextButton(key: const ValueKey('bio_no'), onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
            ]),
          ),
        ),
      );
      if (use == true && await PhoneBiometrics.unlock('Confirm it is you')) {
        acc = a.copyWith(biometric: true);
        widget.store.save(acc);
      }
    }
    await widget.onDone(acc);
  }

  @override
  Widget build(BuildContext context) {
    final people = _people;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 24, 24, 24), children: [
          Center(
            child: Image.asset(Zinc.palette.isDark ? 'assets/logo/tillpost-lockup-paper.png' : 'assets/logo/tillpost-lockup-primary.png',
                height: 96, semanticLabel: 'Tillpost'),
          ),
          const SizedBox(height: 24),
          Text("Who's using this phone?", style: TextStyle(color: Zinc.text, fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: -.3)),
          const SizedBox(height: 6),
          Text('Pick your name. You sign in once with your PIN; after that your fingerprint opens the app.',
              style: TextStyle(color: Zinc.muted, fontSize: 15)),
          if (widget.notice != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Zinc.soft, borderRadius: BorderRadius.circular(12)),
              child: Text(widget.notice!, key: const ValueKey('sign_in_notice'), style: TextStyle(color: Zinc.text)),
            ),
          ],
          const SizedBox(height: 20),
          if (_error != null) ...[
            Text(_error!, key: const ValueKey('sign_in_error'), style: TextStyle(color: Zinc.text, fontSize: 15)),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('sign_in_pair'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Pair with the POS'),
              onPressed: _pair,
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _load, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Try again')),
          ] else if (people == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else if (people.isEmpty)
            Text('No staff on the PC yet: add them in Settings → Staff on the PC.', style: TextStyle(color: Zinc.muted))
          else
            for (final (i, p) in people.indexed)
              EnterOnce(
                key: ValueKey('enter_person_${p.id}'),
                delayMs: (i * 40).clamp(0, 200),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DecoratedBox(
                    decoration: Zinc.cardBox(),
                    child: Pressable(
                      key: ValueKey('person_${p.id}'),
                      onTap: () => _pick(p),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(children: [
                          _Avatar(p.name, size: 48),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(p.name, style: TextStyle(color: Zinc.text, fontSize: 17, fontWeight: FontWeight.w600)),
                              Text(p.role, style: TextStyle(color: Zinc.muted, fontSize: 13)),
                            ]),
                          ),
                          Icon(Icons.chevron_right, color: Zinc.muted),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
        ]),
      ),
    );
  }
}

/// The PIN (staff) or password (owner) for the first sign-in on this phone.
class _SecretPage extends StatefulWidget {
  final PosApiService api;
  final PhoneAccountStore store;
  final ({String id, String name, String role, bool owner}) person;
  const _SecretPage({required this.api, required this.store, required this.person});

  @override
  State<_SecretPage> createState() => _SecretPageState();
}

class _SecretPageState extends State<_SecretPage> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<bool> _submit(String secret) async {
    setState(() => (_busy = true, _error = null));
    try {
      final p = widget.person;
      final a = await widget.store.register(widget.api,
          cashierId: p.owner ? null : p.id, username: p.owner ? p.id : null, secret: secret, deviceName: Platform.isAndroid ? 'Android phone' : 'Phone');
      if (mounted) Navigator.pop(context, a);
      return true;
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
          Center(child: _Avatar(p.name, size: 72)),
          const SizedBox(height: 12),
          Text(p.name, textAlign: TextAlign.center, style: TextStyle(color: Zinc.text, fontSize: 22, fontWeight: FontWeight.w600)),
          Text(p.owner ? 'Type your password' : 'Type your PIN', textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
          const SizedBox(height: 24),
          if (p.owner) ...[
            TextField(
              key: const ValueKey('owner_password'),
              controller: _password,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Password'),
              onSubmitted: (v) => _submit(v),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Zinc.error))),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('owner_sign_in'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy ? null : () => _submit(_password.text),
              child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Sign in'),
            ),
          ] else
            PinPad(onSubmit: _submit, busy: _busy, error: _error),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- lock

class _LockScreen extends StatefulWidget {
  final PhoneAccount account;
  final PhoneAccountStore store;
  final Future<void> Function(PhoneAccount) onOpen;
  final VoidCallback onSwitch;
  final ValueChanged<String> onSignOut;
  const _LockScreen({super.key, required this.account, required this.store, required this.onOpen, required this.onSwitch, required this.onSignOut});

  @override
  State<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<_LockScreen> {
  String? _error;
  int _wrong = 0;

  @override
  void initState() {
    super.initState();
    if (widget.account.biometric) WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
  }

  Future<void> _bio() async {
    if (await PhoneBiometrics.unlock('Open Tillpost') && mounted) await widget.onOpen(widget.account);
  }

  Future<bool> _pin(String pin) async {
    if (widget.account.pinMatches(pin)) {
      await widget.onOpen(widget.account);
      return true;
    }
    _wrong++;
    // 5 wrong: forget this phone's sign-in; signing in again goes through the shop server, which locks out guessers
    if (_wrong >= 5) {
      widget.onSignOut('Wrong PIN 5 times: sign in again.');
      return false;
    }
    setState(() => _error = 'Wrong PIN · ${5 - _wrong} ${5 - _wrong == 1 ? 'try' : 'tries'} left');
    return false;
  }

  Future<void> _switch() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Switch person?'),
        content: Text('${widget.account.firstName} is signed out of this phone. The next person signs in with their PIN.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('switch_ok'), onPressed: () => Navigator.pop(c, true), child: const Text('Switch')),
        ],
      ),
    );
    if (ok == true) widget.onSwitch();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 40, 24, 24), children: [
          Center(child: _Avatar(a.name, size: 80)),
          const SizedBox(height: 14),
          Text('Welcome back, ${a.firstName}', key: const ValueKey('lock_welcome'), textAlign: TextAlign.center,
              style: TextStyle(color: Zinc.text, fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: -.3)),
          Text(a.biometric ? 'Touch the sensor, or type your PIN' : 'Type your PIN', textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
          const SizedBox(height: 28),
          PinPad(onSubmit: _pin, error: _error, onBiometric: a.biometric ? _bio : null),
          const SizedBox(height: 8),
          TextButton(key: const ValueKey('lock_switch'), onPressed: _switch, child: Text('Not ${a.firstName}? Switch person')),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- parts

class _Avatar extends StatelessWidget {
  final String name;
  final double size;
  const _Avatar(this.name, {required this.size});

  @override
  Widget build(BuildContext context) {
    final initials = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Zinc.soft, shape: BoxShape.circle),
      child: Text(initials, style: TextStyle(color: Zinc.accent, fontSize: size * .36, fontWeight: FontWeight.w600)),
    );
  }
}

/// A phone-sized number pad for the 6-digit staff PIN (same as the PC): it checks by itself on the 6th digit,
/// shakes on a wrong PIN, optional fingerprint key. [onSubmit] returns false for a wrong PIN (the dots clear).
class PinPad extends StatefulWidget {
  final Future<bool> Function(String pin) onSubmit;
  final VoidCallback? onBiometric;
  final String? error;
  final bool busy;
  const PinPad({super.key, required this.onSubmit, this.onBiometric, this.error, this.busy = false});
  static const digits = 6;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with SingleTickerProviderStateMixin {
  String _pin = '';
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  void _tap(String d) {
    if (_pin.length >= PinPad.digits || widget.busy) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += d);
    if (_pin.length == PinPad.digits) _go();
  }

  Future<void> _go() async {
    final ok = await widget.onSubmit(_pin);
    if (!ok && mounted) {
      HapticFeedback.heavyImpact();
      setState(() => _pin = '');
      _shake.forward(from: 0);
    }
  }

  Widget _key(Widget child, {VoidCallback? onTap, Key? key, String? label}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: AspectRatio(
            aspectRatio: 1.6,
            child: Semantics(
              button: true,
              label: label,
              child: Material(
                color: onTap == null ? Colors.transparent : Zinc.card,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18), side: onTap == null ? BorderSide.none : BorderSide(color: Zinc.border)),
                child: InkWell(key: key, borderRadius: BorderRadius.circular(18), onTap: onTap, child: Center(child: child)),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final digit = TextStyle(color: Zinc.text, fontSize: 26, fontWeight: FontWeight.w500, fontFeatures: Zinc.tabular);
    return Column(children: [
      AnimatedBuilder(
        animation: _shake,
        builder: (_, c) => Transform.translate(offset: Offset(12 * (1 - _shake.value) * _wave(_shake.value), 0), child: c),
        child: SizedBox(
          height: 24,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < PinPad.digits; i++)
              AnimatedContainer(
                duration: Zinc.fast,
                margin: const EdgeInsets.symmetric(horizontal: 7),
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < _pin.length ? Zinc.text : Colors.transparent,
                  border: Border.all(color: i < _pin.length ? Zinc.text : Zinc.muted, width: 1.6),
                ),
              ),
          ]),
        ),
      ),
      SizedBox(
        height: 36,
        child: Center(
          child: widget.busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : widget.error == null
              ? null
              : Text(widget.error!, key: const ValueKey('pin_error'), textAlign: TextAlign.center, style: TextStyle(color: Zinc.error, fontSize: 14)),
        ),
      ),
      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
        Row(children: [for (final d in row) _key(Text(d, style: digit), onTap: () => _tap(d), key: ValueKey('pin_$d'), label: d)]),
      Row(children: [
        widget.onBiometric != null
            ? _key(Icon(Icons.fingerprint, size: 30, color: Zinc.accent), onTap: widget.onBiometric, key: const ValueKey('pin_bio'), label: 'Fingerprint')
            : _key(const SizedBox()),
        _key(Text('0', style: digit), onTap: () => _tap('0'), key: const ValueKey('pin_0'), label: '0'),
        _key(Icon(Icons.backspace_outlined, color: Zinc.text), key: const ValueKey('pin_back'), label: 'Delete',
            onTap: _pin.isEmpty ? null : () => setState(() => _pin = _pin.substring(0, _pin.length - 1))),
      ]),
    ]);
  }

  static double _wave(double t) => (t * 6.283 * 3).remainder(6.283) < 3.1416 ? 1 : -1;
}
