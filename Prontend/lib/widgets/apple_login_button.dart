import 'package:flutter/material.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// Shared Apple-branded button. The parent owns loading/cancellation and session changes.
class AppleLoginButton extends StatelessWidget {
  const AppleLoginButton({
    super.key,
    required this.onPressed,
    this.enabled = true,
    this.height = 56,
  });

  final VoidCallback onPressed;
  final bool enabled;
  final double height;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !enabled,
    child: Opacity(
      opacity: enabled ? 1 : .5,
      child: SignInWithAppleButton(
        onPressed: enabled ? onPressed : () {},
        text: 'Apple로 로그인',
        height: height,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
    ),
  );
}
