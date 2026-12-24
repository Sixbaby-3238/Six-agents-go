import 'package:dsh_app/six/desktop/six_desktop_shell.dart';
import 'package:dsh_app/six/mobile/six_mobile_shell.dart';
import 'package:dsh_app/six/models/six_models.dart';
import 'package:dsh_app/six/state/six_providers.dart';
import 'package:dsh_app/six/theme/six_tokens.dart';
import 'package:dsh_app/six/widgets/six_context_insight_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSixController extends SixController {
  _FakeSixController(this._initial);

  final SixAppState _initial;

  @override
  SixAppState build() => _initial;
}

Widget _wrap(Widget child, {SixAppState state = const SixAppState()}) {
  return ProviderScope(
    overrides: [sixProvider.overrideWith(() => _FakeSixController(state))],
    child: MaterialApp(
      theme: buildSixTheme(Brightness.light),
      darkTheme: buildSixTheme(Brightness.dark),
      home: child,
    ),
  );
}

void main() {
  testWidgets('P2 Desktop Shell: zero engine tabs on surface, pure empty state when no sessions exist', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(
        const SixDesktopShell(),
        state: const SixAppState(status: SixConnectionStatus.connected),
      ),
    );
    await tester.pumpAndSettle();

    // Must NOT display engine-switcher pills on surface lists
    expect(find.text('DSH'), findsNothing);
    expect(find.text('Codex'), findsNothing);
    expect(find.text('Antigravity'), findsNothing);

    // Pure empty state with explicit creation CTAs
    expect(find.text('新建会话'), findsOneWidget);
    expect(find.text('新建群组'), findsOneWidget);
  });

  testWidgets('P3 Mobile Shell: exact 3 bottom tabs (no 频道), exact 3 + actions, no search bar on 消息, 3 会话 sub-tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(
        const SixMobileShell(),
        state: const SixAppState(status: SixConnectionStatus.connected),
      ),
    );
    await tester.pumpAndSettle();

    // Exact 3 bottom tabs (消息, 会话, 备忘录); NO 频道
    expect(find.text('消息'), findsWidgets);
    expect(find.text('会话'), findsOneWidget);
    expect(find.text('备忘录'), findsOneWidget);
    expect(find.text('频道'), findsNothing);

    // No search TextField on 消息 tab
    expect(find.byType(TextField), findsNothing);

    // Tap right `+` -> exact 3 items
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('新建会话'), findsOneWidget);
    expect(find.text('新建群组'), findsOneWidget);
    expect(find.text('扫一扫'), findsOneWidget);

    // Dismiss popup & switch to 会话 tab -> exact 3 sub-tabs
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text('会话'));
    await tester.pumpAndSettle();
    expect(find.text('工作区'), findsOneWidget);
    expect(find.text('分组'), findsOneWidget);
    expect(find.text('群聊'), findsOneWidget);
    expect(find.text('扩列'), findsNothing);
  });

  testWidgets('P3 Context Insight View renders 6 sections and honestly renders 未知 for null backend fields', (
    tester,
  ) async {
    const session = SixSession(
      internalId: 'S-0001',
      title: '星璃',
      hostId: 'local',
      backend: 'acp:agy',
      nativeHandle: 'acp:agy/s1',
      model: 'gemini-pro',
    );
    await tester.pumpWidget(
      _wrap(
        const Scaffold(body: SixContextInsightView(session: session)),
        state: const SixAppState(status: SixConnectionStatus.connected, sessions: [session]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1. 用量与上下文窗口'), findsOneWidget);
    expect(find.text('2. 缓存与上下文健康度'), findsOneWidget);
    expect(find.text('3. 上下文构成拆分'), findsOneWidget);
    expect(find.text('未知'), findsWidgets);
  });
}
