import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shared foreground lifecycle state (updated by SixApp lifecycle observer).
class AppForegroundController extends Notifier<bool> {
  @override
  bool build() => true;

  void setForeground(bool value) {
    if (state != value) state = value;
  }
}

final appForegroundProvider = NotifierProvider<AppForegroundController, bool>(AppForegroundController.new);

/// Safe-mode flag stub for local runtime root bridge checks.
final localSafeModeProvider = Provider<bool>((ref) => false);
