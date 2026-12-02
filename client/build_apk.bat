@echo off
setlocal
if not defined AMAP_ANDROID_DEFINES_FILE set "AMAP_ANDROID_DEFINES_FILE=%LOCALAPPDATA%\SYLUlive\build-config\amap-android.json"
set "MAP_ARG="
if exist "%AMAP_ANDROID_DEFINES_FILE%" set MAP_ARG=--dart-define-from-file="%AMAP_ANDROID_DEFINES_FILE%"
flutter build apk %MAP_ARG% --release --target-platform android-arm64 ^
  --dart-define=APP_API_URL=https://sylulive.online/api ^
  --dart-define=JPUSH_APP_KEY=fbbd87f741e919f39519afe6
echo.
echo APK: build\app\outputs\flutter-apk\app-release.apk
pause
