import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/state/locale_state.dart';

import 'english_preview.dart';
import 'quiet_performance.dart';

void applyTestDefaults() {
  debugDesktop = false;
  PerformanceChannel.create = QuietPerformanceChannel.new;
  AppLanguageController.initial = AppLanguage.zh;
  AppLocale.use(AppLocale.zhCN);
  setUpEnglishPreview();
}
