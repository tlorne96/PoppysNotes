// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:notebook_pro/main.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('renders the notebook workspace', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('NOTEBOOK'), findsOneWidget);
    expect(find.text('Field Notes'), findsOneWidget);
    expect(find.text('Add a photo to start a page'), findsOneWidget);
    expect(find.byTooltip('Pen settings'), findsOneWidget);
    expect(find.byTooltip('Reset view'), findsOneWidget);
    expect(find.text('Page 1'), findsOneWidget);
  });

  testWidgets('offers gallery and camera import actions', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    await tester.tap(find.text('Media'));
    await tester.pumpAndSettle();

    expect(find.text('Choose from photos'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
  });

  testWidgets('can add a page and switch notebooks', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    await tester.tap(find.byTooltip('Add page'));
    await tester.pump();
    expect(find.text('Page 2'), findsOneWidget);

    await tester.tap(find.text('Field Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Site Survey'));
    await tester.pumpAndSettle();
    expect(find.text('Site Survey'), findsOneWidget);
    expect(find.text('Page 1'), findsOneWidget);
  });

  testWidgets('can toggle dark mode', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    await tester.tap(find.byTooltip('Use dark mode'));
    await tester.pump();
    expect(find.byTooltip('Use light mode'), findsOneWidget);
  });

  testWidgets('can rename a page and notebook', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    await tester.tap(find.text('Page 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rename page'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Inspection page');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Inspection page'), findsOneWidget);

    await tester.tap(find.text('Field Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rename notebook').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Renamed notebook');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Renamed notebook'), findsOneWidget);
  });
}
