import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'services/school_sync.dart';
import 'app_bootstrap.dart';
import 'platform/contracts/reminder_notification_client.dart';
import 'platform/contracts/push_client.dart';
import 'platform/contracts/system_notification_client.dart';
import 'platform/contracts/external_navigator.dart';
import 'platform/app_platform.dart';
import 'platform/common/jpush_client.dart';
import 'platform/common/local_reminder_notification_client.dart';
import 'platform/common/system_notification_client.dart';
import 'platform/common/url_launcher_external_navigator.dart';
import 'platform/darwin/darwin_reminder_notification_client.dart';
import 'platform/other/unsupported_reminder_notification_client.dart';

void _registerPlatformClients() {
  switch (AppPlatforms.current) {
    case AppPlatform.android:
    case AppPlatform.ios:
      ReminderNotificationClient.register(LocalReminderNotificationClient());
      PushClient.register(JPushClient());
      SystemNotificationClient.register(LocalSystemNotificationClient());
      ExternalNavigator.register(const UrlLauncherExternalNavigator());
    case AppPlatform.macos:
      ReminderNotificationClient.register(DarwinReminderNotificationClient());
      PushClient.register(UnsupportedPushClient());
      SystemNotificationClient.register(UnsupportedSystemNotificationClient());
      ExternalNavigator.register(const UnsupportedExternalNavigator());
    case AppPlatform.ohos:
    case AppPlatform.web:
    case AppPlatform.other:
      ReminderNotificationClient.register(
        UnsupportedReminderNotificationClient(),
      );
      PushClient.register(UnsupportedPushClient());
      SystemNotificationClient.register(UnsupportedSystemNotificationClient());
      ExternalNavigator.register(const UnsupportedExternalNavigator());
  }
}

@pragma('vm:entry-point')
Future<void> schoolSyncWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  _registerPlatformClients();
  var updated = false;
  try {
    await SystemNotificationClient.current()
        .initialize(onNotificationTap: (_) {});
    updated = await SchoolSync.backgroundRefresh();
  } catch (_) {
    // 后台没有交互入口，保留上次快照，回到前台后处理登录。
    updated = false;
  } finally {
    await const MethodChannel('shenliyuan/school_sync')
        .invokeMethod('finished', updated);
  }
}

void main() {
  _registerPlatformClients();
  appBootstrap();
}
