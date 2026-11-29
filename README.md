# 体脂秤

openScale 的 iOS 衍生版本：用 SwiftUI 重写的体脂秤记录应用，手动录入和蓝牙体脂秤自动称重都支持。

![iOS](https://img.shields.io/badge/iOS-17.0%2B-black) ![Swift](https://img.shields.io/badge/Swift-5-orange) ![License](https://img.shields.io/badge/license-GPL--3.0-blue)

技术栈：**SwiftUI · SwiftData · CoreBluetooth · Swift Charts · HealthKit**
当前版本：**1.8.6 (build 15)**

## 功能

| 模块 | 说明 |
|---|---|
| 用户 | 多用户档案（昵称、性别、生日、身高、目标体重、公制/英制），随时切换 |
| 记录 | 25 项身体指标，含体重、BMI、体脂、水分、肌肉、骨骼、蛋白质、内脏脂肪、基础代谢、腰/臀/胸围和腰高比/腰臀比；可编辑、删除 |
| 计算 | BMI 及中国标准分级（WS/T 428-2013）、Mifflin-St Jeor 基础代谢、身体年龄、去脂体重、腰高比/腰臀比、率↔量互换、目标进度 |
| 评价 | 每个指标按性别、年龄对照参考范围，标出偏低/正常/偏高/过高 |
| 图表 | 7/30/90/365 天/全部区间趋势图，按分类切换指标，目标线，区间统计 |
| 健康 | 写入 HealthKit：体重、体脂率、BMI、去脂体重、腰围、基础代谢，以及档案里的身高；保存记录时自动同步，权限可跳转健康 App 修改（HealthKit 没有臀围类型） |
| 数据 | JSON 备份（全部用户）与 CSV（按用户）导入导出，重复数据自动跳过 |
| 蓝牙 | 标准蓝牙体重秤（0x181D / 0x181B）、薄荷 B1 和香山 SENSSUN 私有协议；开发者模式可查看 GATT 树和原始字节 |
| 设备 | 设备管理：记住连过的秤，可重命名、删除，指定自动连接的默认设备 |
| 显示 | 指标显示开关，自选摘要页显示哪些指标 |
| 称重弹窗 | 踩上秤自动弹出卡片：实时体重进度环、自动连接测量保存、3 秒后自动关闭回到摘要页 |

## 环境要求

- iOS 17.0+ 真机 —— 蓝牙和 HealthKit 在模拟器上不可用
- Xcode 15+（iOS 17 SDK）
- Apple 开发者账号（HealthKit 能力需要；没有也能用，见下面的 Personal scheme）

## 快速开始

```bash
open OpenScale.xcodeproj
```

1. 选 target **OpenScale**，在 Signing & Capabilities 里选自己的 Team。
2. 选真机运行。首次需要在 iPhone 上打开「设置 → 隐私与安全性 → 开发者模式」。
3. 两个 scheme：
   - **OpenScale**：完整版，含 HealthKit。
   - **OpenScale-Personal**：不链接 HealthKit、不带权限，给拿不到 HealthKit 能力的账号用。

命令行编译（不签名）：

```bash
xcodebuild -project OpenScale.xcodeproj -scheme OpenScale \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

## 测试

```bash
cd OpenScaleCore && swift test
```

协议解析、单位换算、参考范围和备份格式都放在与 UI 无关的 `OpenScaleCore` 包里，86 个单元测试可在 macOS 上直接跑，不需要模拟器。

## 蓝牙秤支持

| 驱动 | 认领条件 | 能测什么 |
|---|---|---|
| 薄荷 B1 / AFU-BH-TZ-B1 | 广播名含 `AFU`，或私有服务 `0xFC50` | 体重、体脂率、体水分、骨骼肌率、骨量、蛋白质率、去脂体重、内脏脂肪；其余指标由这些值派生 |
| 香山 SENSSUN 体脂秤 | 广播名含 `SENSSUN`，或服务 `0xFFF0` / `0xFFB0` | 体重、体脂率、体水分率、肌肉率、骨量、基础代谢；其余指标由这些值派生 |
| 标准蓝牙 SIG 体重秤 | 服务 `0x181D` / `0x181B` | 体重、体成分（以秤上报的字段为准） |

- **薄荷 B1**：连接后自动握手，踩秤实时显示体重；体重稳定后发送用户资料启动阻抗测量，离秤后拉取记录并推算体成分。
- **香山 SENSSUN**：连接后同步日期时间，踩秤实时显示体重；体重稳定后发送用户资料，随后接收体脂、体水分、肌肉、骨量各帧，收齐后保存。
- 体成分依赖用户资料里的**身高、年龄、性别、目标体重**，请先在设置里填对。
- 想换自动连接的秤：设置 → 蓝牙秤 → 设备管理，把目标设备设为默认。
- 连不上或数据不对：设置 → 蓝牙秤 → 开发者模式，日志同时写到 `Documents/scale-log.txt`。

## 许可

衍生自 [oliexdev/openScale](https://github.com/oliexdev/openScale)，遵循 **GPL-3.0**。
