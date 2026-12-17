# 取件码 PickupCodes

集合各平台快递取件码的 iOS App，并可一键跳转各平台取件码页。个人自用。

## 功能

- **取件码列表**：待取/已取分组，显示取件码、驿站、快递公司、平台来源、添加时间；左滑标记已取，右滑删除。
- **大字详情页**：取件码大字展示，方便在驿站出示；一键复制。
- **短信解析添加**：粘贴取件短信全文，自动识别取件码（如 `8-2-3456`、`取件码123456`、丰巢柜码）、驿站名、快递公司和平台；也可手动输入。
- **剪贴板检测**：回到 App 时若剪贴板里有疑似取件短信，会提示一键添加（不自动添加）。
- **平台跳转**：拼多多 / 菜鸟 / 淘宝 / 京东 / 抖音大按钮一键跳取件码页，没装 App 时打开网页版。

## 液态玻璃与精致交互（iOS 26）

- **液态玻璃**：iOS 26 上取件码卡片、平台大按钮、详情大字码容器使用系统 Liquid Glass（`.glassEffect()` / `GlassEffectContainer` / `.buttonStyle(.glass/.glassProminent)`），带平台色 tint；Tab 栏、工具栏、Sheet 由系统自动采用液态玻璃。柔和渐变背景衬托玻璃折射，取件码大字保持高对比可读。
- **精致交互**：玻璃按钮按压形变与高光跟随（`.interactive()`）、卡片出现/标记已取/列表增删的 spring 弹性动画、滑动操作全滑、复制成功与标记已取的触感反馈（`sensoryFeedback`）、Tab 切换动画与轻触感、详情页大字码入场弹性动画、平台按钮错峰入场、空状态玻璃圆徽插画式排版。
- **滚动顶部渐变**：取消顶部分割线，内容滚到导航栏下方渐变透明。iOS 26 用系统 `scrollEdgeEffectStyle(.soft)`；低版本用自定义顶部渐变遮罩 + 隐藏导航栏背景/分割线（`UINavigationBarAppearance` 去 shadow）。列表、平台跳转、详情页均已应用。
- **App 图标**：液态玻璃质感图标（渐变玻璃卡 + 包裹 + 二维码徽标），1024×1024 无透明通道，位于 `PickupCodes/Assets.xcassets/AppIcon.appiconset/`。
- **参考实现**：借鉴 conorluddy/LiquidGlassReference、muhittincamdali/LiquidGlassKit 的原生 glassEffect + iOS 17 Material 双路径写法，未引入第三方依赖；iOS 26 顶边只用系统 scroll edge 渐变、不叠手动遮罩，避免发灰。
- **兼容**：部署目标保持 iOS 17.0；iOS 17–25 自动回退毛玻璃（`.ultraThinMaterial`）卡片与 bordered 按钮，动画与触感保留。编译需 iOS 26 SDK（Xcode 26+），故 Actions runner 为 macos-26（macos-15 默认 Xcode 16.4 不含 iOS 26 SDK）。

## 平台跳转 Scheme

| 平台 | 跳转地址 | 核实情况 |
|---|---|---|
| 拼多多 | `pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11` | 用户提供的取件码页 scheme |
| 菜鸟 | `cainiao://desktop/station_code` | 公开收集的身份码 scheme |
| 淘宝 | `taobao://m.taobao.com/tbopen/index.html?h5Url=https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html` | 公开收集的取件身份码 scheme |
| 京东 | `openapp.jdmobile://virtual?params=...` 跳订单 H5 | App scheme 已核实，取件码直达页未核实 |
| 抖音 | `snssdk1128://user/profile` | App scheme 已核实，订单直达页未核实，跳「我的」页 |

平台改版可能导致 scheme 失效；跳转失败会自动回退网页版。

## 打包 IPA

工程为 SwiftUI + SwiftData，iOS 17+，Bundle ID `com.chris.pickupcodes`。

推到 GitHub 后 Actions（`.github/workflows/build-ipa.yml`，macos-26，Xcode 26 / iOS 26 SDK）会自动免签名打包未签名 IPA，并发布到仓库 Release（tag `build-<run_number>`），同时上传 Artifact。

本地有 Mac 时也可直接用 Xcode 打开 `PickupCodes.xcodeproj` 运行。

## 签名安装

未签名 IPA 不能直接安装，用 AltStore / SideStore 以自己的 Apple ID 签名安装：

- 免费 Apple ID 签名 **7 天过期**，需定期续签（AltStore/SideStore 可自动续签，需同一 Wi-Fi 或开 VPN 刷新）。
- 有付费开发者账号可用自己的证书重签，有效期一年。

## 限制

- 取件码靠手动/短信粘贴收集，App 不登录各平台账号、不自动同步订单。
- 短信解析为正则最佳努力，格式太特殊的短信可能识别不到，可手动填写。
- 京东、抖音暂无公开的取件码直达 scheme，只能跳到订单/「我的」页手动找。
