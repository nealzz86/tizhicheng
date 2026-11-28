# 装到 iPhone（你的账号已验证可用）

版本：**1.8.3 (build 12)** · Bundle ID：`com.neal.tizhicheng` · 最低系统：iOS 17.0

## 现状

已经用你的 Apple ID（`nealzz@live.com`，团队「智锋 郑」）成功签名、安装并启动过了，**HealthKit 也能用**——描述文件里带着 `com.apple.developer.healthkit` 权限。

之前装不上是两个原因，都已修好：

1. **Personal 构建配置还挂着 HealthKit 的 entitlements 文件**，但编译时不链接 HealthKit，签名后权限声明和实际能力对不上，iOS 拒绝启动。
2. 描述文件本身没问题（设备 UDID 在里面、证书匹配、7 天有效）。

现在默认的 **`OpenScale`** scheme 就是完整版（含 HealthKit），直接跑就行。

---

## 在 Xcode 里装（日常就用这个）

1. 打开项目（已经在 Xcode 里了）：

```bash
open /Users/neal/Downloads/B1/openScale-ios/OpenScale.xcodeproj
```

2. 顶部 scheme 选 **OpenScale**，运行目标选 **neal phone**（iPhone 16 Pro）。
3. 按 **⌘R**。

如果手机上提示「不受信任的开发者」：

**设置 → 通用 → VPN 与设备管理 → Apple Development: nealzz@live.com → 信任**

（你的开发者模式已经打开了，这步不用再做。）

---

## 命令行装（不打开 Xcode）

```bash
cd /Users/neal/Downloads/B1/openScale-ios
xcodebuild -project OpenScale.xcodeproj -scheme OpenScale \
  -destination 'id=00008140-001A41E826E1801C' \
  -allowProvisioningUpdates build
```

装到手机：

```bash
xcrun devicectl device install app --device 00008140-001A41E826E1801C \
  ~/Library/Developer/Xcode/DerivedData/OpenScale-*/Build/Products/Debug-iphoneos/OpenScale.app
```

启动：

```bash
xcrun devicectl device process launch --device 00008140-001A41E826E1801C com.neal.tizhicheng
```

---

## 7 天到期

描述文件 **2026-12-05** 到期。到期后 App 打不开，重新 ⌘R 一次即可，**数据不丢**。

不要删 App 再装——删了会清空数据。想保险就隔几天导出一次 JSON 备份（设置 → 导出 JSON 备份）。

---

## 两个 scheme 的区别

| scheme | 配置 | HealthKit | 用在哪 |
|---|---|---|---|
| **OpenScale** | Debug | ✅ 有 | 日常装真机（默认，已验证可用） |
| OpenScale-Personal | Personal | ❌ 无 | 备用；如果你的账号哪天拿不到 HealthKit 权限时用 |

---

## 蓝牙秤怎么用

1. App 底部 **设置 → 蓝牙秤 → 扫描蓝牙秤**。
2. 第一次会弹蓝牙权限，选**允许**。
3. 踩一下秤唤醒它（秤不踩不广播）。列表里广播名带 `AFU` 的就是薄荷 B1。
4. 点它连接，然后再踩上去：
   - 体重实时显示；
   - 站稳后自动出体脂率、体水分、肌肉率、骨量、内脏脂肪；
   - 离秤后自动存一条记录并断开。
5. 体脂等数据用「体重 + 阻抗」按公式算，需要先在 App 里把**身高、年龄、性别、目标体重**填对（设置 → 当前用户）。

连不上或数据不对时，展开页面底部「调试日志」，点「复制日志」发我，里面每一帧收发都有记录。

> 前提：App 得在前台（或刚切回来）。iOS 不允许后台 App 一直扫蓝牙，切到后台再踩秤是收不到的。

---

## 常见问题

**Q：点 App 图标闪退 / 提示「不再可用」**
A：描述文件过期了，重新 ⌘R 或重新 install 一次。

**Q：报 "Failed to register bundle identifier"**
A：`com.neal.tizhicheng` 被占用，改成 `com.neal.tizhicheng.b1`。

**Q：Xcode 里看不到设备**
A：数据线插好、手机上点「信任此电脑」。设备名是 **neal phone**。

**Q：命令行 install 报 "invalid code signature"**
A：确认跑的是 `-allowProvisioningUpdates` 构建出来的那个 `.app`，且 bundle ID 是 `com.neal.tizhicheng`。之前这个错误就是 entitlements 里多带了 HealthKit 造成的，现已修复。

---

## dist/ 里的文件

| 文件 | 说明 |
|---|---|
| `OpenScale-1.8.3-signed.ipa` | 已用你的证书签好的包（**换手机不能用**，设备 UDID 已绑定） |

换手机装的话，必须在新手机上用 Xcode ⌘R 重新签一次。
