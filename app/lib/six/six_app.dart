import 'package:flutter/material.dart';

import '../desktop/platform.dart';

/// Root entry shell for Six-agents-go thin client:
/// - Desktop (Windows x64): P2 Official DSH minimal 3-column shell
/// - Mobile (Android 12): P3 QQ 3-tab shell (`消息` / `会话` / `备忘录`)
class SixShellRoot extends StatelessWidget {
  const SixShellRoot({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text(
          isDesktop ? 'Six-agents-go Desktop (P2 Thin Client)' : 'Six-agents-go Mobile (P3 Thin Client)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    );
  }
}
