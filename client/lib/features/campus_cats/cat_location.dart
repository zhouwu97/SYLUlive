import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as image;

import '../../platform/app_platform.dart';

typedef CatPoint = ({int lat, int lon});

CatPoint? _point(double lat, double lon) {
  if (!lat.isFinite ||
      !lon.isFinite ||
      lat.abs() > 90 ||
      lon.abs() > 180 ||
      (lat == 0 && lon == 0)) {
    return null;
  }
  // 在离开照片解码或系统定位边界前量化，草稿与投稿均不保留原始坐标。
  return (lat: (lat * 1000).round(), lon: (lon * 1000).round());
}

typedef CatFix = ({CatPoint point, int accuracy, DateTime sampledAt});

({CatPoint point, int? accuracy})? photoSightingPoint(image.ExifData exif) {
  if (exif.isEmpty) return null;
  final gps = exif.gpsIfd;
  final datum =
      gps[0x12]?.toString().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (datum != null && datum != 'WGS84' && datum != 'WGS1984') return null;
  double? axis(int tag, String positive, String negative) {
    final parts = gps[tag];
    final ref = gps[tag - 1]?.toString().trim().toUpperCase();
    if (parts is! image.IfdValueRational ||
        parts.length != 3 ||
        parts.value.any((p) => p.denominator == 0) ||
        (ref != positive && ref != negative)) {
      return null;
    }
    final min = parts.toDouble(1), sec = parts.toDouble(2);
    if (min >= 60 || sec >= 60) return null;
    final value = parts.toDouble() + min / 60 + sec / 3600;
    return ref == negative ? -value : value;
  }

  final lat = axis(2, 'N', 'S'), lon = axis(4, 'E', 'W');
  final point = lat == null || lon == null ? null : _point(lat, lon);
  if (point == null) return null;
  final error = gps[0x001f]; // GPSHPositioningError，单位为米；缺失不等于实测误差为零。
  if (error == null) return (point: point, accuracy: null);
  if (error is! image.IfdValueRational ||
      error.length != 1 ||
      error.value.first.denominator == 0) {
    throw const FormatException('照片的定位误差无效，请换用原图或现场重拍。');
  }
  return (point: point, accuracy: error.toDouble().ceil());
}

bool get canLocateSighting => switch (AppPlatforms.current) {
      AppPlatform.android ||
      AppPlatform.ios ||
      AppPlatform.ohos ||
      AppPlatform.web =>
        true,
      _ => false,
    };

class SightingLocationError implements Exception {
  const SightingLocationError(this.message);
  final String message;
}

Future<CatFix> currentSightingPoint() async {
  final double lat, lon, accuracy;
  final DateTime sampledAt;
  if (AppPlatforms.current.isOhos) {
    try {
      final coords = (await const MethodChannel('shenliyuan/cat_location')
          .invokeListMethod<num>('current'))!;
      lat = coords[0].toDouble();
      lon = coords[1].toDouble();
      accuracy = coords[2].toDouble();
      sampledAt =
          DateTime.fromMillisecondsSinceEpoch(coords[3].toInt(), isUtc: true);
    } on PlatformException catch (e) {
      throw SightingLocationError(
          e.code == 'DENIED' ? '未授权位置，可改选带拍摄地点的原图。' : '定位不可用，请重试或改选带拍摄地点的原图。');
    }
  } else {
    if (!AppPlatforms.current.isWeb) {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const SightingLocationError('系统定位已关闭，请开启后重试，或改选带拍摄地点的原图。');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw const SightingLocationError('未授权位置，可在系统设置开启，或改选带拍摄地点的原图。');
      }
    }
    try {
      final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 15)));
      lat = p.latitude;
      lon = p.longitude;
      accuracy = p.accuracy;
      sampledAt = p.timestamp.toUtc();
    } on TimeoutException {
      throw const SightingLocationError('定位超时，请重试或改选带拍摄地点的原图。');
    } on PermissionDeniedException {
      throw const SightingLocationError('未授权位置，可改选带拍摄地点的原图。');
    }
  }
  if (!accuracy.isFinite || accuracy <= 0 || accuracy > 250) {
    throw const SightingLocationError('定位范围过大，请到开阔处重试，或改选带拍摄地点的原图。');
  }
  final point = _point(lat, lon);
  if (point == null) throw const SightingLocationError('未取得有效地点，可改选带拍摄地点的原图。');
  return (point: point, accuracy: accuracy.ceil(), sampledAt: sampledAt);
}
