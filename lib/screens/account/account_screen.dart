import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../app.dart';
import '../../controllers/account.dart';
import '../../core/cockpit.dart';
import '../../core/config.dart';
import '../../core/storage.dart';
import '../../widgets/cockpit_widgets.dart';
import 'sign_in_screen.dart';

/// Account and app settings: who is signed in, the look, and sign out.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return Obx(() {
      final u = Account.to.user.value;
      return ListView(padding: const EdgeInsets.all(16), children: [
        CPanel(
          title: 'Account',
          child: u == null
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('You are using ${AppConfig.appName} on this device only.', style: TextStyle(color: c.text)),
                  const SizedBox(height: 6),
                  Text('Sign in to separate songs into stems, sync your patterns across devices and get new grooves.',
                      style: TextStyle(color: c.muted)),
                  const SizedBox(height: 14),
                  CButton('Sign in or create an account', icon: Icons.login, filled: true, onPressed: () => Get.to(() => const SignInScreen())),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(u.name, style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w600)),
                  Text(u.email, style: TextStyle(color: c.muted)),
                  if (Account.to.offline.value)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Offline: your work is saved on this device and syncs when you are back online.',
                          style: TextStyle(color: c.amber)),
                    ),
                  const SizedBox(height: 14),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    CButton('Sign out', icon: Icons.logout, onPressed: () => Account.to.signOut()),
                    CButton('Sign out everywhere', icon: Icons.devices, onPressed: () => Account.to.signOut(everywhere: true)),
                  ]),
                ]),
        ),
        const SizedBox(height: 16),
        CPanel(
          title: 'Appearance',
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in Cockpit.themeNames.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: Store.themeName == e.key,
                onSelected: (_) async {
                  await Store.setThemeName(e.key);
                  QsoundsApp.restyle();
                },
              ),
          ]),
        ),
        const SizedBox(height: 16),
        Center(child: Text('${AppConfig.appName} ${AppConfig.version} · ${AppConfig.vendor}', style: TextStyle(color: c.muted, fontSize: 12))),
      ]);
    });
  }
}
