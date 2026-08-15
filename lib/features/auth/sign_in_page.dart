import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/ui.dart';

/// Email OTP sign-in (spec §03.7 baseline).
class SignInPage extends StatefulWidget {
  const SignInPage({super.key});

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _devCode;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    setState(() => _busy = true);
    final state = AppState.read(context);
    try {
      final code = await state.backend.requestOtp(_email.text);
      if (!mounted) return;
      setState(() {
        _codeSent = true;
        _devCode = code;
      });
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    setState(() => _busy = true);
    final state = AppState.read(context);
    final navigator = Navigator.of(context);
    try {
      await state.backend.verifyOtp(_email.text, _code.text);
      await state.refresh();
      if (!mounted) return;
      navigator.pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(messageFor(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('登入')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('輸入 Email，我們會寄送一次性驗證碼。'),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            enabled: !_codeSent,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Email',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!_codeSent)
            FilledButton(
              onPressed: _busy ? null : _requestCode,
              child: Text(_busy ? '傳送中…' : '取得驗證碼'),
            ),
          if (_codeSent) ...[
            if (_devCode != null)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '測試版驗證碼：$_devCode\n（本案未包含正式 SMTP，驗證碼直接顯示於此）',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '驗證碼',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _verify,
              child: Text(_busy ? '驗證中…' : '登入'),
            ),
            TextButton(
              onPressed: _busy ? null : () => setState(() => _codeSent = false),
              child: const Text('更換 Email'),
            ),
          ],
          const Divider(height: 40),
          Text(
            '測試帳號\n'
            '　管理員：admin@example.com\n'
            '　一般使用者：user@example.com\n'
            '任一 Email 皆可登入並自動建立一般使用者帳號。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Ensures there is a session, prompting for sign-in if there is not.
/// Returns true when the caller may proceed.
Future<bool> ensureSignedIn(BuildContext context) async {
  final state = AppState.read(context);
  if (state.isSignedIn) return true;
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => const SignInPage()),
  );
  return result ?? false;
}
