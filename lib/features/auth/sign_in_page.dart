import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/ui.dart';
import '../../core/widgets.dart';
import '../../theme.dart';

/// Email OTP sign-in (spec §03.7 baseline, §4 09 reskin).
class SignInPage extends StatefulWidget {
  const SignInPage({super.key});

  @override
  State<SignInPage> createState() => _SignInPageState();
}

/// The OTP is always six digits (`LocalBackend.requestOtp`).
const int _codeLength = 6;

/// The backend refuses a second code within 20 seconds
/// (`BackendErrorCode.rateLimited`), so the button counts that window down
/// instead of only failing with a snackbar.
const int _resendCooldownSeconds = 20;

class _SignInPageState extends State<SignInPage> {
  final _email = TextEditingController();
  final _boxes = List.generate(_codeLength, (_) => TextEditingController());
  final _boxFocus = List.generate(_codeLength, (_) => FocusNode());
  bool _codeSent = false;
  bool _busy = false;
  String? _devCode;
  int _cooldown = 0;
  Timer? _cooldownTimer;
  DateTime? _issuedAt;

  String get _code => _boxes.map((c) => c.text).join();

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _email.dispose();
    for (final c in _boxes) {
      c.dispose();
    }
    for (final f in _boxFocus) {
      f.dispose();
    }
    super.dispose();
  }

  /// Counts the backend's window down from when the code was actually issued,
  /// so the number on screen is the real wait rather than a fresh 20.
  void _startCooldown() {
    final elapsed = _issuedAt == null
        ? 0
        : DateTime.now().difference(_issuedAt!).inSeconds;
    _cooldownTimer?.cancel();
    setState(() => _cooldown = (_resendCooldownSeconds - elapsed).clamp(1, _resendCooldownSeconds));
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      setState(() => _cooldown--);
      if (_cooldown <= 0) timer.cancel();
    });
  }

  Future<void> _requestCode() async {
    setState(() => _busy = true);
    final state = AppState.read(context);
    try {
      final code = await state.backend.requestOtp(_email.text);
      if (!mounted) return;
      _issuedAt = DateTime.now();
      setState(() {
        _codeSent = true;
        _devCode = code;
      });
      _boxFocus.first.requestFocus();
    } on Object catch (e) {
      if (!mounted) return;
      if (e is BackendException && e.code == BackendErrorCode.rateLimited) {
        _startCooldown();
      }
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
      await state.backend.verifyOtp(_email.text, _code);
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

  /// Handles one code box. A multi-character value is a paste (and is also how
  /// `integration_test/app_test.dart` types the whole code into one box), so it
  /// is spread across the boxes rather than truncated.
  void _onBoxChanged(int i, String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 1) {
      final start = i + digits.length > _codeLength ? 0 : i;
      // Only the boxes the paste actually covers are written. Clearing the
      // rest would wipe digits the user had already typed when they paste a
      // partial code into the middle.
      for (var k = start; k < _codeLength && k - start < digits.length; k++) {
        _boxes[k].text = digits[k - start];
      }
      _boxFocus[(start + digits.length).clamp(0, _codeLength - 1)].requestFocus();
    } else {
      if (_boxes[i].text != digits) _boxes[i].text = digits;
      if (digits.isNotEmpty && i + 1 < _codeLength) {
        _boxFocus[i + 1].requestFocus();
      } else if (digits.isEmpty && i > 0) {
        _boxFocus[i - 1].requestFocus();
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('登入')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const Text('瀏覽不需要登入。\n要投稿才需要。', style: WallText.pageTitle),
          const SizedBox(height: 12),
          const Text('輸入 Email，我們會寄送一次性驗證碼。', style: WallText.body),
          const SizedBox(height: 20),
          const MicroLabel('EMAIL'),
          const SizedBox(height: 6),
          TextField(
            controller: _email,
            enabled: !_codeSent,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            style: WallText.body,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          if (!_codeSent) ...[
            FilledButton(
              onPressed: _busy || _cooldown > 0 ? null : _requestCode,
              child: Text(_busy ? '傳送中…' : '取得驗證碼'),
            ),
            if (_cooldown > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('請稍候再重新索取驗證碼。', style: WallText.secondary),
                  const SizedBox(width: 6),
                  MicroLabel('${_cooldown}S', color: wallScheme.primary),
                ],
              ),
            ],
          ],
          if (_codeSent) ...[
            if (_devCode != null)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: const BoxDecoration(
                  color: WallColors.surfaceContainer,
                  border: Border(
                    left: BorderSide(color: Color(0xFFE0A458), width: 3),
                  ),
                ),
                child: Text(
                  '測試版驗證碼：$_devCode\n（本案未包含正式 SMTP，驗證碼直接顯示於此）',
                  style: WallText.secondary,
                ),
              ),
            const SizedBox(height: 16),
            const MicroLabel('CODE'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < _codeLength; i++)
                  SizedBox(
                    width: 48,
                    height: 56,
                    child: TextField(
                      controller: _boxes[i],
                      focusNode: _boxFocus[i],
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      autocorrect: false,
                      style: WallText.mono.copyWith(fontSize: 20),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.zero,
                        counterText: '',
                      ),
                      onChanged: (v) => _onBoxChanged(i, v),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            // Deliberately NOT gated on a complete code: `enterText` does not
            // pump a frame, so `integration_test/app_test.dart` taps 登入 on
            // the pre-edit tree. An incomplete code is rejected by the backend
            // with its own message, exactly as before.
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
          const MicroLabel('TEST ACCOUNTS'),
          const SizedBox(height: 6),
          Text(
            '測試帳號\n'
            '　管理員：admin@example.com\n'
            '　一般使用者：user@example.com\n'
            '任一 Email 皆可登入並自動建立一般使用者帳號。',
            style: WallText.mono.copyWith(color: WallColors.microGrey),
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
