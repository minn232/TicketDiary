import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ticketdiary/main.dart';
import 'package:ticketdiary/screen/diary_screen.dart';
import 'package:ticketdiary/widgets/age_confirmation_gate.dart';
import 'package:ticketdiary/widgets/first_launch_choice_sheet.dart';
import 'package:ticketdiary/widgets/tab_nav_coordinator.dart';
import 'support/fake_api.dart';

void main() {
  testWidgets('기존 게스트는 앱 시작 후 다이어리에서 티켓을 추가할 수 있다', (tester) async {
    mockStorage();
    installApi(sessionResponse);
    TabNavCoordinator.resetForTest();
    addTearDown(TabNavCoordinator.resetForTest);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AgeConfirmationGate.preferenceKey, true);
    await prefs.setString(FirstLaunchChoiceSheet.preferenceKey, 'guest');
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TicketDiaryApp());
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(find.byType(DiaryScreen), findsOneWidget);
    expect(find.text('티켓 추가'), findsOneWidget);
    expect(find.byType(FirstLaunchChoiceSheet), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
