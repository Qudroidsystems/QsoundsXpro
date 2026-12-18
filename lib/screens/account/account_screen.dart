import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../app.dart';
import '../../controllers/account.dart';
import '../../core/cockpit.dart';
import '../../core/config.dart';
import '../../core/storage.dart';
import '../../services/stems_service.dart';
import '../../audio/separator/demucs.dart';
import '../../audio/separator/separator_model.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../../widgets/cockpit_widgets.dart';
import '../home_screen.dart';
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
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final t in QsThemes.all) _ThemeSwatch(theme: t),
            ]),
            const SizedBox(height: 16),
            Text('Interface size', style: TextStyle(color: c.muted)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final m in const {'auto': 'Automatic', 'compact': 'Compact', 'standard': 'Standard', 'large': 'Large'}.entries)
                ChoiceChip(
                  label: Text(m.value),
                  selected: Store.uiSize == m.key,
                  onSelected: (_) async {
                    await Store.setUiSize(m.key);
                    QsoundsApp.restyle();
                  },
                ),
            ]),
            if (MediaQuery.sizeOf(context).width >= 900) ...[
              const SizedBox(height: 16),
              Text('Window layout', style: TextStyle(color: c.muted)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final m in const {'pro': 'Pro studio (docked panels)', 'tabs': 'Sections in tabs'}.entries)
                  ChoiceChip(
                    label: Text(m.value),
                    selected: Store.layout == m.key,
                    onSelected: (_) async {
                      await Store.setLayout(m.key);
                      HomeScreen.layout.value = m.key;
                    },
                  ),
              ]),
            ],
            const SizedBox(height: 16),
            Text('Motion', style: TextStyle(color: c.muted)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final m in const {'full': 'Full', 'fast': 'Fast', 'off': 'Off'}.entries)
                ChoiceChip(
                  label: Text(m.value),
                  selected: Store.motion == m.key,
                  onSelected: (_) async {
                    await Store.setMotion(m.key);
                    QsoundsApp.restyle();
                  },
                ),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        const CPanel(title: 'Stems', child: _SeparateWhere()),
        const SizedBox(height: 16),
        Center(
          child: Column(children: [
            Image.asset('assets/logos/qsounds_icon.png', width: 48, height: 48),
            const SizedBox(height: 8),
            Text('${AppConfig.appName} ${AppConfig.version}', style: TextStyle(color: c.text, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text('Developed by Qudroid Systems', style: TextStyle(color: c.muted, fontSize: 12, letterSpacing: 0.5)),
          ]),
        ),
      ]);
    });
  }
}


/// Where songs are split into stems: this computer, the Qsounds server, or ask each time.
class _SeparateWhere extends StatefulWidget {
  const _SeparateWhere();

  @override
  State<_SeparateWhere> createState() => _SeparateWhereState();
}

class _SeparateWhereState extends State<_SeparateWhere> {
  @override
  Widget build(BuildContext context) {
    final here = Demucs.supported;
    final now = StemsService.whereToSeparate();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Separate songs', style: TextStyle(color: Qs.muted)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        for (final m in {if (here) 'device': 'On this computer', 'server': 'On the Qsounds server', if (here) 'ask': 'Ask each time'}.entries)
          ChoiceChip(
            label: Text(m.value),
            selected: now == m.key,
            onSelected: (_) async {
              await Store.setSeparateWhere(m.key);
              setState(() {});
            },
          ),
      ]),
      const SizedBox(height: 6),
      Text(
        here
            ? 'On this computer works offline; the first time it downloads a ${SeparatorModel.four.size} model (${SeparatorModel.six.size} more for 6 stems).'
            : 'Separating on this device isn\'t available yet, so songs go to the server.',
        style: TextStyle(color: Qs.faint, fontSize: 12),
      ),
    ]);
  }
}

/// A small preview of a look: its background, panel and accent. Tap to use it.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.theme});

  final QsPalette theme;

  @override
  Widget build(BuildContext context) {
    final on = Store.themeName == theme.id;
    final t = theme;
    return QsPressable(
      onTap: () async {
        await Store.setThemeName(t.id);
        QsoundsApp.restyle();
      },
      child: AnimatedContainer(
        duration: QsMotion.d(220),
        width: 132,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: t.panel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? t.accent : t.line, width: on ? 2.5 : 1),
          boxShadow: on ? [BoxShadow(color: t.accent.withValues(alpha: 0.35), blurRadius: 14)] : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            height: 54,
            decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.all(6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final h in const [0.4, 0.8, 0.55, 1.0, 0.65, 0.3])
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    height: 40 * h,
                    decoration: BoxDecoration(color: h > 0.7 ? t.accent : t.green, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text(t.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.text, fontSize: 12, fontWeight: FontWeight.w600))),
            if (on) Icon(Icons.check_circle, size: 16, color: t.accent),
          ]),
        ]),
      ),
    );
  }
}
