import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoPermission';

export class PermissionService {
  /**
   * 将 ArkWeb 请求的受保护资源映射为鸿蒙系统权限并动态申请
   * 用于 Paseo Voice Mode 麦克风及网页摄像头调用
   */
  public static async requestWebResources(
    context: common.UIAbilityContext,
    resources: Array<string>
  ): Promise<boolean> {
    const neededPerms: Array<Permissions> = [];

    for (let i = 0; i < resources.length; i++) {
      const res = resources[i];
      if (res === 'TYPE_AUDIO_CAPTURE' && neededPerms.indexOf('ohos.permission.MICROPHONE') < 0) {
        neededPerms.push('ohos.permission.MICROPHONE');
      } else if (res === 'TYPE_VIDEO_CAPTURE' && neededPerms.indexOf('ohos.permission.CAMERA') < 0) {
        neededPerms.push('ohos.permission.CAMERA');
      }
    }

    if (neededPerms.length === 0) {
      return true;
    }

    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const grantResult = await atManager.requestPermissionsFromUser(context, neededPerms);
      for (let i = 0; i < grantResult.authResults.length; i++) {
        if (grantResult.authResults[i] !== 0) {
          hilog.warn(DOMAIN, TAG, 'Permission denied by user: %{public}s', neededPerms[i]);
          return false;
        }
      }
      return true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'requestPermissionsFromUser failed: %{public}s', err.message);
      return false;
    }
  }
}
