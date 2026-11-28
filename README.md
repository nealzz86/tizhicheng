# openScale iOS（MVP）

openScale 的 iOS 原生重写版本，使用 **SwiftUI + SwiftData + CoreBluetooth + HealthKit**。
上游 Android 项目：[oliexdev/openScale](https://github.com/oliexdev/openScale)（GPL-3.0）。

当前是第一版 **核心 MVP**：手动记录 + 图表 + 多用户 + HealthKit + 备份导入导出 + 标准蓝牙体重秤。

当前版本 **1.8.3 (build 12)**。装到 iPhone 的详细步骤见 [安装到iPhone.md](安装到iPhone.md)。

## 已实现

| 模块 | 内容 |
|---|---|
| 用户 | 多用户档案（昵称、性别、生日、身高、目标体重、公制/英制），随时切换 |
| 记录 | 手动录入 20 项身体指标（基本/脂肪/肌肉与骨骼/水分与蛋白质/其他）加腰/臀/胸围；编辑、删除 |
| 计算 | BMI 及中国标准分级（WS/T 428-2013）、Mifflin-St Jeor 基础代谢、身体年龄、去脂体重、率↔量互换（脂肪、皮下脂肪、肌肉、骨骼肌、水分、蛋白质）、目标进度 |
| 图表 | Swift Charts 趋势图（7/30/90/365 天/全部），按分类选择全部指标，目标线，区间统计 |
| 健康 | 写入 HealthKit：体重、体脂率、BMI、去脂体重、腰围；保存记录时可自动写入 |
| 数据 | JSON 备份（全部用户）导出/导入、CSV 导出/导入（按用户），重复数据自动跳过 |
| 蓝牙 | CoreBluetooth 扫描/连接；支持标准蓝牙体重秤协议（Weight Scale 0x181D / Body Composition 0x181B）和薄荷 B1 / AFU-BH-TZ-B1 私有协议；实时读数并可保存为记录；开发者模式可查看完整 GATT 树与原始数据、复制调试日志 |
| 称重弹窗 | 踩上秤自动弹出一张居中卡片：进度环实时体重、自动连接测量保存（真机实测踩上去到出结果 8 秒）、3 秒自动关闭并回到摘要页；摘要页秤图标 / 设置页也可手动打开 |

## 目录结构

```
openScale-ios/
├── OpenScale.xcodeproj
├── OpenScaleCore/                 # 纯 Swift 逻辑包（可独立测试）
│   ├── Sources/OpenScaleCore/
│   │   ├── Units.swift            # 单位与换算（kg/lb、cm/in）
│   │   ├── Measurement.swift      # 23 项指标、分类、样本、用户模型
│   │   ├── Metrics.swift          # BMI / BMR / 身体年龄 / 率↔量换算
│   │   ├── Backup.swift           # JSON 备份格式
│   │   ├── CSVCodec.swift         # RFC 4180 CSV 编解码
│   │   ├── ScaleAdvertisement.swift
│   │   ├── ScaleDriver.swift      # 驱动协议、读数、字节解析工具
│   │   └── Drivers/StandardWeightScaleDriver.swift
│   └── Tests/OpenScaleCoreTests/  # 59 个单元测试
└── OpenScale/                     # iOS App
    ├── OpenScaleApp.swift         # 入口 + Tab 根视图
    ├── Models/Models.swift        # SwiftData 模型
    ├── Services/                  # HealthKit、备份、蓝牙
    ├── Views/                     # 概览、记录、图表、设置、蓝牙扫描
    └── Assets.xcassets            # App 图标、主题色
```

设计上把「协议解析、单位换算、备份格式」放在与 UI 无关的 `OpenScaleCore` 包里，所以这些逻辑可以在 macOS 上直接跑测试，不需要模拟器。

## 打开与运行

```bash
open OpenScale.xcodeproj
```

1. 在 target **OpenScale → Signing & Capabilities** 里选择你的 Team。
   - 默认的 **`OpenScale`** scheme 就是完整版（含 HealthKit），已验证可用。
   - **`OpenScale-Personal`** 是备用方案：不链接 HealthKit、不带 HealthKit 权限，给拿不到 HealthKit 能力的账号用，其余功能相同。
2. 选择真机运行。iOS 17.0+。iPhone 需先打开「设置 → 隐私与安全性 → 开发者模式」。
3. 蓝牙和 HealthKit 都只能在真机上验证；模拟器不支持蓝牙。

详细步骤（含命令行安装、7 天续签）见 [安装到iPhone.md](安装到iPhone.md)。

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

覆盖：单位换算、BMI/BMR/身体年龄、率↔量换算与派生值填充、标准秤报文解析（kg/lb、时间戳、体成分、截断数据）、AFU-B1 私有协议（帧构造/解析/CRC、体脂与体成分公式、驱动匹配）、CSV 往返（含旧版中文表头）、备份往返与版本校验。

## 蓝牙秤支持情况

| 驱动 | 认领条件 | 能测什么 |
| --- | --- | --- |
| 薄荷 B1 / AFU-BH-TZ-B1 | 广播名含 `AFU` + 私有服务 `0xFC50` | 体重、体脂率、体水分、骨骼肌率、骨量、蛋白质率、去脂体重、内脏脂肪（由体重 + 阻抗推算）；肌肉、皮下脂肪、身体年龄、基础代谢等由这些值派生 |
| 标准蓝牙 SIG 体重秤 | 服务 `0x181D` / `0x181B` | 体重、体成分（以秤上报的字段为准） |

- **薄荷 B1**：连接后自动完成握手（对时 + 同步请求），空闲时先导出秤内历史记录，踩秤时实时显示体重；体重稳定后发送用户资料（年龄/性别/目标体重）启动阻抗测量，离秤后自动拉取本次记录并推算体成分，随后断开。目标体重取自用户资料里的「目标体重」。
- **标准协议**：连接后踩秤即可出数。
- 判断方法：设置 → 蓝牙秤 → 开启「开发者模式」，扫描并连接你的秤，踩一下，查看日志里的服务/特征 UUID 和原始字节。把日志发出来就能评估适配工作量。

### 薄荷 B1 协议要点

20 字节定长帧，双向同格式：`[0xAF][0x45][子命令][15 字节载荷][帧类型][CRC]`，`CRC = sum(raw[2...18]) & 0x1F`。

- 帧类型：`0x54` 存储记录、`0x51` 实时体重、`0x52` 阻抗结果、`0x5F` 控制帧（`0x12` ACK / `0x14` 报告分片 / `0x16` 对时）、`0x62` 同步请求、`0x61` 用户资料。
- 写入服务 `AF000000-9F2D-4C8A-8D6F-6A7B45F90000`，写入特征 `AF000002-…`。
- 体成分由 `体重 + 阻抗` 按 Android 版 `AfuB1Lib` 的公式推算（Float/Double 混合精度与 Kotlin 逐位一致，单测直接比对抓包样本）。

实现位置：协议与算法在 [`AfuB1Driver.swift`](OpenScaleCore/Sources/OpenScaleCore/Drivers/AfuB1Driver.swift)，会话状态机在 [`AfuB1Session.swift`](OpenScale/Services/AfuB1Session.swift)。

### 新增一个私有协议驱动

1. 在 `OpenScaleCore/Sources/OpenScaleCore/Drivers/` 新建 `XxxDriver.swift`，实现 `ScaleDriver`：
   - `support(for:)` 根据广播名/服务 UUID/厂商数据认领设备；
   - 把报文解析成 `ScaleReading`（可复用 `ByteReader`）。
2. 在 `ScaleDriverRegistry.default` 里注册（顺序即优先级）。
3. 如果是 GATT 连接型，在 `BluetoothScaleManager` 的 `didDiscoverCharacteristicsFor` 里补上订阅/写命令逻辑；广播型则参考 Android 版的 `BroadcastScaleAdapter`。
4. 在 `OpenScaleCoreTests` 加报文解析测试。

## 尚未实现（相对 Android 版）

- 其余 70+ 品牌驱动（Yunmai、小米、华为、Renpho、Picooc、QN 等）
- 自研的 BIA 阻抗估算（体成分取秤上报值，缺失项才按体重、身高、年龄派生）
- 测量提醒、目标通知、体重趋势预测
- 云同步 / WebDAV / Google Fit 等（HealthKit 已替代部分场景）
- 完整本地化（当前界面为中文）与平板专属布局

## 许可

衍生自 openScale，遵循 **GPL-3.0**。详见上游 [LICENSE](https://github.com/oliexdev/openScale/blob/master/LICENSE)。
