import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import 'app_home.dart';
import 'pos_api_service.dart';

/// Who uses this phone (owner, 3 Dec 2026): one staff member registered on the PC signs in once with their PIN
/// (owner: password); the phone then unlocks with its fingerprint/face or the PIN, and trades its device key for a
/// fresh server session (tillpost/api/phone_devices.py) without asking for the PIN again.
///
/// Kept in the app's private folder. shortcut: the device key is a plain file there (Android keeps it private to the
/// app; no Keystore wrapping). Move it to the Android Keystore if phones ever leave the shop staff's hands.
class PhoneAccount {
  final String deviceId, deviceKey, cashierId, name, kind, username;
  final String pinSalt, pinHash; // for unlocking with the PIN while the shop is out of reach
  final bool biometric;
  const PhoneAccount({
    required this.deviceId,
    required this.deviceKey,
    required this.cashierId,
    required this.name,
    this.kind = 'staff',
    this.username = '',
    required this.pinSalt,
    required this.pinHash,
    this.biometric = false,
  });

  String get firstName => name.trim().split(RegExp(r'\s+')).first;
  String get initials => name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();

  bool pinMatches(String pin) => hashPin(pinSalt, pin) == pinHash;

  static String hashPin(String salt, String pin) => sha256.convert(utf8.encode('$salt:$pin')).toString();

  PhoneAccount copyWith({bool? biometric}) => PhoneAccount(
      deviceId: deviceId, deviceKey: deviceKey, cashierId: cashierId, name: name, kind: kind, username: username,
      pinSalt: pinSalt, pinHash: pinHash, biometric: biometric ?? this.biometric);

  Map<String, dynamic> toJson() => {
        'device_id': deviceId, 'device_key': deviceKey, 'cashier_id': cashierId, 'name': name, 'kind': kind,
        'username': username, 'pin_salt': pinSalt, 'pin_hash': pinHash, 'biometric': biometric,
      };

  factory PhoneAccount.fromJson(Map<String, dynamic> j) => PhoneAccount(
        deviceId: '${j['device_id']}', deviceKey: '${j['device_key']}', cashierId: '${j['cashier_id'] ?? ''}',
        name: '${j['name'] ?? ''}', kind: '${j['kind'] ?? 'staff'}', username: '${j['username'] ?? ''}',
        pinSalt: '${j['pin_salt']}', pinHash: '${j['pin_hash']}', biometric: j['biometric'] == true,
      );
}

class PhoneAccountStore {
  final File file;
  PhoneAccountStore(this.file);

  factory PhoneAccountStore.device() => PhoneAccountStore(
      File('${Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost'}/phone_account.json'));

  PhoneAccount? load() {
    try {
      return PhoneAccount.fromJson(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  void save(PhoneAccount a) {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp')..writeAsStringSync(jsonEncode(a.toJson()), flush: true);
    tmp.renameSync(file.path);
  }

  void clear() {
    try {
      file.deleteSync();
    } catch (_) {}
  }

  /// Sign in on the shop server and register this phone; the PIN is remembered only as a salted hash.
  Future<PhoneAccount> register(PosApiService api, {String? cashierId, String? username, required String secret, String deviceName = 'Phone'}) async {
    final r = await api.registerPhone(cashierId: cashierId, username: username, secret: secret, deviceName: deviceName);
    final salt = base64Url.encode(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    final a = PhoneAccount(
      deviceId: '${r['device_id']}',
      deviceKey: '${r['device_key']}',
      cashierId: '${r['cashier_id'] ?? cashierId ?? ''}',
      name: '${r['operator'] ?? ''}',
      kind: username != null ? 'owner' : 'staff',
      username: username ?? '',
      pinSalt: salt,
      pinHash: PhoneAccount.hashPin(salt, secret),
    );
    save(a);
    return a;
  }
}

/// The phone's own fingerprint / face / screen lock. Tests replace it.
class PhoneBiometrics {
  static final _auth = LocalAuthentication();

  @visibleForTesting
  static Future<bool> Function()? availableOverride;
  @visibleForTesting
  static Future<bool> Function()? unlockOverride;

  static Future<bool> available() async {
    if (availableOverride != null) return availableOverride!();
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    try {
      return await _auth.canCheckBiometrics && (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> unlock(String reason) async {
    if (unlockOverride != null) return unlockOverride!();
    try {
      return await _auth.authenticate(localizedReason: reason, biometricOnly: true, persistAcrossBackgrounding: true);
    } catch (_) {
      return false; // cancelled, locked out, not enrolled: the PIN pad stays
    }
  }
}
