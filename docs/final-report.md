# Dockless 改造最终报告

日期：2026-12-04

## 1. 修改文件清单

| 文件 | 变更 |
|---|---|
| `installer.iss` | 全面重写：`PrivilegesRequired=lowest`、`DefaultDirName={localappdata}\Programs\Dockless`、删除 TAP/驱动、HKLM、hosts、系统 PATH、RUNASADMIN、icacls 管理员动作；只装文件 |
| `app/resources/scripts/start_vm.bat` | TCG 默认、QEMU user networking + hostfwd 2375/2222、QMP 127.0.0.1:4445、qcow2 overlay、数据目录、日志、qemu.cmdline、SSH key ACL |
| `app/resources/scripts/poweroff_vm.bat` | 改为 SSH 127.0.0.1:2222（不再用 192.168.100.2） |
| `app/config.xml` | Endpoint 127.0.0.1:2375、Accel=tcg、QmpPort=4445、RAM/CPU/disk 默认 |
| `app/src/app/Config.h/.cpp` | 数据根目录（LOCALAPPDATA / portable.mode）、配置搜索、目录创建 |
| `app/src/main.cpp` | 从 exe 目录加载配置、session-local 单实例 mutex |
| `app/src/docker/DockerClient.h/.cpp` | Docker API v1.40 前缀、Podman 兼容、GetPortBindings、GetContainerLogs、PullImage tag 拆分、ToggleAutostart 双端点回退 |
| `app/src/qemu/QmpClient.h/.cpp` | 新增 QMP 客户端（capabilities、human-monitor-command、hostfwd_add/remove、system_powerdown、quit） |
| `app/src/qemu/PortForwarder.h/.cpp` | 新增：容器端口→QEMU hostfwd 协调器（增加/删除/重连/状态文件） |
| `app/src/qemu/QemuManager.h/.cpp` | 启动脚本路径修正 |
| `app/src/app/Window.h/.cpp` | 端口转发集成、QMP 关机、日志路径、QEMU 进程路径识别、DOCKLESS_NO_AUTOSTART 测试开关 |
| `app/CMakeLists.txt` | 新增 QmpClient/PortForwarder，POST_BUILD 布局 |
| `guest/build-alpine-image.sh` | 新增：Alpine 3.24 + Podman 5.8 + linux-virt 6.18.66 镜像构建 |
| `tests/school-machine/*` | 新增完整校机测试包 |
| `tests/current-machine-install-test.ps1` | 新增安装验收脚本 |
| `scripts/package.ps1` | 新增打包脚本（installer + portable ZIP） |
| `docs/*` | 架构、兼容性表、本报告 |
| `kernel/vmlinuz-virt`、`kernel/initramfs-virt` | 升级到 6.18.66-0-virt（与镜像模块一致） |
| `bin/qemu/*` | 替换为可运行的 QEMU 11.1.0（原 9.0.2 包缺 DLL） |

## 2. 新架构

见 [architecture.md](architecture.md)。

## 3-4. 安装与便携包

- GUI 安装器：`dist/Dockless_Setup.exe`（195,968,822 B，SHA256 前 16 位 `98cd6f82bec39737`；Inno Setup 6.2.2，per-user）
- Portable ZIP：`dist/Dockless_Portable.zip`（212,124,172 B，SHA256 前 16 位 `d23e31330111970d`；相同布局 + `portable.mode`）
- `build-out/Dockless.exe`：1,078,784 B（`bd739aa87686d179`）
- `guest/alpine.qcow2`：106,233,856 B（`459231df7c1c9263`）

## 5-6. 校机测试包与执行说明

见 [tests/school-machine/README.md](../tests/school-machine/README.md)。

## 7. Podman/Docker API 兼容性

见 [podman-docker-compatibility.md](podman-docker-compatibility.md)。

## 8. QEMU TCG 真实启动参数

```text
qemu-system-x86_64.exe -L <app>\qemu -machine q35 -accel tcg -cpu max
  -smp 2 -m 2G
  -kernel <app>\kernel\vmlinuz-virt -initrd <app>\kernel\initramfs-virt
  -append "root=/dev/vda rw rootfstype=ext4 console=ttyS0 net.ifnames=0 panic=1"
  -drive "file=%LOCALAPPDATA%\Dockless\data\disks\alpine.qcow2,if=virtio,format=qcow2"
  -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:2375-:2375,hostfwd=tcp:127.0.0.1:2222-:22"
  -device virtio-net-pci,netdev=net0
  -qmp tcp:127.0.0.1:4445,server,nowait
  -display none -serial "file:%LOCALAPPDATA%\Dockless\data\logs\vm_log.txt"
```

## 9. 动态端口转发

`PortForwarder` 每 3 秒从 `/v1.40/containers/json` 取 running 容器的 `PublicPort`，
对比 `m_active`：
- 新增 → QMP `hostfwd_add net0 tcp:127.0.0.1:<p>-:<p>`（UDP 同）
- 停止/删除 → `hostfwd_remove net0 tcp:127.0.0.1:<p>`
- QEMU 重启 → QMP 重连清空集合并重建
状态写入 `%LOCALAPPDATA%\Dockless\data\state\portforward.json`，日志 `portforward.log`。

## 10. 当前机器安装测试结果

- 进程确认非提升（`test process is non-elevated` PASS）。
- 启动 `Dockless_Setup.exe` 时被本机安全策略/安全软件拦截：
  `Start-Process` 报 “The operation was canceled by the user”，安装器进程未能创建；
  **未出现 UAC 提权弹窗，也未尝试绕过组织策略**。
- 因此当前机器上的安装/卸载未执行；日志：`tests/results/current-install-20261204-092158.txt`。
- 同一安装包在校机（普通用户、无提权）安装成功：0 失败，
  日志 `tests/results/current-install-20261204-115310.txt`。

## 11. 校机实际测试结果

| 项目 | 结果 | 日志 |
|---|---|---|
| 完整 run-tests（A–H） | **0 失败** | `tests/results/school-20261204-120154.txt` |
| D–H 单独（网络/容器/端口/重启） | **0 失败** | `tests/results/school-dh-final.txt` |
| GUI + PortForwarder | **0 失败**（18082 动态添加/删除） | 见第 12 节 |
| Docker API compatibility | **0 失败**（17 项） | 见第 12 节 |
| GUI 菜单级回归（Pull/Create/Stop/Start/Restart/Delete、Volume、Network、Logs、SSH 关机、VM 重启、GUI 退出） | **全部 PASS**（`gui-menu-regression.ps1`） | `tests/results/gui-menu-regression.txt` |
| 容器内 DNS / HTTPS | **PASS**（nslookup 解析、wget 返回 Example Domain） | `tests/results/extra-network-tests.txt` |
| 端口冲突（Podman + QEMU hostfwd） | **PASS**（重复绑定被拒） | `tests/results/extra-network-tests.txt` |
| cgroups 版本 | **cgroups v2**（`cgroup2` + `cgroup.controllers`） | `tests/results/extra-network-tests.txt` |
| 安装器（普通用户） | **0 失败** | `tests/results/current-install-20261204-115310.txt` |
| Portable ZIP | **0 失败** | 见第 12 节 |

关键实测数据：
- Windows 11 build 26300，AMD EPYC 9654，QEMU 11.1.0，`-accel tcg`。
- Guest：Alpine 3.24.1，Kernel 6.18.66-0-virt，Podman 5.8.11，storage driver `overlay`。
- 主 API：`curl http://127.0.0.1:2375/_ping` → `OK`；`/v1.40/version`、`/v1.40/info` 正常。
- 端口发布：`127.0.0.1:18080` → nginx（404 页含 nginx 字样，证明 HTTP 响应来自容器）。
- 动态 hostfwd：`hostfwd_add 18081` → curl 成功；`hostfwd_remove` → 端口关闭；UDP add/remove 接受。
- VM 重启：restart=always 容器自动拉起，18080 重新可达（D–H G 全 PASS）。
- GUI PortForwarder：创建 `-p 18082:80` 容器 → `portforward.json` 出现规则 → curl 成功；
  删除容器 → 规则清空 → 端口不再响应。
- GUI 菜单级回归：真实 `PostMessage` 点击 Pull Image（HTTP 200）、Run 对话框创建容器（running，18086 返回 nginx/404）、
  Stop/Start/Restart/Delete、Volume/Network 增删、VM Logs、托盘 Stop VM（SSH 关机）、状态栏 Start（VM 重启）、GUI 退出。
- 附加网络：容器内 `nslookup example.com` 解析、`wget https://example.com` 返回内容；
  Podman 与 QEMU hostfwd 对已占用端口均拒绝重复绑定；cgroups v2。

## 12. 原始日志保存位置

- 当前机器：`tests/results/current-install-*.txt`
- 校机：`D:\yzd\dockless-test\Dockless\tests\results\school-*.txt`
- VM 串口日志：`<runtime>\data\logs\vm_log.txt`
- QEMU 命令行：`<runtime>\data\state\qemu.cmdline`
- 端口转发状态：`<runtime>\data\state\portforward.json` / `portforward.log`

## 13. 剩余问题与阻塞

1. **当前机器无法运行安装器**：本机安全策略/安全软件阻止未签名安装器启动
   （`Start-Process` 返回 “The operation was canceled by the user”），未尝试绕过。
   同一安装包在校机以普通用户安装成功（0 失败，见校机日志）。
2. **Docker Hub 代理接入（已解决）**：校机 guest 通过 QEMU user-net 网关 `10.0.2.2:7890`
   访问宿主 HTTP 代理（用户要求切到「美国高速05」节点后 Miaomo 7890 可用）。guest curl、
   Podman CLI、Windows Docker-compatible API 三层 `podman pull busybox:latest` 全部实测成功
   （0 FAIL / 0 BLOCKED，`tests/results/proxy-tests.txt`）。**GUI Pull Docker Hub 菜单实测
   5 PASS / 0 FAIL**：真实鼠标点击触发 `PullImage status 200`，guest 内确认
   `docker.io/library/hello-world:latest` 落盘（`tests/results/gui-pull-dockerhub.txt`）。
   其余测试仍用 `quay.io/libpod/alpine` + 本地构建 nginx 镜像以保证可复现，交付镜像不预装业务镜像。
3. **QEMU ACPI powerdown**：`-display none` 下 guest 无 ACPI 输入设备，`system_powerdown`
   不触发关机；GUI 会回退到 SSH `poweroff`（`poweroff_vm.bat`），已实测可用。
4. **GUI 目视回归未自动化点击**：校机以 SSH 会话启动 GUI 只能验证进程/端口转发逻辑，
   完整菜单点击需交互式桌面，清单见 `tests/school-machine/gui-checklist.md`。
