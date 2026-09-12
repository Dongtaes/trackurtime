import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';

/// Email one-time-code sign-in, in two steps: send a code, then verify it.
///
/// A failed send or verify shows the error in the dialog rather than closing
/// it — closing on failure would make the user retype the email (or the
/// code) with no idea why the first attempt did not work.
Future<void> showSignInDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const _SignInDialog(),
);

enum _Step { email, code }

class _SignInDialog extends ConsumerStatefulWidget {
  const _SignInDialog();

  @override
  ConsumerState<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends ConsumerState<_SignInDialog> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();

  _Step _step = _Step.email;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Sign in'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_step == _Step.email)
            TextField(
              controller: _emailController,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
            )
          else ...[
            Text('A six-digit code was sent to ${_emailController.text}.'),
            const SizedBox(height: 12),
            TextField(
              controller: _codeController,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Code'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_step == _Step.email ? 'Send code' : 'Verify'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_step == _Step.email) {
      if (_emailController.text.isEmpty) {
        setState(() => _error = 'Enter an email address.');
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        await ref.read(syncAuthProvider).sendCode(_emailController.text);
        setState(() {
          _busy = false;
          _step = _Step.code;
        });
      } catch (e) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
      return;
    }

    if (_codeController.text.isEmpty) {
      setState(() => _error = 'Enter the code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(syncAuthProvider).verify(
            email: _emailController.text,
            token: _codeController.text,
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }
}
