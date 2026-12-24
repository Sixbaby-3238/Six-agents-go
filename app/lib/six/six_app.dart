import 'package:flutter/material.dart';

import '../desktop/platform.dart';
import 'desktop/six_desktop_shell.dart';
import 'mobile/six_mobile_shell.dart';

/// Root thin-client router:
/// - Desktop (Windows x64): Official DSH minimal 3-column shell (`SixDesktopShell`)
/// - Mobile (Android 12): QQ 3-tab shell (`SixMobileShell`)
class SixShellRoot extends StatelessWidget {
  const SixShellRoot({super.key});

  @override
  Widget build(BuildContext context) {
    return isDesktop ? const SixDesktopShell() : const SixMobileShell();
  }
}
