import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'responsive_text.dart';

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
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: Opacity(
      opacity: enabled ? 1 : .5,
      // The packaged button derives its font size from height (56 × .43).
      // Keep the official logo but use the same typography as the Kakao button.
      child: CupertinoButton(
        onPressed: enabled ? onPressed : null,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: Colors.black,
        disabledColor: Colors.black,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ExcludeSemantics(
              child: CustomPaint(
                size: Size(context.sp(16) * 25 / 31, context.sp(16)),
                painter: AppleLogoPainter(color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Apple로 로그인',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: context.sp(16),
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
