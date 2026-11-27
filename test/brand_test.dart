// La marca: el nombre viejo no vuelve y el ícono sale del mismo dibujo.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:the_messenger/presentation/widgets/brand_intro.dart';
import 'package:the_messenger/presentation/widgets/brand.dart';
import 'helpers/localized_app.dart';

void main() {
  test('el nombre viejo no aparece en el código ni en la config visible', () {
    final old = RegExp(r'The Messenger|THE MESSENGER|theMessenger');
    final files = [
      ...Directory('lib').listSync(recursive: true).whereType<File>(),
      File('ios/Runner/Info.plist'),
      File('ios/Runner.xcodeproj/project.pbxproj'),
      File('android/app/build.gradle.kts'),
      File('android/app/src/main/AndroidManifest.xml'),
    ].where((f) => f.path.endsWith('.dart') || !f.path.contains('lib/'));
    for (final f in files) {
      expect(old.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });

  test('el bundle ID es el de Cursus en iOS y Android', () {
    expect(File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
        contains('PRODUCT_BUNDLE_IDENTIFIER = com.oraki.cursus;'));
    expect(File('android/app/build.gradle.kts').readAsStringSync(),
        contains('applicationId = "com.oraki.cursus"'));
  });

  test('los PNG de la marca existen (tool/gen_icon_test.dart)', () {
    for (final p in [
      'assets/icon/icon.png',
      'assets/icon/icon_foreground.png',
      'assets/icon/splash_seal.png',
    ]) {
      expect(File(p).existsSync(), isTrue, reason: p);
    }
  });

  testWidgets('BrandMark se dibuja en sus dos disposiciones', (tester) async {
    for (final layout in BrandLayout.values) {
      await tester.pumpWidget(MaterialApp(
        locale: kTestLocale,
      supportedLocales: kTestSupportedLocales,
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Scaffold(
          body: Center(child: BrandMark(layout: layout, tagline: true)),
        ),
      ));
      expect(find.text('VIA IMPERIA'), findsOneWidget);
      expect(find.byType(BrandSeal),
          layout == BrandLayout.wordmark ? findsNothing : findsOneWidget);
      expect(find.text('CARTAS DE ROMA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('la intro de Oraki da paso a la app (y tocarla la salta)',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: BrandIntroGate(child: Text('APP')),
    ));
    expect(find.text('GAMES'), findsOneWidget);
    expect(find.text('APP'), findsNothing);
    await tester.tap(find.byType(BrandIntro));
    await tester.pumpAndSettle();
    expect(find.text('APP'), findsOneWidget);
    expect(find.byType(BrandIntro), findsNothing);
  });

  test('el splash nativo es el de Oraki Games', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('color: "#231E1A"'));
    for (final p in [
      'assets/brand/oraki_logo_light_on_dark.webp',
      'assets/icon/oraki_splash_logo.png',
      'assets/icon/oraki_splash_a12.png',
      'assets/fonts/ZenKakuGothicNew-Bold.ttf',
    ]) {
      expect(File(p).existsSync(), isTrue, reason: p);
    }
  });
}
