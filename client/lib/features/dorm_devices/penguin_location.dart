import 'dart:async';
import 'dart:math';

import 'package:geolocator/geolocator.dart';

import 'penguin_protocol.dart';

typedef PenguinLocator = Future<PenguinPosition?> Function();

const _pi = 3.1415926535897932384626;
const _a = 6378245.0;
const _ee = 0.00669342162296594323;

double _transformLatitude(double x, double y) {
  var ret = -100.0 +
      2.0 * x +
      3.0 * y +
      0.2 * y * y +
      0.1 * x * y +
      0.2 * sqrt(x.abs());
  ret += (20.0 * sin(6.0 * x * _pi) + 20.0 * sin(2.0 * x * _pi)) * 2.0 / 3.0;
  ret += (20.0 * sin(y * _pi) + 40.0 * sin(y / 3.0 * _pi)) * 2.0 / 3.0;
  ret +=
      (160.0 * sin(y / 12.0 * _pi) + 320.0 * sin(y * _pi / 30.0)) * 2.0 / 3.0;
  return ret;
}

double _transformLongitude(double x, double y) {
  var ret =
      300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(x.abs());
  ret += (20.0 * sin(6.0 * x * _pi) + 20.0 * sin(2.0 * x * _pi)) * 2.0 / 3.0;
  ret += (20.0 * sin(x * _pi) + 40.0 * sin(x / 3.0 * _pi)) * 2.0 / 3.0;
  ret +=
      (150.0 * sin(x / 12.0 * _pi) + 300.0 * sin(x / 30.0 * _pi)) * 2.0 / 3.0;
  return ret;
}

/// 系统定位给 WGS-84，胖乖按国内地图的 GCJ-02 口径核对位置。
PenguinPosition wgs84ToGcj02(double latitude, double longitude) {
  if (!(longitude > 73.66 &&
      longitude < 135.05 &&
      latitude > 3.86 &&
      latitude < 53.55)) {
    return (latitude: latitude, longitude: longitude);
  }
  final deltaLatitude = _transformLatitude(longitude - 105.0, latitude - 35.0);
  final deltaLongitude =
      _transformLongitude(longitude - 105.0, latitude - 35.0);
  final radian = latitude / 180.0 * _pi;
  var magic = sin(radian);
  magic = 1 - _ee * magic * magic;
  final sqrtMagic = sqrt(magic);
  return (
    latitude: latitude +
        (deltaLatitude * 180.0) /
            ((_a * (1 - _ee)) / (magic * sqrtMagic) * _pi),
    longitude: longitude +
        (deltaLongitude * 180.0) / (_a / sqrtMagic * cos(radian) * _pi),
  );
}

/// 只在确认下单时取一次前台位置。拒绝、定位关闭或超时由胖乖决定是否受理。
Future<PenguinPosition?> currentPenguinPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }
    final point = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    if (!point.latitude.isFinite ||
        !point.longitude.isFinite ||
        point.latitude.abs() > 90 ||
        point.longitude.abs() > 180) {
      return null;
    }
    return wgs84ToGcj02(point.latitude, point.longitude);
  } on LocationServiceDisabledException {
    return null;
  } on PermissionDeniedException {
    return null;
  } on TimeoutException {
    return null;
  }
}
