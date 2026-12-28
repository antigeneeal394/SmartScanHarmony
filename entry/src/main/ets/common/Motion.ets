import { curves } from '@kit.ArkUI';

/**
 * 统一动效与按压反馈规范（HarmonyOS 5.0+ / API 12）：
 * - clickEffect 由渲染管线直接驱动（120Hz 零 JS 阻塞），保证所有按钮、卡片、胶囊均有即时跟手反馈；
 * - 物理弹簧曲线 curves.springMotion / interpolatingSpring，避免生硬线性跳变；
 * - 组件显隐使用轻量 opacity + translate 转场，不触发布局重排抖动。
 */
export class AppMotion {
  /** 标准动作按钮 / 底部工具栏 / 图标按钮按压回弹 */
  public static readonly CLICK_BTN: ClickEffect = {
    level: ClickEffectLevel.LIGHT,
    scale: 0.92
  };

  /** 卡片 / 列表项 / 面板选项轻按压反馈 */
  public static readonly CLICK_CARD: ClickEffect = {
    level: ClickEffectLevel.LIGHT,
    scale: 0.97
  };

  /** 中央悬浮扫描按钮强按压回弹 */
  public static readonly CLICK_FAB: ClickEffect = {
    level: ClickEffectLevel.MIDDLE,
    scale: 0.88
  };

  /** 胶囊筛选标签 / 压缩档位切换轻反馈 */
  public static readonly CLICK_CHIP: ClickEffect = {
    level: ClickEffectLevel.LIGHT,
    scale: 0.94
  };

  /** 轻快弹簧曲线：适用于按钮状态切换、面板展开、视图布局切换 */
  public static snappySpring(): ICurve {
    return curves.interpolatingSpring(0, 1, 320, 32);
  }

  /** 柔和页面/翻页弹簧曲线：适用于 Swiper 翻页与 Tab 切换 */
  public static pageSpring(): ICurve {
    return curves.springMotion(0.32, 0.92);
  }

  /** 子面板展开/收起转场（透明度 + 轻微位移，避免生硬闪烁） */
  public static panelTransition(): TransitionEffect {
    return TransitionEffect.OPACITY
      .animation({ duration: 180, curve: Curve.EaseOut })
      .combine(TransitionEffect.translate({ y: 10 }));
  }
}
