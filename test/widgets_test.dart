// Guards the two 元件 contracts that every page depends on (spec §2、§7):
// StatusBadge must colour every 繁中 狀態 label it can be handed without
// throwing, and BrowsePill's three segments must each clear 44×44.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:place_echo/core/widgets.dart';
import 'package:place_echo/theme.dart';

/// 每一個 StatusBadge 可能收到的字串：MyStoryEntry.statusLabel 八種、
/// moderationStatusLabel() 四種，加上使用者的「已停權」。
const _allLabels = <String>[
  '草稿',
  '待審',
  '已發布（新版待審）',
  '已發布',
  '已發布（新版遭拒）',
  '已拒絕',
  '已下架',
  '已刪除',
  '已核准',
  '已停權',
];

Widget _host(Widget child) => MaterialApp(
  theme: wallTheme(),
  home: Scaffold(body: Center(child: child)),
);

Color _badgeBackground(WidgetTester tester) {
  final container = tester.widget<Container>(
    find.descendant(of: find.byType(StatusBadge), matching: find.byType(Container)),
  );
  return ((container.decoration! as BoxDecoration).color)!;
}

Color _badgeForeground(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byType(StatusBadge), matching: find.byType(Text)),
  );
  return text.style!.color!;
}

void main() {
  testWidgets('StatusBadge 每一種狀態文案都能渲染', (tester) async {
    for (final label in _allLabels) {
      await tester.pumpWidget(_host(StatusBadge(label)));
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('StatusBadge 未知文案退回中性樣式而不是丟例外', (tester) async {
    await tester.pumpWidget(_host(const StatusBadge('狀態不明')));
    expect(tester.takeException(), isNull);
    expect(_badgeBackground(tester), WallColors.surfaceContainerHigh);
    expect(_badgeForeground(tester), WallColors.chipUnselected);
  });

  testWidgets('待審／已發布／已拒絕 三族群的顏色彼此可區分', (tester) async {
    final seen = <String, (Color, Color)>{};
    for (final label in ['待審', '已發布', '已拒絕']) {
      await tester.pumpWidget(_host(StatusBadge(label)));
      seen[label] = (_badgeBackground(tester), _badgeForeground(tester));
    }
    expect(seen.values.toSet(), hasLength(3));

    // 同一族群的變體共用配色，才不會讓同義狀態看起來像不同狀態。
    for (final pair in [
      ('待審', '已發布（新版待審）'),
      ('已發布', '已核准'),
      ('已拒絕', '已發布（新版遭拒）'),
      ('已拒絕', '已停權'),
      ('已拒絕', '已下架'),
    ]) {
      await tester.pumpWidget(_host(StatusBadge(pair.$2)));
      expect(
        (_badgeBackground(tester), _badgeForeground(tester)),
        seen[pair.$1],
        reason: '${pair.$2} 應與 ${pair.$1} 同色',
      );
    }
  });

  testWidgets('WallFilterChip 與 EraScrubber 的每個項目也都 ≥44', (tester) async {
    int? picked;
    await tester.pumpWidget(
      _host(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            WallFilterChip(label: '待審', selected: true, onTap: () {}),
            EraScrubber(
              decades: const [null, 1950, 1960],
              selected: null,
              onChanged: (d) => picked = d,
            ),
          ],
        ),
      ),
    );
    expect(
      tester.getSize(find.ancestor(
        of: find.text('待審'),
        matching: find.byType(InkWell),
      )).height,
      greaterThanOrEqualTo(44),
    );
    for (final label in ['全部', '50', '60']) {
      expect(tester.getSize(find.text(label)).height, lessThan(44));
      expect(
        tester.getSize(find.ancestor(
          of: find.text(label),
          matching: find.byType(SizedBox),
        ).first),
        const Size(44, 44),
      );
    }
    await tester.tapAt(tester.getCenter(find.text('60')));
    expect(picked, 1960);
  });

  testWidgets('骨架磚在 disableAnimations 為真時不播動畫', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: wallTheme(),
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: WallSkeleton()),
        ),
      ),
    );
    // 若動畫仍在跑，pumpAndSettle 會逾時。
    await tester.pumpAndSettle();
    expect(find.byType(WallSkeleton), findsOneWidget);
  });

  testWidgets('Panel／MicroLabel／AuditRow 可渲染', (tester) async {
    await tester.pumpWidget(
      _host(
        const Panel(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MicroLabel('AUDIT LOG'),
              Panel(nested: true, child: MicroLabel('2026-08-16')),
              AuditRow(
                time: '08-16 10:22',
                action: '核准 版本 #a41c',
                actionColor: Color(0xFFE0A458),
                reason: '理由：符合規範',
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('核准 版本 #a41c'), findsOneWidget);
  });

  testWidgets('BrowsePill 三個分段各自有 ≥44×44 的命中區', (tester) async {
    final tapped = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: wallTheme(),
        home: Scaffold(
          body: Stack(
            children: [
              Align(
                alignment: Alignment.bottomCenter,
                child: BrowsePill(index: 0, onSelect: tapped.add),
              ),
            ],
          ),
        ),
      ),
    );

    final segments = find.descendant(
      of: find.byType(BrowsePill),
      matching: find.byType(InkWell),
    );
    expect(segments, findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      final size = tester.getSize(segments.at(i));
      expect(size.height, greaterThanOrEqualTo(44), reason: '分段 $i 高度');
      expect(size.width, greaterThanOrEqualTo(44), reason: '分段 $i 寬度');
    }

    await tester.tap(segments.at(1));
    expect(tapped, [1]);
  });

  testWidgets('FilledButton 在無限寬度的 Row 中不會因 minimumSize 崩潰', (tester) async {
    // Regression: minimumSize: Size.fromHeight(52) is Size(infinity, 52),
    // which reaches RenderConstrainedBox as minWidth: infinity and throws
    // in any unbounded-width parent — e.g. the moderation queue's action row.
    await tester.pumpWidget(MaterialApp(
      theme: wallTheme(),
      home: Scaffold(
        body: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [FilledButton(onPressed: () {}, child: const Text('核准'))],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Panel 底層必須是 Card（稽核與我的投稿的 finder 依賴它）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: wallTheme(),
      home: const Scaffold(body: Panel(child: Text('內容'))),
    ));
    expect(
      find.descendant(of: find.byType(Panel), matching: find.byType(Card)),
      findsOneWidget,
    );
  });

  testWidgets('StatusBadge 認得故事生命週期的「上架中」', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: StatusBadge('上架中')),
    ));
    final box = tester.widget<Container>(find.descendant(
      of: find.byType(StatusBadge), matching: find.byType(Container)).first);
    expect((box.decoration as BoxDecoration).color, WallColors.okContainer);
  });
}
