import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'tokens.dart';

/// A short message that slides in at the bottom and leaves by itself, with an optional action.
class QsToast {
  QsToast._();

  static void show(String message, {IconData icon = Icons.check_circle_outline, Color? color, String? action, VoidCallback? onAction, int seconds = 4}) {
    if (Get.isSnackbarOpen) Get.closeCurrentSnackbar();
    Get.showSnackbar(GetSnackBar(
      messageText: Text(message, style: TextStyle(color: Qs.text, fontSize: 13)),
      icon: Icon(icon, color: color ?? Qs.green, size: 20),
      backgroundColor: Qs.raised,
      borderColor: Qs.line,
      borderWidth: 1,
      borderRadius: 10,
      margin: const EdgeInsets.all(14),
      maxWidth: 520,
      duration: Duration(seconds: seconds),
      animationDuration: const Duration(milliseconds: 320),
      forwardAnimationCurve: Curves.easeOutCubic,
      snackPosition: SnackPosition.BOTTOM,
      mainButton: action == null
          ? null
          : TextButton(
              onPressed: () {
                Get.closeCurrentSnackbar();
                onAction?.call();
              },
              child: Text(action, style: TextStyle(color: Qs.purple, fontWeight: FontWeight.w700)),
            ),
    ));
  }

  static void error(Object e) => show('$e', icon: Icons.error_outline, color: Qs.red, seconds: 5);
}
