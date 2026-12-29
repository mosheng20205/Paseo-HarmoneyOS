import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoSystemBar';

export class SystemBarService {
  private static mainWindow: window.Window | null = null;
  private static isDarkBackground: boolean = true;

  public static attachWindow(win: window.Window): void {
    SystemBarService.mainWindow = win;
    SystemBarService.apply(SystemBarService.isDarkBackground);
  }

  public static detachWindow(): void {
    SystemBarService.mainWindow = null;
  }

  public static reapply(): void {
    SystemBarService.apply(SystemBarService.isDarkBackground);
  }

  public static apply(isDarkBackground: boolean): void {
    SystemBarService.isDarkBackground = isDarkBackground;
    const win = SystemBarService.mainWindow;
    if (!win) {
      return;
    }
    const contentColor = isDarkBackground ? '#FFFFFF' : '#000000';
    const props: window.SystemBarProperties = {
      statusBarColor: '#00000000',
      navigationBarColor: '#00000000',
      statusBarContentColor: contentColor,
      navigationBarContentColor: contentColor
    };
    win.setWindowSystemBarProperties(props).catch((err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}d %{public}s', err.code, err.message);
    });
  }
}
