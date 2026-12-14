import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/account.dart';
import '../../core/cockpit.dart';
import '../../core/config.dart';
import '../../services/cloud_api.dart';
import '../../widgets/cockpit_widgets.dart';

enum _Mode { signIn, register, forgot, reset }

/// Sign in, create an account, or reset a forgotten password with an e-mailed code.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();

  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _hide = true;
  String? _error;
  String? _note;
  Map<String, List<String>> _fieldErrors = const {};

  @override
  void dispose() {
    for (final t in [_name, _email, _password, _code]) {
      t.dispose();
    }
    super.dispose();
  }

  void _go(_Mode m) => setState(() {
        _mode = m;
        _error = null;
        _fieldErrors = const {};
      });

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
      _note = null;
      _fieldErrors = const {};
    });
    final a = Account.to;
    final email = _email.text.trim();
    try {
      switch (_mode) {
        case _Mode.signIn:
          await a.signIn(email, _password.text);
          Get.back();
        case _Mode.register:
          await a.register(_name.text.trim(), email, _password.text);
          Get.back();
        case _Mode.forgot:
          final msg = await a.forgotPassword(email);
          setState(() {
            _mode = _Mode.reset;
            _note = msg;
          });
        case _Mode.reset:
          await a.resetPassword(email, _code.text.trim(), _password.text);
          Get.back();
      }
    } on CloudError catch (e) {
      setState(() {
        _error = e.message;
        _fieldErrors = e.errors;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Google / Apple: the account is created on the first sign-in.
  Future<void> _social(Future<void> Function() go) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await go();
      Get.back();
    } on CloudError catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      // Cancelled by the user, or the platform said no.
      final msg = '$e';
      if (!msg.toLowerCase().contains('cancel')) setState(() => _error = 'Sign-in did not finish: $msg');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _serverError(String field) => _fieldErrors[field]?.firstOrNull;

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final title = switch (_mode) {
      _Mode.signIn => 'Sign in',
      _Mode.register => 'Create your account',
      _Mode.forgot => 'Forgot password',
      _Mode.reset => 'Choose a new password',
    };
    final action = switch (_mode) {
      _Mode.signIn => 'Sign in',
      _Mode.register => 'Create account',
      _Mode.forgot => 'Send me a code',
      _Mode.reset => 'Save and sign in',
    };
    final needsPassword = _mode != _Mode.forgot;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Form(
            key: _form,
            child: ListView(padding: const EdgeInsets.all(20), shrinkWrap: true, children: [
              Text('${AppConfig.appName} account', style: TextStyle(color: c.muted)),
              const SizedBox(height: 16),
              if (_mode == _Mode.signIn || _mode == _Mode.register) ...[
                _SocialButton(
                  label: 'Continue with Google',
                  icon: const _GoogleMark(),
                  onTap: _busy ? null : () => _social(Account.to.signInWithGoogle),
                ),
                if (Account.appleAvailable) ...[
                  const SizedBox(height: 10),
                  _SocialButton(
                    label: 'Continue with Apple',
                    icon: Icon(Icons.apple, color: c.isDark ? Colors.black : Colors.white, size: 22),
                    dark: !c.isDark,
                    onTap: _busy ? null : () => _social(Account.to.signInWithApple),
                  ),
                ],
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(child: Divider(color: c.line)),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('or with e-mail', style: TextStyle(color: c.muted, fontSize: 12))),
                  Expanded(child: Divider(color: c.line)),
                ]),
                const SizedBox(height: 16),
              ],
              if (_note != null) ...[
                Text(_note!, style: TextStyle(color: c.green)),
                const SizedBox(height: 12),
              ],
              if (_mode == _Mode.register) ...[
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: 'Your name', errorText: _serverError('name')),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name.' : null,
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                enabled: _mode != _Mode.reset,
                decoration: InputDecoration(labelText: 'E-mail', errorText: _serverError('email')),
                validator: (v) => (v ?? '').contains('@') ? null : 'Enter your e-mail address.',
              ),
              if (_mode == _Mode.reset) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(labelText: '6-digit code from the e-mail', errorText: _serverError('code')),
                  validator: (v) => RegExp(r'^\d{6}$').hasMatch((v ?? '').trim()) ? null : 'Enter the 6 digits.',
                ),
              ],
              if (needsPassword) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _hide,
                  autofillHints: [_mode == _Mode.signIn ? AutofillHints.password : AutofillHints.newPassword],
                  decoration: InputDecoration(
                    labelText: _mode == _Mode.signIn ? 'Password' : 'New password (8+ characters, letters and numbers)',
                    errorText: _serverError('password'),
                    suffixIcon: IconButton(
                      icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                  validator: (v) {
                    final p = v ?? '';
                    if (_mode == _Mode.signIn) return p.isEmpty ? 'Enter your password.' : null;
                    if (p.length < 8) return 'Use at least 8 characters.';
                    if (!RegExp(r'[A-Za-z]').hasMatch(p) || !RegExp(r'\d').hasMatch(p)) return 'Use letters and numbers.';
                    return null;
                  },
                  onFieldSubmitted: (_) => _submit(),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: c.red)),
              ],
              const SizedBox(height: 20),
              CButton(_busy ? 'Please wait…' : action, filled: true, expand: true, onPressed: _busy ? null : _submit),
              const SizedBox(height: 12),
              if (_mode == _Mode.signIn) ...[
                TextButton(onPressed: () => _go(_Mode.register), child: const Text('New here? Create an account')),
                TextButton(onPressed: () => _go(_Mode.forgot), child: const Text('Forgot your password?')),
              ] else
                TextButton(onPressed: () => _go(_Mode.signIn), child: const Text('Back to sign in')),
            ]),
          ),
        ),
      ),
    );
  }
}


/// A full-width "Continue with …" button.
class _SocialButton extends StatelessWidget {
  const _SocialButton({required this.label, required this.icon, required this.onTap, this.dark = false});

  final String label;
  final Widget icon;
  final VoidCallback? onTap;

  /// Apple's black button (on light looks); otherwise a white button.
  final bool dark;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: Material(
          color: dark ? Colors.black : Colors.white,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0x22000000))),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                icon,
                const SizedBox(width: 12),
                Text(label, style: TextStyle(color: dark ? Colors.white : const Color(0xFF1F1F1F), fontSize: 15, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );
}

/// The Google "G", drawn (four coloured arcs).
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => SizedBox(width: 20, height: 20, child: CustomPaint(painter: _GPainter()));
}

class _GPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final r = Rect.fromLTWH(2, 2, s.width - 4, s.height - 4);
    Paint p(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4;
    const d = 3.14159265 / 180;
    canvas.drawArc(r, -40 * d, -95 * d, false, p(const Color(0xFFEA4335)));
    canvas.drawArc(r, -135 * d, -90 * d, false, p(const Color(0xFFFBBC05)));
    canvas.drawArc(r, 135 * d, -95 * d, false, p(const Color(0xFF34A853)));
    canvas.drawArc(r, 40 * d, -80 * d, false, p(const Color(0xFF4285F4)));
    canvas.drawLine(Offset(s.width / 2, s.height / 2), Offset(s.width - 2, s.height / 2), p(const Color(0xFF4285F4)));
  }

  @override
  bool shouldRepaint(_GPainter o) => false;
}
