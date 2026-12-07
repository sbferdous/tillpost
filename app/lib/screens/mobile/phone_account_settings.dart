import 'package:flutter/material.dart';

import '../../services/phone_account.dart';
import '../../services/pos_api_service.dart';
import '../../widgets/device_list.dart';
import 'phone_shop_settings.dart';
import 'phone_sign_in.dart';

/// Settings → "My account" and "Phones signed in" (owner, 3 Dec 2026). Shown only on a phone with a signed-in person.
class PhoneAccountSettings extends StatelessWidget {
  final PosApiService api;
  const PhoneAccountSettings({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final session = PhoneSession.instance;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final a = session.account;
        if (a == null) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        Widget head(String t) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
              child: Text(t, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.bold, letterSpacing: .4)),
            );
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          head('My account'),
          ListTile(
            leading: CircleAvatar(child: Text(a.initials)),
            title: Text(a.name, key: const ValueKey('account_name')),
            subtitle: Text(a.kind == 'owner' ? 'Owner · signed in on this phone' : 'Signed in on this phone'),
          ),
          FutureBuilder<bool>(
            future: PhoneBiometrics.available(),
            builder: (context, snap) => snap.data != true
                ? const SizedBox.shrink()
                : SwitchListTile(
                    key: const ValueKey('account_biometric'),
                    secondary: const Icon(Icons.fingerprint),
                    title: const Text('Open with fingerprint'),
                    subtitle: const Text('The PIN always works too'),
                    value: a.biometric,
                    onChanged: (on) async {
                      // turning it on needs the finger once, so nobody else's finger gets enrolled for this person
                      if (on && !await PhoneBiometrics.unlock('Confirm it is you')) return;
                      session.setBiometric(on);
                    },
                  ),
          ),
          ListTile(
            key: const ValueKey('account_lock'),
            leading: const Icon(Icons.lock_outline),
            title: const Text('Lock now'),
            onTap: session.lock,
          ),
          ListTile(
            key: const ValueKey('account_sign_out'),
            leading: const Icon(Icons.logout),
            title: const Text('Sign out of this phone'),
            subtitle: const Text('Someone else will use it: they sign in with their PIN'),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text('Sign ${a.firstName} out?'),
                  content: const Text('The next person signs in with their own PIN.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    FilledButton(key: const ValueKey('sign_out_ok'), onPressed: () => Navigator.pop(c, true), child: const Text('Sign out')),
                  ],
                ),
              );
              if (ok == true) session.signOut();
            },
          ),
          head('Shop'),
          ListTile(
            key: const ValueKey('settings_shop_details'),
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Shop details'),
            subtitle: const Text('Name, phone, address, return policy on receipts'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShopDetailsPage(api: api))),
          ),
          ListTile(
            key: const ValueKey('settings_discount_rules'),
            leading: const Icon(Icons.percent),
            title: const Text('Discount rules'),
            subtitle: const Text('Biggest discount, when a manager must approve'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DiscountRulesPage(api: api))),
          ),
          // only managers get the list; for others the server refuses and the section stays hidden
          SignedInPhones(api: api, hideWhenRefused: true, header: head('Phones signed in')),
        ]);
      },
    );
  }
}
