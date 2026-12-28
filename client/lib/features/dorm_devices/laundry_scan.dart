import 'package:flutter/material.dart';

import '../../screens/scan_screen.dart';
import 'dorm_found.dart';
import 'dorm_platform.dart';
import 'laundry_controller.dart';

Future<DormCode?> scanDevice(BuildContext context,
        {LaundryController? model,
        String title = '扫一扫',
        DormDevice? deviceOnly,
        bool liveOnly = false}) =>
    Navigator.push<DormCode>(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'dorm/scan'),
            builder: (page) => ScanScreen(
                title: title,
                deviceOnly: deviceOnly,
                liveOnly: liveOnly,
                onDevice: (code) => Navigator.pop(page, code),
                onUnknown: model == null
                    ? null
                    : (context, raw) => showUnknownCode(context, model, raw))));
