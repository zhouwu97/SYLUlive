import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import MethodChannel, { MethodCallHandler, MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import photoAccessHelper from '@ohos.file.photoAccessHelper';
import fs from '@ohos.file.fs';
import geoLocationManager from '@ohos.geoLocationManager';
import common from '@ohos.app.ability.common';

export default class OhosCatLocationPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  constructor(context?: common.UIAbilityContext) {
    if (context) {
      this.context = context;
    }
  }

  getUniqueClassName(): string {
    return 'OhosCatLocationPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    if (!this.context) {
      this.context = binding.getApplicationContext() as common.UIAbilityContext;
    }
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'shenliyuan/cat_location');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null);
      this.channel = null;
    }
    this.context = null;
  }

  async onMethodCall(call: MethodCall, result: MethodResult): Promise<void> {
    if (call.method === 'pickPhoto') {
      try {
        const picked = await new photoAccessHelper.PhotoViewPicker().select({
          MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1
        });
        if (picked.photoUris.length === 0) { result.success(null); return; }
        const file = await fs.open(picked.photoUris[0], fs.OpenMode.READ_ONLY);
        try {
          const size = (await fs.stat(file.fd)).size;
          if (size > (call.args as number)) { result.error('TOO_LARGE', '原图超过 20 MiB', null); return; }
          const data = new ArrayBuffer(size);
          if (await fs.read(file.fd, data) !== size) { result.error('UNAVAILABLE', '照片读取不完整', null); return; }
          result.success(new Uint8Array(data));
        } finally { await fs.close(file); }
      } catch (_) {
        result.error('UNAVAILABLE', '无法读取所选照片', null);
      }
      return;
    }
    if (call.method !== 'current' || !this.context) {
      result.notImplemented();
      return;
    }
    try {
      const grants = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        this.context, ['ohos.permission.APPROXIMATELY_LOCATION', 'ohos.permission.LOCATION']);
      if (grants.authResults[0] !== 0) {
        result.error('DENIED', '未授权位置', null);
        return;
      }
      const request: geoLocationManager.SingleLocationRequest = {
        locatingPriority: geoLocationManager.LocatingPriority.PRIORITY_ACCURACY,
        locatingTimeoutMs: 15000
      };
      const p = await geoLocationManager.getCurrentLocation(request);
      result.success([p.latitude, p.longitude, p.accuracy, p.timeStamp]);
    } catch (_) {
      result.error('UNAVAILABLE', '本次定位不可用', null);
    }
  }
}
