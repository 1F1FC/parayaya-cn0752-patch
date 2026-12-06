# Parayaya CN0.75.2 客户端补丁

《崩坏：因缘精灵》CN Windows 0.75.2 的实验性本地启动器和配对 DLL。补丁检查客户端指纹、将调度连接指向本地服务端，并在本地 UID 1337 登录成功后启用已登记的功能入口。

配套服务端：[parayaya-cn0752-server](https://github.com/1F1FC/parayaya-cn0752-server)。仓库不含游戏客户端。

可在 [Releases](https://github.com/1F1FC/parayaya-cn0752-patch/releases) 下载已编译的 Windows EXE/DLL 配对包，解压后按“使用”一节部署。自行构建方式如下。

## 构建

需要 Windows x64 和 **Zig 0.15.1**。首次构建需要联网获取 `build.zig.zon` 中锁定版本的 zigzag 依赖。

```powershell
zig build -Dcn0752-local=true -Dartifact-name=parayaya-cn0752-local-commands -Doptimize=ReleaseSafe
```

产物：

- `zig-out/bin/parayaya-cn0752-local-commands.exe`
- `zig-out/bin/parayaya-cn0752-local-commands.dll`

必须使用同次构建的配对文件。默认不加参数的构建对应上游旧版入口，CN0.75.2 应使用上述命令。

## 使用

1. 将上述 EXE 和 DLL 复制到 `NexusAnima.exe` 所在目录。
2. 按配套服务端仓库的说明启动调度与网关。
3. 使用服务端的 `启动本地测试.ps1 -ClientRoot 'D:\Games\NexusAnima Game'` 启动，脚本会同步本地资料设置；也可以手动将示例文件复制为游戏目录下的 `parayaya-cn0752-player.json`，然后从游戏目录运行补丁 EXE。

本地设置示例：

```json
{"uid": 1337, "nickname": "Local1337", "level": 60, "unlock_all_features": true}
```

更新 DLL 后请完全退出游戏，再通过补丁启动器启动。设置 `unlock_all_features` 为 `false` 并重启可关闭菜单解锁。诊断日志写入游戏目录的 `parayaya-cn0752-local.log`。

## 适用构建与范围

| 文件 | SHA-256 |
| --- | --- |
| `GameAssembly.dll` | `679006a9e576bb18d333de3d7fa651d8c03eb1ec357e4830010806b7fffcfe24` |
| `global-metadata.dat` | `e07d61887ecf75ff8ad069ae9c66b222b160ab228711d60a9c0064ea3bb23d8f` |

钩子地址、指令序列和类型布局绑定上述构建。功能条件策略只在成功识别本地账号后生效；菜单、活动与卡池入口开放仍需要服务端实现相应业务。

奖励、指引、精灵配置和探索技能的数据处理修复在配套服务端中。R 键短按使用及长按配置入口的最新修复仍待实机验证。

## 检查

```powershell
zig test src/local_features.zig
zig test src/pinned_prologue.zig
zig test src/local_unlock_wire.zig
```

## 来源

基于 [parayaya-patch](https://git.xeondev.com/parayaya-ns/parayaya-patch)，基线提交 `dc26f77401cc78a028abfe70c01bb89077bffe7b`。本快照保留上游文件，加入 CN0.75.2 指纹检测、本地路由、功能策略、协议标记处理与启动诊断修改，未携带原仓库 Git 历史。

所取上游快照未提供 LICENSE；本仓库保留来源信息，不替上游补充或变更授权声明。第三方 zigzag 的来源与内容校验值见 `build.zig.zon`。
