# 定位实验室 · 同一 Wi-Fi 验证版

Mac 负责调用 Xcode 的定位工具，手机负责地图选点。真机兼容性和跨应用效果仍需验证。请用自己的测试设备，恢复并确认实际位置前不要依赖它导航。

## 首次运行

1. 打开 HelloWorld.xcodeproj，选择 HelloWorld target，在 Signing & Capabilities 选择自己的 Team。如果标识冲突，将 Bundle Identifier 改为自己的唯一值。初次用数据线配对，信任 Mac，按提示开启开发者模式。选择 iPhone 并按 ⌘R。模拟器也能测试选点。
2. 每台真机都要安装并打开新版 App，保持解锁。停止旧服务后在 Mac 双击 [start.command](Mac/start.command)，或执行 `./Mac/start.command`。脚本尝试绑定所有 connected 真机。也可手动指定 `./Mac/start.command 设备编号A 设备编号B`。若修改过 Bundle Identifier，使用 `TRACK_BUNDLE_ID=你的标识 ./Mac/start.command`。
3. 核对终端每台手机均显示「已绑定」。手机与 Mac 连同一 Wi-Fi，点击电脑图标，填写 Mac IPv4，关闭「仅演练」，点击检查连接。若 en0 地址缺失或不符，查看 Mac 的 Wi-Fi TCP/IP 设置。
4. 选点后确认，观察终端打印的 UDID。先让 A 设置，确认 B 不变，再让 B 设置，确认 A 不变。最后在 A 清除并检查 B，随后在 B 清除。

## 真机测试与恢复
1. App 每次全新安装生成独立密钥。Mac 在启动时通过 Xcode 从各自 App 容器读取，按密钥匹配设备。不要复制或分享 TrackPairing.bin。新增设备或重装 App 后重启服务。读取失败的设备不会绑定。
2. 按[技术路线](Mac辅助虚拟定位技术路线.md)依次设置两个相距较远的位置，用两款独立地图核实当前定位。检查连接只验证辅助服务在线。Mac 终端若报命令不支持，请记录 Xcode、iOS 版本和错误。
3. **退出前恢复**。点击恢复真实定位，或在 Mac 服务终端输入 `clear` 并回车。断线时重新接上 USB 重试。也可以使用[调研文档](技术可行性调研.md)中的清除命令。退出服务不会自动清除。核实真实位置后按 Control-C。
4. 超时代表结果未知。检查本地网络权限、防火墙 UDP 48621、Wi-Fi 客户端隔离和两端系统时间。命令不自动重发。不要将端口映射到公网。

## 本地检查

- `./Mac/start.command --test` 检查密钥、参数和重复请求。
- `./Mac/start.command --loopback` 在 Mac 本机发送加密演练请求，运行前关闭其他辅助服务。

- `./Mac/start.command --demo` 启动独立演练服务，手机打开「仅演练」并填写终端显示的演练密钥。
