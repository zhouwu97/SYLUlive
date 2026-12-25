import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:shenliyuan/providers/auth_provider.dart';
import 'package:shenliyuan/screens/login_screen.dart';

void main() {
  testWidgets('登录账号框允许输入完整邮箱', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => AuthProvider(
          Dio(),
          loadStoredAuth: false,
          onAuthenticated: () {},
        ),
        child: const MaterialApp(home: LoginScreen()),
      ),
    );

    final accountField = tester.widget<TextField>(
      find.byType(TextField).first,
    );
    expect(accountField.maxLength, 254);
    expect(accountField.keyboardType, TextInputType.emailAddress);
  });

  testWidgets('邮箱注册只需要基础协议，不展示教务授权', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>(
        create: (_) => AuthProvider(
          Dio(),
          loadStoredAuth: false,
          onAuthenticated: () {},
        ),
        child: const MaterialApp(home: LoginScreen()),
      ),
    );

    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();

    final agreement = find.byKey(const ValueKey('registration-agreement'));
    expect(agreement, findsOneWidget);
    expect(find.textContaining('《用户协议》'), findsOneWidget);
    expect(find.textContaining('教务授权'), findsNothing);

    // 没勾选协议时不发验证码，并说明原因。
    await tester.enterText(find.byType(TextField).last, 'new@example.test');
    await tester.tap(find.text('发送验证码'));
    await tester.pumpAndSettle();
    expect(find.text('请先阅读并同意用户协议和隐私政策'), findsOneWidget);

    await tester.tap(agreement);
    await tester.pump();
    expect(tester.widget<Checkbox>(agreement).value, isTrue);
    expect(find.text('请先阅读并同意用户协议和隐私政策'), findsNothing);
    expect(find.text('毕业人员注册'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
