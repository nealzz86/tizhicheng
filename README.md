# 体脂秤

openScale 的 iOS 衍生版本，使用 **SwiftUI + SwiftData + CoreBluetooth + HealthKit**。
上游 Android 项目：[oliexdev/openScale](https://github.com/oliexdev/openScale)（GPL-3.0）。

当前版本 **1.8.3 (build 12)**。装到 iPhone 的步骤见 [安装到iPhone.md](安装到iPhone.md)。

## 功能

| 模块 | 内容 |
|---|---|
| 用户 | 多用户档案（昵称、性别、生日、身高、目标体重、公制/英制），随时切换 |
| 记录 | 手动录入 20 项身体指标（基本/脂肪/肌肉与骨骼/水分与蛋白质/其他）加腰/臀/胸围；编辑、删除 |
| 计算 | BMI 及中国标准分级（WS/T 428-2013）、Mifflin-St Jeor 基础代谢、身体年龄、去脂体重、率↔量互换、目标进度 |
| 图表 | Swift Charts 趋势图（7/30/90/365 天/全部），按分类选择全部指标，目标线，区间统计 |
| 健康 | 写入 HealthKit：体重、体脂率、BMI、去脂体重、腰围；保存记录时可自动写入 |
| 数据 | JSON 备份（全部用户）导出/导入、CSV 导出/导入（按用户），重复数据自动跳过 |
| 蓝牙 | 支持标准蓝牙体重秤（Weight Scale 0x181D / Body Composition 0x181B）和薄荷 B1 / AFU-BH-TZ-B1 私有协议；实时读数并可保存为记录；开发者模式可查看 GATT 树与原始数据 |
| 称重弹窗 | 踩上秤自动弹出居中卡片：进度环实时体重、自动连接测量保存、3 秒自动关闭回到摘要页；摘要页秤图标 / 设置页也可手动打开 |

## 打开与运行

```bash
open OpenScale.xcodeproj
```

1. 在 target **OpenScale → Signing & Capabilities** 里选择你的 Team。
   - 默认的 **`OpenScale`** scheme 是完整版（含 HealthKit）。
   - **`OpenScale-Personal`** 是备用方案：不链接 HealthKit、不带 HealthKit 权限。
2. 选择真机运行。iOS 17.0+。iPhone 需先打开「设置 → 隐私与安全性 → 开发者模式」。
3. 蓝牙和 HealthKit 都只能在真机上验证；模拟器不支持蓝牙。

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

`OpenScaleCore` 是与 UI 无关的纯 Swift 包，协议解析、单位换算、备份格式都在里面，59 个单元测试可在 macOS 上直接跑。

## 蓝牙秤

| 驱动 | 认领条件 | 能测什么 |
| --- | --- | --- |
| 薄荷 B1 / AFU-BH-TZ-B1 | 广播名含 `AFU` + 私有服务 `0xFC50` | 体重、体脂率、体水分、骨骼肌率、骨量、蛋白质率、去脂体重、内脏脂肪（由体重 + 阻抗推算）；肌肉、皮下脂肪、身体年龄、基础代谢等由这些值派生 |
| 标准蓝牙 SIG 体重秤 | 服务 `0x181D` / `0x181B` | 体重、体成分（以秤上报的字段为准） |

- **薄荷 B1**：连接后自动握手，踩秤实时显示体重，体重稳定后发送用户资料启动阻抗测量，离秤后自动拉取记录并推算体成分。目标体重取自用户资料。
- **标准协议**：连接后踩秤即可出数。
- 体成分依赖用户资料里的**身高、年龄、性别、目标体重**，请先在设置里填对。
- 连不上或数据不对：设置 → 蓝牙秤 → 开发者模式，日志会写到 App 沙盒的 `Documents/scale-log.txt`。

## 许可

衍生自 openScale，遵循 **GPL-3.0**。详见上游 [LICENSE](https://github.com/oliexdev/openScale/blob/master/LICENSE)。
