# 取件通 PickupCodes

集合各平台快递取件码的 iOS App，并可一键跳转各平台取件码页。个人自用。

## 功能

- **开屏动画**：冷启动时玻璃圆徽（包裹 + 二维码）弹性缩放淡入 + 「取件码」字样，约 1.2 秒平滑过渡到首页，点按可跳过；切后台回来不重播。
- **取件码列表**：待取/已取分组，显示取件码、驿站、快递公司、平台来源、添加时间；左滑标记已取，右滑删除。右上角只有一个圆形液态玻璃「…」按钮，添加取件码也收进菜单（不再外露加号），菜单整合全部操作：添加取件码、选择进入多选、全选/取消全选、批量标记已取、批量删除（带确认），非多选时还有全部标记已取 / 删除全部；菜单以液态玻璃形变展开、关闭时收回。
- **平台页入场动画**：每次点开「平台取件」Tab，五个平台图标都依次弹性错峰入场（缩放 + 上浮 + 淡入，由 Tab 选中状态驱动重播，尊重减弱动态效果）。
- **大字详情页**：取件码大字展示，方便在驿站出示；一键复制。
- **短信解析添加**：粘贴取件短信全文，自动识别取件码（如 `8-2-3456`、`取件码123456`、丰巢柜码）、驿站名、快递公司和平台（【抬头】优先判平台：菜鸟→淘宝/菜鸟、多多→拼多多、京东→京东、抖音→抖音，丰巢/兔喜等无平台归短信；多条短信整块复制时逐条分段解析（有抬头按抬头、无抬头按句首「您的」/句号分句/取件码标签切段），驿站/快递/平台各算各段、不串行，每条记录的「原始短信」也只保存自己那一段）；也可手动输入。
- **自动识别（剪贴板）**：复制取件短信后打开 App，自动识别并弹出卡片（显示取件码/驿站/平台），点「导入」即入库；剪贴板内容没变不重复读、已导入/已忽略的短信按指纹去重不重复弹，尽量减少系统粘贴弹窗。
- **自动识别（快捷指令）**：首次启动全屏配置引导（5 步一步一页图文 + 最后一页详细图片教程，可跳过，之后可在「自动识别」/「关于」页「配置教程」重开）；「自动识别」Tab 也有引导页。iOS 禁止 App 直接读短信收件箱，靠快捷指令自动化（信息包含「取件码」触发 → URL 编码 → 打开 `pickupcodes://import?text=...`）把短信送进 App 自动解析入库；也可分享短信到快捷指令导入。未做分享扩展：需 App Group + 第二个 target，免费 Apple ID / AltStore 重签易失效，URL scheme 更稳。
- **平台跳转**：拼多多 / 菜鸟 / 淘宝 / 京东 / 抖音以各平台 App 图标平铺（类似主屏幕图标排布，不用液态玻璃大卡片），点图标一键跳取件码页，没装 App 时打开网页版。
- **关于页**：独立「关于」Tab（info.circle），大圆角分组卡样式：取件通图标/名称/副标题、「源码」行跳转 GitHub 开源仓库（https://github.com/beibianyang886/pickup-codes）、检查更新（build 号与 Release 的 `build-N` 对应，打包时由 workflow 注入 run number；仓库为 Private，未登录时 GitHub API 检测不到最新版，会提示登录后到 Releases 页查看）、支持的系统与当前 iOS 版本、说明卡，意见反馈卡（Bug 反馈邮箱 beibianyang886@gmail.com 点击发邮件、QQ 3620633604 点击复制、感谢文案），底部 Version / Developed by Chris。
- **软件主题**：关于页「软件主题」可自定义强调色（默认中性蓝灰，点彩虹色盘用系统取色器选色，按钮/选中标签/图标/链接全局即时跟随并持久化，可恢复默认；深色模式下过暗颜色自动提亮）。
- **超时提醒 + 灵动岛**：待取件码添加满 24 小时本地推送提醒、满 48 小时再提醒一次（文案含取件码与驿站，标记已取/删除自动取消）；有待取件时启动 Live Activity，灵动岛（展开/紧凑/最小，展开态不显示等待时长、底部加内边距防裁切）与锁屏显示待取数量、最近取件码、已等待时长与超 24 小时状态，全部取完自动结束。关于页可开关（默认开，首次请求通知授权；灵动岛需 iOS 16.1+ 且系统设置允许「实时活动」）。
- **桌面小组件**：小/中尺寸显示待取数量与最近取件码（中尺寸最多 3 条），无待取时显示完成状态；背景与文字深浅自适应（深色模式深底浅字、浅色模式浅底深字，锁屏 Live Activity 同步适配）；数据经 App Group `group.com.chris.pickupcodes` 快照共享，主 App 启动、回前台与数据变化时都重写快照并刷新；关于页「桌面小组件数据」行可诊断快照是否同步（先查共享容器 URL 判断是否真拿到 App Group 权限，无权限时 suite 回读也会成功、只比数量会误报已同步）。Widget 与 Live Activity 共用 `PickupCodesWidget` extension（Bundle ID `com.chris.pickupcodes.widget`）。
- **搜索与筛选**：首页大标题与搜索框、分类 chips 同属顶部固定栏不随列表滚动（标题为页面内固定大标题一种形态，导航栏不显示标题，滚动时无大/小标题重叠鬼影、不压搜索框），固定栏与背景同色融合、无分割线无渐变遮罩，组头文字完整显示，搜索匹配码/驿站/快递/平台/备注；筛选 chips 按状态（全部/待取/已取）与平台过滤；已取件默认折叠为归档区，点组头展开，搜索/筛选时自动展开。
- **同驿站分组**：待取列表有驿站名按驿站分组，驿站为空按平台名分组（京东/抖音等），既无驿站又无平台统称「短信」放最后，不再出现「未标注」；首页固定栏与页面背景全页同色实底，空状态无色差断层。
- **备份导出/导入**：关于页导出全部取件码为 JSON（选保存位置），导入 JSON 合并去重（同 uuid 或同码+同站+同创建时间跳过），含全部字段与时间。
- **更新弹窗**：冷启动自动检查更新（开屏后），发现新版弹窗写明新版本号、更新内容（GitHub Release 正文，workflow 发布时写入本次 commit message）和当前版本，「去下载」跳 Releases 页、「稍后再说」关闭，同一版本只弹一次；关于页手动检查不受限、同样弹窗展示。仓库为 Private 时 API 返回 404，自动检查静默不打扰。

## 液态玻璃与精致交互（iOS 26）

- **液态玻璃**：iOS 26 上取件码卡片、详情大字码容器使用系统 Liquid Glass（`.glassEffect()` / `.buttonStyle(.glass/.glassProminent)`）；平台取件页五个按钮改用平台 App 图标平铺，不用玻璃效果；Tab 栏、工具栏、Sheet 由系统自动采用液态玻璃。配色统一为中性色系（浅色近白到浅灰蓝、深色深灰），卡片为中性玻璃，平台色只保留在小图标 / 标签点缀，取件码大字保持高对比可读。
- **精致交互**：玻璃按钮按压形变与高光跟随（`.interactive()`）、卡片出现/标记已取/列表增删的 spring 弹性动画、滑动操作全滑、复制成功与标记已取的触感反馈（`sensoryFeedback`）、Tab 切换动画与轻触感、详情页大字码入场弹性动画、平台按钮错峰入场、空状态玻璃圆徽插画式排版。
- **滚动顶部渐变**：取消顶部分割线，内容滚到导航栏下方渐变透明。iOS 26 用系统 `scrollEdgeEffectStyle(.soft)`；低版本用自定义顶部渐变遮罩 + 隐藏导航栏背景/分割线（`UINavigationBarAppearance` 去 shadow）。列表、平台跳转、详情页均已应用。
- **App 图标**：液态玻璃质感图标（渐变玻璃卡 + 包裹 + 二维码徽标），1024×1024 无透明通道，位于 `PickupCodes/Assets.xcassets/AppIcon.appiconset/`。
- **参考实现**：借鉴 conorluddy/LiquidGlassReference、muhittincamdali/LiquidGlassKit 的原生 glassEffect + Material 回退写法，未引入第三方依赖；iOS 26 顶边只用系统 scroll edge 渐变、不叠手动遮罩，避免发灰。
- **兼容（最低 iOS 16.0，按版本适配）**：主 App 与 Widget extension 部署目标均为 iOS 16.0。iOS 26 用真液态玻璃；17–25 用 `.ultraThinMaterial` 毛玻璃 + 系统 `sensoryFeedback` 触感 + symbolEffect 图标切换；16 为性能档（修复 iPhone 14 Pro Max / iOS 16 滑动掉帧）：卡片/背景/圆钮实色填充替代毛玻璃、去阴影/渐变/模糊光晕、动画改短 easeOut、开屏与平台页入场只淡入 + UIKit 触感回退 + 淡入淡出图标切换，17 与 26 效果不变。全版本性能审计：列表派生集合每帧只算一次、行内双层玻璃减为单层、背景光晕改径向渐变、落盘与剪贴板解析移后台、同步去重、去掉整 TabView 动画与按压离屏滤镜。灵动岛 Live Activity 需 iOS 16.1+（16.0 跳过，保留桌面小组件与 24/48 小时超时推送）；小组件背景 17+ 用 `containerBackground`、16 用渐变背景兜底。编译需 iOS 26 SDK（Xcode 26+），故 Actions runner 为 macos-26（macos-15 默认 Xcode 16.4 不含 iOS 26 SDK）。
- **数据层**：Codable JSON 文件存储（Application Support/PickupCodes/codes.json，原子写）+ ObservableObject Store，不再依赖 SwiftData。升级自旧 SwiftData 版时首次启动尝试只读迁移旧 `default.store`（SQLite 动态探测表/列）；迁移不到时从空列表开始，可用关于页备份 JSON 导入兜底——升级前建议先导出一份备份。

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

工程为 SwiftUI + Codable 文件存储，iOS 16+（灵动岛 16.1+），Bundle ID `com.chris.pickupcodes`。

推到 GitHub 后 Actions（`.github/workflows/build-ipa.yml`，macos-26，Xcode 26 / iOS 26 SDK）会自动免签名打包未签名 IPA，并发布到仓库 Release（tag `build-<run_number>`，标题「取件通 build-N」，正文写入本次 commit message 作为更新内容，build 号注入 `CURRENT_PROJECT_VERSION` 与 tag 对应），同时上传 Artifact。

本地有 Mac 时也可直接用 Xcode 打开 `PickupCodes.xcodeproj` 运行。

## 签名安装

未签名 IPA 不能直接安装，用自己的证书签名安装（Chris 有开发者证书）。注意小组件/灵动岛依赖 App Group：签名时主 App 与 Widget extension 都要保留 `group.com.chris.pickupcodes` 的 entitlements，且开发者账号需注册该 App Group 并给两个 App ID 开启 App Groups capability，否则小组件读不到数据（主 App 与提醒不受影响）。

- 免费 Apple ID 签名 7 天过期且 extension/App Group 易失效；开发者证书签名有效期一年。

## 限制

- 取件码靠复制短信自动识别、快捷指令自动化或手动添加收集，App 不登录各平台账号、不自动同步订单；iOS 不允许 App 直接读短信收件箱。
- 短信解析为正则最佳努力，格式太特殊的短信可能识别不到，可手动填写。
- 京东、抖音暂无公开的取件码直达 scheme，只能跳到订单/「我的」页手动找。
