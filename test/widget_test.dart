import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingora/data/course_repository.dart';
import 'package:lingora/data/progress.dart';
import 'package:lingora/main.dart';
import 'package:lingora/models/course.dart';
import 'package:lingora/services/notifications.dart';
import 'package:lingora/services/speech.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSpeech implements SpeechService {
  final said = <String>[];
  @override
  Future<void> say(String text, {String lang = 'en', bool slow = false, double rate = 1}) async =>
      said.add(text);
  @override
  Future<bool> get canListen async => false;
  @override
  Future<void> listen({required void Function(String) onWords, required void Function() onDone}) async =>
      onDone();
  @override
  Future<void> stopListening() async {}
}

class FakeNotifications implements NotificationService {
  bool grant = true;
  List<PlannedNotification> last = const [];
  @override
  void Function(String? payload)? get onTap => null;
  @override
  Future<bool> requestPermission() async => grant;
  @override
  Future<void> apply(List<PlannedNotification> plan) async => last = plan;
}

late FakeNotifications notifications;

Future<void> pumpApp(WidgetTester tester, Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  await tester.binding.setSurfaceSize(const Size(420, 1000));
  // Reduced motion stops looping animations so pumpAndSettle can finish.
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
    disableAnimations: true,
  );
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final course = Course.fromJson(
    jsonDecode(File('assets/courses/tr_en.json').readAsStringSync()) as Map<String, dynamic>,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        courseProvider.overrideWith((ref) async => course),
        courseOutlineProvider.overrideWith((ref) async => course),
        prefsProvider.overrideWithValue(p),
        speechProvider.overrideWithValue(FakeSpeech()),
        notificationServiceProvider.overrideWithValue(notifications = FakeNotifications()),
      ],
      child: const LingoraApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('onboarding leads to the learning path', (tester) async {
    await pumpApp(tester, {});
    expect(find.text('Çenebaz'), findsOneWidget);
    await tester.tap(find.text('Başla'));
    await tester.pumpAndSettle();
    expect(find.text('Ne için İngilizce?'), findsOneWidget);
    await tester.tap(find.text('Genel İngilizce'));
    await tester.pump();
    await tester.tap(find.text('İlk derse başla'));
    await tester.pumpAndSettle();
    // The short first lesson opens right away; leaving it lands on the path.
    expect(find.text('“merhaba” hangisi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('session-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Çık'));
    await tester.pumpAndSettle();

    expect(find.text('Merhaba!'), findsOneWidget);
    expect(find.text('Selamlaşma'), findsOneWidget);
    // The daily goal is not asked on the first run: the default for now.
    expect(find.text('0 / 20 XP'), findsOneWidget);
  });

  testWidgets('reminder prompt enables reminders and schedules them', (tester) async {
    // Asked from the second lesson on (not on the first run).
    await pumpApp(tester, {'progress_v1': '{"onboarded": true, "lessonsDone": 2}'});
    expect(find.text('Her gün hatırlatayım mı?'), findsOneWidget);
    expect(notifications.last, isEmpty);
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    expect(find.text('Her gün hatırlatayım mı?'), findsNothing);
    expect(notifications.last, hasLength(greaterThanOrEqualTo(reminderDays - 1)));
  });

  testWidgets('denied permission keeps reminders off', (tester) async {
    await pumpApp(tester, {'progress_v1': '{"onboarded": true, "lessonsDone": 2}'});
    notifications.grant = false;
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    expect(find.textContaining('izni verilmedi'), findsOneWidget);
    expect(notifications.last, isEmpty);
  });

  testWidgets('wrong answer shows the correct one and is remembered', (tester) async {
    await pumpApp(tester, {'progress_v1': '{"onboarded": true}'});
    await tester.tap(find.text('Bir iskele daha, hadi!'));
    await tester.pumpAndSettle();

    expect(find.text('“merhaba” hangisi?'), findsOneWidget);
    await tester.tap(find.text('coffee'));
    await tester.pump();
    await tester.tap(find.text('Kontrol et'));
    await tester.pumpAndSettle();
    expect(find.text('Doğru cevap:'), findsOneWidget);
    expect(find.text('0/8'), findsOneWidget); // wrong answers do not count as progress
    final saved = (await SharedPreferences.getInstance()).getString('progress_v1');
    expect(saved, contains('u1l1#0')); // kept for "Hatalarını çalış"

    await tester.tap(find.text('Devam'));
    await tester.pumpAndSettle();
    expect(find.text('Bu cümleyi çevir'), findsOneWidget);
  });

  testWidgets('correct word-bank answer is accepted', (tester) async {
    await pumpApp(tester, {'progress_v1': '{"onboarded": true}'});
    await tester.tap(find.text('Bir iskele daha, hadi!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('hello'));
    await tester.pump();
    await tester.tap(find.text('Kontrol et'));
    await tester.pumpAndSettle();
    expect(find.text('Doğru cevap:'), findsNothing);
    await tester.tap(find.text('Devam'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hello').last);
    await tester.pump();
    await tester.tap(find.text('Kontrol et'));
    await tester.pumpAndSettle();
    expect(find.text('Doğru cevap:'), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });
}
