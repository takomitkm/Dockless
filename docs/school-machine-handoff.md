# 校机交接说明（给 agent：以后直接照此跑容器）

> 本文件记录 **校机 WIN11-HV1** 上 Dockless 的实际落地路径、启动方式与已知边界。
> 所有路径都已在 2026-12-06 通过 `Get-Item` 实测存在；不是设计路径，是实际路径。
> 访问方式：从本机走 `ssh school-guest`（WSL/ProxyJump 别名见记忆 `school-machine-access-and-ssh-ps`）。

## 1. 路径清单（已实测）

| 作用 | 校机绝对路径 |
|---|---|
| 源码/工作副本（测试用，非 git 仓库） | `D:\yzd\dockless-test\Dockless` |
| 最终 GUI exe（已重建、验证过） | `D:\yzd\dockless-test\build-out-new\Dockless.exe` |
| 同一 exe 的回归副本 | `D:\yzd\dockless-test\Dockless\build-out\Dockless.exe` |
| 安装包（per-user，无 UAC） | `D:\yzd\dockless-test\Dockless\dist\Dockless_Setup.exe` |
| portable ZIP | `D:\yzd\dockless-test\Dockless\dist\Dockless_Portable.zip` |
| VM 启动脚本（源码树） | `D:\yzd\dockless-test\Dockless\app\resources\scripts\start_vm.bat` |
| 代理注入脚本 | `D:\yzd\dockless-test\Dockless\app\resources\scripts\configure_guest_proxy.bat` |
| 代理版一键启动 bat | `D:\yzd\dockless-test\run-proxy.bat` |
| 运行时数据根（VM 盘/日志/状态/SSH key） | `D:\yzd\dockless-test\dhrun` |
| VM 系统盘 | `D:\yzd\dockless-test\dhrun\data\disks\alpine.qcow2` |
| guest SSH 私钥 | `D:\yzd\dockless-test\dhrun\sshkeys_vm` |
| 代理状态日志 | `D:\yzd\dockless-test\dhrun\data\logs\proxy-sync.log` |
| 实测日志 | `D:\yzd\dockless-test\Dockless\tests\results\*.txt` |

## 2. 怎么启动/怎么用

### A. 只起 VM（推荐给 agent 跑容器）
```bat
cmd /c D:\yzd\dockless-test\run-proxy.bat
```
等就绪：
```bat
curl.exe -sS -m 3 http://127.0.0.1:2375/_ping
```
返回 `OK` 即可用。首次启动 TCG 启动约 15–30 秒。

### B. 起 GUI
```bat
set DOCKLESS_DATA_DIR=D:\yzd\dockless-test\dhrun
start "" "D:\yzd\dockless-test\build-out-new\Dockless.exe"
```
GUI 会自动连 `127.0.0.1:2375`。Images→Pull 拉镜像，Run 建容器。

### C. 进 guest 直接操作 Podman
```bat
ssh.exe -p 2222 -i D:\yzd\dockless-test\dhrun\sshkeys_vm -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL root@127.0.0.1 "podman images"
```
或用 Docker API：
```bat
curl.exe http://127.0.0.1:2375/v1.40/containers/json
```

### D. 代理注意
- `run-proxy.bat` 会启用 `DOCKLESS_PROXY_ENABLED=1`，宿主代理 `127.0.0.1:7890`（Mihomo）。
- guest 走 `http://10.0.2.2:7890`（QEMU user-net 网关），**没有 guestfwd**。
- 拉镜像前先确认宿主代理可用：
  `curl.exe -x http://127.0.0.1:7890 -o NUL -w "%{http_code}" https://registry-1.docker.io/v2/` → 401 为正常。
- 若 API pull 报 `i/o timeout`，**先查 `/etc/conf.d/podman-api` 是否带 CRLF**：
  2026-12-06 定案的真实缺陷是 `configure_guest_proxy.bat` 用 batch `echo`
  生成配置为 CRLF，写进 guest 后环境变量值尾部带 `\r`，Go 的代理 URL 解析
  判定无效并**静默回退直连** → `dial tcp <registry>:443: i/o timeout`。
  已修：推送时 guest 侧 `tr -d '\r'`。判据：
  `ssh ... "od -c /etc/conf.d/podman-api | head -2"` 不应出现 `\r`。
  若确认无 CRLF 且节点正常仍失败，再换 Mihomo 节点；guest 直连 Docker Hub
  实测不可用（`DIRECT_REGISTRY=000`），不要把拆代理当兜底。

## 3. 验收过的范围（别过度承诺）
- 代理链路 9 PASS：`tests/results/proxy-tests.txt`
- GUI Pull Docker Hub 6 PASS：`tests/results/gui-pull-dockerhub.txt`
- GUI 核心回归 13 PASS：`tests/results/gui-core-regression.txt`
- 早期完整 A–H 套件 38 PASS / 0 FAIL：`tests/results/school-20261204-120154.txt`
- 容器生命周期：stop/start/restart/delete；Published port 访问；动态 QMP hostfwd；UDP 流量均实测。

## 4. 已知坑（agent 必读）
1. **不要用 WMI/CIM `Invoke-CimMethod Create` 直接拼 `DOCKLESS_DATA_DIR`**：环境变量值尾部空格会让 `start_vm.bat` 拼出带空格的路径，QEMU 报 Exit code -1。用现成的 `run-proxy.bat`（cmd /c）即可。
2. `nginx-local` 镜像固化的 CMD 是 `mkdir -p /run/nginx`，一次性命令，容器创建后立即 exited；跑容器测试要显式给 `nginx -g 'daemon off;'`。
3. repo 里的 `app\resources\scripts\sshkeys_vm` 权限过松，SSH 会拒绝；**永远用 `D:\yzd\dockless-test\dhrun\sshkeys_vm`**。
4. 校机没有交互桌面：GUI 可启动、消息可投递，但 `TrackPopupMenu`/`GetForegroundWindow` 不可靠；GUI 自动化走 `WM_APP+100` 钩子（1005 = Pull）。
5. Docker API 无认证，只绑 `127.0.0.1:2375`；不要转发到外部。
6. 只有 Linux/amd64 容器；无 Windows 容器、无 ARM/binfmt、无 GPU/设备直通。
7. 默认 VM 2G RAM/16G qcow2，TCG 比硬件虚拟化慢。若机器有 Hyper-V + 嵌套
   虚拟化，`<Accel>auto</Accel>` 会自动优先 whpx、不可用时回退 tcg（QEMU
   `accel=whpx:tcg` 链），同一份安装在两类机器都能用。
8. **宿主机 D 盘空间不足会让 guest ext4 转只读**：2026-12-06 校机 D 盘仅剩
   ~4 GB 时出现 `I/O error, dev vda` → `Aborting journal` → `Remounting
   filesystem read-only`。此时 `/etc/conf.d/podman-api` 写不进去（保持 0 字节），
   任何"代理配置没生效/pull 超时"的排查都不可信。判据：
   `ssh ... "cat /proc/mounts | grep ' / '"`，看到 `ro` 或 `emergency_ro` 就要
   先释放宿主机磁盘空间/换盘，而不是改代理。当前 VM 的 `/etc/containers/containers.conf`
   里的代理 env 是只读之前写进去的，所以"进程无 proxy env 但仍能 pull"不代表直连可用。

## 5. 一句话给 agent
> 校机上用 `cmd /c D:\yzd\dockless-test\run-proxy.bat` 起 VM，看到 `curl http://127.0.0.1:2375/_ping` 返回 OK 后，用 `http://127.0.0.1:2375/v1.40/*` Docker API 或 `ssh -p 2222 -i D:\yzd\dockless-test\dhrun\sshkeys_vm root@127.0.0.1` 进 guest 用 `podman` 跑 Linux/amd64 容器；代理走 10.0.2.2:7890，容器不继承代理；细节和坑看本文件与 `tests/results/*.txt`。
