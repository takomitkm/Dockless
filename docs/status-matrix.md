# 交付状态矩阵（严格区分）

状态定义：**已实现** / **已构建** / **已静态检查** / **当前机器已实际验证** / **校机已实际验证** / **未执行** / **失败**

| # | 要求 | 状态 | 证据 |
|---|---|---|---|
| 1 | installer.iss 改 per-user（PrivilegesRequired=lowest、{localappdata}） | 已实现 + 校机已实际验证 | `installer.iss`；校机安装日志 `current-install-20261204-115310.txt`（0 失败） |
| 2 | 删除 TAP 安装/卸载调用 | 已实现 + 校机已实际验证 | 安装目录无 `driver\`；`verify-host-network.ps1` PASS |
| 3 | 删除 HKLM / 系统 PATH / hosts / RUNASADMIN | 已实现 + 校机已实际验证 | 安装前后 HKLM PATH、hosts hash、AppCompat 均未变（校机日志） |
| 4 | GUI 安装器可普通用户无 UAC 安装 | 校机已实际验证；当前机器失败（本地安全策略拦截，未绕过） | 校机 0 失败；本机 `current-install-20261204-092158.txt` |
| 5 | Portable ZIP | 已构建 + 校机已实际验证 | `dist/Dockless_Portable.zip`；portable smoke 0 失败 |
| 6 | 数据目录 `%LOCALAPPDATA%\Dockless\data\{vm,disks,logs,state}` | 已实现 + 校机已实际验证 | GUI 运行时创建 `runtime-*\data\...` |
| 7 | start_vm.bat 默认 `-accel tcg` | 已实现 + 校机已实际验证 | qemu.cmdline 含 `-accel tcg`，无 whpx |
| 8 | QEMU user-mode networking + hostfwd 2375/2222 | 已实现 + 校机已实际验证 | qemu.cmdline；`curl 127.0.0.1:2375/_ping` = OK |
| 9 | 不再出现 192.168.100.2 / TAP | 已实现 + 静态检查 | `grep` 无残留运行引用；host 断言 PASS |
| 10 | Alpine Guest + Podman（非 Docker） | 已构建 + 校机已实际验证 | `podman info` = 5.8.11 / overlay；kernel 6.18.66-0-virt |
| 11 | Podman API `podman system service --time=0 tcp:0.0.0.0:2375` | 已实现 + 校机已实际验证 | `_ping/OK`、`/v1.40/version`、`/v1.40/info` |
| 12 | Docker API compatibility（ping/version/info/list/inspect/create/start/stop/restart/delete/logs/images/volumes/networks/ports/restart policy） | 已实现 + 校机已实际验证（容器/镜像/卷/网络 API 见 `api-compat.ps1`） | `tests/results/school-*.txt` + api-compat 输出 |
| 13 | 动态端口转发 `hostfwd_add/remove` | 已实现 + 校机已实际验证 | D-H F2：18081 add→curl 200/404→remove→断 |
| 14 | 宿主端口仅绑 127.0.0.1 | 已实现 + 校机已实际验证 | qemu.cmdline hostfwd 全部 `127.0.0.1`；verify-host-network |
| 15 | 容器停止/删除后清理转发 | 已实现 + 校机已实际验证（GUI 测试） | GUI PortForwarder：18082 add→remove→端口关闭 |
| 16 | VM 重启后恢复转发 | 已实现 + 校机已实际验证（D-H G） | 重启后 restart=always 容器回来，18080 再次 nginx |
| 17 | TCP + UDP hostfwd | 已实现 + 校机已实际验证（QMP add/remove） | F2 UDP add/remove 均接受 |
| 18 | DockerClient 类名保留但连 Podman | 已实现 + 校机已实际验证（GUI 连接、列表） | GUI 窗口 Docker: Connected，portforward 使用容器列表 |
| 19 | GUI 菜单级回归（Pull/Create/Start/Stop/Restart/Delete、Volume、Network、Logs、SSH 关机、VM 重启、GUI 退出） | 校机已实际验证；原始日志为 **14 PASS / 0 FAIL**（此前“16”为误报，已修正，机器统计） | `tests/results/gui-menu-regression.txt` |
| 20 | 校机测试包 tests/school-machine/ | 已实现 | README/run-tests/guest-provision/verify/expected |
| 21 | QEMU 版本/启动参数/日志保存 | 已实现 + 校机已实际验证 | qemu.cmdline + vm_log + 本报告第 8 节 |
| 22 | 当前机器安装验收 | 失败（本地安全软件拦截安装器启动，未提权绕过） | `current-install-20261204-092158.txt` |
| 23 | 校机实际测试结果 | 校机已实际验证（完整套件 0 失败 + GUI 菜单 0 失败 + 附加网络 0 失败） | `tests/results/school-20261204-120154.txt`、`gui-menu-regression.txt`、`extra-network-tests.txt` |

> 附加补测（校机实测）：
> - 容器内 DNS：`podman run --rm busybox nslookup example.com` → A/AAAA 解析成功（10.0.2.3 DNS）。
> - 容器内 HTTPS：`podman run --rm busybox wget -qO- https://example.com` → 返回 Example Domain（TLS 证书校验未实现警告，HTTP 内容正确）。
> - 端口冲突（Podman）：第二个容器 `-p 18084:80` 被拒（`bind: address already in use`）。
> - 端口冲突（QEMU hostfwd）：已占用宿主端口 `hostfwd_add` 被拒（`Could not set up host forwarding rule`）。
> - cgroups 版本：`cgroup2 on /sys/fs/cgroup type cgroup2` + `cgroup.controllers` 存在 → **cgroups v2**。
> - GUI 菜单级回归：Pull Image（HTTP 200）、Create Container（running + 端口可达）、Stop/Start/Restart/Delete、Volume/Network 增删、VM Logs、SSH 关机、VM 重启、GUI 退出 —— 全部 PASS（`gui-menu-regression.txt`）。
>
> 说明：校机 Docker Hub 不可达（registry-1.docker.io 超时），测试用 `quay.io/libpod/alpine` 构建本地 `localhost/nginx-local` 代替 `nginx:alpine`；这不影响端口转发/容器生命周期结论。


## 本轮增量（代理 / 安全 / 测试可信度）

| 项目 | 状态 | 证据 |
|---|---|---|
| 代理转发（Guest → 10.0.2.2:7890 → QEMU user-mode 网关 → Windows 127.0.0.1:7890） | 已实现 + 校机全链路 PASS（guest CONNECT 200、registry 401）。原先的 guestfwd 10.0.2.100:17897 恒超时，且绑定到 10.0.2.2 会与 slirp 网关冲突导致 QEMU 退出（WSAEventSelect），已移除。 | `tests/results/proxy-tests.txt` |
| Podman API 服务代理环境 | 校机已实际验证（服务进程 `/proc/<pid>/environ` 含 HTTP_PROXY/HTTPS_PROXY/NO_PROXY；conf.d 与 containers.conf [engine] env 两处一致） | `tests/results/proxy-tests.txt` |
| 代理配置 CRLF 缺陷（已修复） | `configure_guest_proxy.bat` 原以 batch echo 生成 CRLF 配置，guest 内环境变量值尾带 `\r` → Go 代理 URL 解析失效并**静默回退直连** → `i/o timeout`。推送时改为 guest 侧 `tr -d '\r'`。修复后干净 VM（dhrun2）上 API pull 200、GUI pull 6 PASS。 | `tests/results/gui-pull-dockerhub-fresh-vm.txt` |
| Docker Hub 拉取 | **全链路 PASS**：guest curl、Podman CLI、Windows Docker-compatible API 均成功拉取 `busybox:latest`。宿主 Mihomo 7890 可用（切到「美国高速05」ST 节点后），7897 未监听（预期）。 | `tests/results/proxy-tests.txt` |
| GUI Pull Docker Hub（菜单实测） | **5 PASS / 0 FAIL**：真实鼠标点击 Images→Pull 输入→Pull 按钮触发 `PullImage status 200`，guest 内确认 `docker.io/library/hello-world:latest` 落盘。含断连会话下 `WM_APP+100 (1005)` handler 路径 | `tests/results/gui-pull-dockerhub.txt` |
| GUI 核心回归（最终 exe） | **13 PASS / 0 FAIL**：用重建后的 exe 在代理 VM 上实测 Stop/Start/Restart/Delete、Volume 增删、Network 增删 | `tests/results/gui-core-regression.txt` |
| 容器继承 guest 代理地址 | 已防止（`containers.conf [containers] http_proxy=false`）；仅 Podman 引擎/API 进程自身使用代理。 | `guest-provision.sh`, `configure_guest_proxy.bat` |
| SSH 凭据 | 已实现（仓库私钥/固定口令移除；per-install 密钥 + fw_cfg 注入；SSH 关机实测 PASS） | 代码 + `proxy-tests.txt` |
| QMP 健壮性 | 已实现（partial send、异步 event、id 匹配、timeout 断开；hostfwd 错误字符串） | `QmpClient.cpp` |
| UDP 真实流量 | 校机已实际验证（socat UDP echo 经 hostfwd 回环） | `tests/school-machine/udp-hostfwd-test.ps1` |
| 当前机器安装测试 | 已修复 BLOCKED 语义（installer 进程创建失败即跳过后续依赖检查，不再误报 GUI PASS） | `tests/current-machine-install-test.ps1` |
