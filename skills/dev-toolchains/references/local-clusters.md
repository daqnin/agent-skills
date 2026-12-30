# 本地 Docker Desktop、共享 Zot 和 K3s/OKD

## 安装与使用顺序

1. 先查 `docker context show`、`docker version`、`docker compose version`、`docker buildx version`、`kubectl version --client`、`helm version --short`。确认 Docker context 指向本机后才盘点容器和卷。已装 CRC 时检查 `crc status`。只读检查遇到服务停止时记录状态。
2. 新机先按第 2、3 节确定持久数据根和资源预算。集群磁盘、数据库卷、kubeconfig 与可清理的 DEV_CACHE_ROOT 分开管理。Windows 先用 `wsl --status` 和 `wsl -l -v` 核对 WSL 2。缺失时按需执行 `wsl --install` 并完成重启，再按第 4 节配置网络和官方 Docker Desktop 安装程序。使用 Linux 容器，复用 Docker Desktop 自带的工具，缺少 kubectl 时才用 `scoop install main/kubectl`。Helm 使用 `scoop install main/helm` 并确认主版本为 4。
3. 仅需镜像仓库时执行第 6 节。K3s 使用第 7 节容器镜像，无需在宿主另装 K3s。OKD 选用匹配宿主系统、架构及虚拟化条件的 OpenShift Local 安装程序，先查 `crc version` 和 `crc config get preset`。首次安装按 5.3 设定受支持的 okd preset，执行 `crc setup` 后按 5.2 启动。已有 VM 不直接切换 preset。使用 `crc oc-env` 给出的当前终端命令加载 oc，核对 `oc whoami --show-server`、`oc get nodes`、`oc get co`，检查关键 Operator 是否可用。
4. macOS 使用 `brew install --cask docker-desktop`，首次打开后在设置中选择持久磁盘位置，按需 `brew install helm` 和 `brew install kubernetes-cli`。跳过 WSL、Hyper-V、盘符和 Windows 联接设置。按 `uname -m` 核实镜像和 CRC bundle 支持，未支持的组合跳过。第 2 节起的命令面向 Windows PowerShell，macOS 复用网络、卷、配额和验收规则，使用 POSIX 绝对路径、`curl` 和 `/dev/null`，先验证 Docker VM 的 cgroup 与挂载支持。

## Windows 验证环境

本文约束一套可跨机器复现的单机验证环境：Windows 上的 Docker Desktop 使用 WSL 2，Docker
中运行共享的 Zot Registry；按验证目标手动启动 `K3s` 或 `OKD/OpenShift Local（CRC）`，
两者共用 Zot，但同一时间只启动一个集群。该环境用于安装器、镜像缓存、Helm 和 Kubernetes
交付验证，不是生产集群方案。

本机若已经安装 OKD/CRC，它是现有环境的一部分，不因搭建 K3s 验证环境而卸载、重装或改写。
OKD 的镜像仓库也可以指向 Docker 中的 Zot，因此 Zot 是跨集群共享基础设施，不属于某一个
临时集群的清理范围。

Windows 用 $env:SystemDrive 识别系统盘。项目路径均相对目标仓库根，只有文件存在时才使用。独立使用时从所选发行版和可信交付清单核实版本、镜像和配置，保留已有镜像源。缺少项目专用 Chart 或覆盖值时跳过对应项目演练。示例版本仅供核对。

## 1. 必须满足的边界

- Docker Desktop 使用 WSL 2 后端，WSL 2 必须设置 `networkingMode=mirrored`。
- Docker Desktop 和共享 Zot 在两种验证模式中都可以保持运行；`K3s` 与 `OKD/CRC`
  必须互斥，启动一个前先停止并确认另一个已经停止。
- `K3s` 和 `OKD/CRC` 都按当前机器、当前启动模式的实际占用计算配额并给宿主留余量；
  不要求把未运行集群的最大配额也计入当前模式。
- 项目源码、安装产物、应用、Docker/WSL/CRC 虚拟磁盘、镜像、缓存和验证数据均放在容量足够的
  非系统盘。系统盘只保留必要的工具程序文件、少量配置和日志。
- 推荐使用角色标签、挂载路径和明确的实例标识识别资源，但不依赖固定容器名、网络名或卷名。
- Helm 演练需要的 Ingress、metrics-server 等组件可按任务保留或关闭；不要求固定精简某一组
  组件，只要求为实际启用的组件留足资源并记录差异。
- 开始、切换、验证和清理前确认当前连接的是 K3s 还是 OKD/CRC 的 kubeconfig，不覆盖已有
  OKD/CRC kubeconfig。

## 2. 每台机器维护自己的实例参数

以下变量由每台机器填写或由本机脚本计算。名称只要求唯一，文档后续流程用变量和角色标签识别
对象，不把某个名称写入跨机器契约：

```powershell
$RehearsalId = '<this machine and task unique id>'
$DataRoot = $env:DEV_CLUSTER_ROOT
if (!$DataRoot) { $DataRoot = [Environment]::GetEnvironmentVariable('DEV_CLUSTER_ROOT','User') }
if (!$DataRoot -and $env:DEV_ROOT) { $DataRoot = Join-Path $env:DEV_ROOT 'docker' }
if (!$DataRoot -or ![IO.Path]::IsPathFullyQualified($DataRoot)) { throw '请先核定集群数据根目录' }

$Distro = '<WSL distribution used by docker and kubectl>'
$RegistryNetwork = "$RehearsalId-net"
$RegistryAlias = 'registry'              # Docker network DNS alias used by K3s
$RegistryContainer = "$RehearsalId-registry"
$RegistryVolume = "$RehearsalId-registry-data"
$RegistryImage = '<image reference pinned from project source>'
$RegistryBindAddress = '127.0.0.1'       # or the explicit host address reachable by OKD
$RegistryPort = [int](Read-Host 'free Windows host port')

$K3sContainer = "$RehearsalId-k3s"
$K3sNodeName = '<existing cluster node name, or a new node name for a fresh volume>'
$K3sContainerdVolume = "$RehearsalId-k3s-containerd"
$K3sImage = '<K3s image reference pinned from project source>'
$K3sApiPort = [int](Read-Host 'free Windows loopback port reserved for K3s')
$K3sHttpPort = [int](Read-Host 'optional free loopback port for Ingress HTTP')
$K3sHttpsPort = [int](Read-Host 'optional free loopback port for Ingress HTTPS')

$DockerVmCpus = [int](Read-Host 'Docker Desktop VM CPU cap')
$DockerVmMemoryGiB = [int](Read-Host 'Docker Desktop VM memory cap')
$ZotCpus = [double](Read-Host 'registry CPU quota')
$ZotMemoryGiB = [int](Read-Host 'registry memory quota')
$ZotPids = [int](Read-Host 'registry PID quota')
$ZotNofile = [int](Read-Host 'registry open-file quota')
$K3sCpus = [double](Read-Host 'K3s CPU quota')
$K3sMemoryGiB = [int](Read-Host 'K3s memory quota')
$K3sPids = [int](Read-Host 'K3s PID quota')
$K3sNofile = [int](Read-Host 'K3s open-file quota')
$KubeSystemReservedCpu = $DockerVmCpus - $K3sCpus
$KubeSystemReservedMemoryGiB = $DockerVmMemoryGiB - $K3sMemoryGiB
$OkdCpus = [int](Read-Host 'OKD/CRC CPU quota')
$OkdMemoryMiB = [int](Read-Host 'OKD/CRC memory quota in MiB')
$OkdDiskGiB = [int](Read-Host 'OKD/CRC virtual disk quota in GiB')
$TimeZone = '<IANA timezone>'
$SmokeSourceImage = '<pinned test image reference>'
```

已有演练沿用原标签，先核对资源归属，创建与清理使用同一组标签。新环境示例如下。`dev.toolchains.rehearsal` 的值用于区分同一台机器上的不同演练，角色标签用于
按职责查找对象；已有对象没有这些标签时，以实际容器配置、挂载和路径核对，不因标签缺失
直接删除或重建共享资源：

| 对象 | 标签 |
| --- | --- |
| Zot 容器、数据卷 | `dev.toolchains.rehearsal=$RehearsalId`、`dev.toolchains.role=registry` |
| K3s 容器、containerd 卷 | `dev.toolchains.rehearsal=$RehearsalId`、`dev.toolchains.role=k3s` |

不要按名称直接删除容器、卷或网络。先按上述标签和挂载路径核对对象属于本次演练，再执行操作。

## 3. 数据盘、程序安装和虚拟磁盘

先查看所有固定磁盘及可用空间，选择一个容量足够且不是系统盘的数据盘。不要假设盘符在另一台
机器上保持不变，也不要仅看总容量而忽略已有数据和后续增长：

```powershell
Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" |
  Select-Object DeviceID, VolumeName,
    @{n='SizeGiB';e={[math]::Round($_.Size/1GB,1)}},
    @{n='FreeGiB';e={[math]::Round($_.FreeSpace/1GB,1)}}
```

把 `$DataRoot` 解析为绝对路径并确认其所在卷与系统盘不同。数据盘应同时容纳：

- 项目检出、准备缓存、交付包、临时产物和新增应用的安装目录；
- Docker Desktop 的虚拟磁盘及 WSL 分发磁盘；
- Zot 数据、K3s 服务端数据以及 Docker 命名卷中的 containerd 快照层；
- OKD/CRC 的 bundle、解包缓存、VM 磁盘和后续安装的应用镜像；
- 两种集群分别使用时的峰值数据量，以及足够的安全余量。

推荐由 `$DataRoot` 派生数据目录，不在命令中散落固定盘符：

```text
$DataRoot\projects\                         项目和交付产物
$DataRoot\docker-desktop\                   Docker Desktop 虚拟磁盘
$DataRoot\wsl\<distro>\                     WSL 分发虚拟磁盘
$DataRoot\registry\config.json              Zot 配置
$DataRoot\registry\data\                    仅在选用宿主绑定时保存 Zot 数据
$DataRoot\k3s\data\                         K3s /var/lib/rancher/k3s
$DataRoot\k3s\registries.yaml               K3s Registry 配置
$DataRoot\k3s\kubeconfig.yaml               仅用于本机访问 K3s 的派生 kubeconfig
$DataRoot\crc\downloads\                    OKD/CRC 安装程序与离线 bundle
$DataRoot\crc\cache\                        CRC 解包缓存
$DataRoot\crc\machines\                     CRC 主盘及机器配置
$DataRoot\crc\storage\                      额外的 OKD PVC 数据盘
```

实施要求：

1. 在 Docker Desktop 设置中把虚拟磁盘位置放到 `$DataRoot` 下的非系统盘目录；WSL 集成
   使用的分发也迁到同一大盘。已有分发使用 WSL 支持的迁移命令，迁移前关闭 Docker Desktop、
   CRC 和全部 WSL 分发，并确认目标路径不存在另一份磁盘。
2. K3s 的 `/var/lib/rancher/k3s` 可以绑定到 `$DataRoot\k3s\data`。containerd 快照层必须
   放在 Docker 命名卷中，由 Docker Desktop 的 Linux 文件系统承载，不能把
   `/var/lib/rancher/k3s/agent/containerd` 直接绑定到 Windows 目录。命名卷随 Docker
   Desktop 虚拟磁盘一起位于非系统盘。
3. Zot 只保存普通文件，可以把配置和数据目录放在 `$DataRoot\registry`，也可以使用 Docker
   卷；两种方式都必须由非系统盘承载。
4. OKD/CRC 默认把 bundle、缓存和机器磁盘放在用户目录。先把整套 CRC 用户数据目录迁到
   `$DataRoot\crc`，或使用安装器提供的等价迁移方式。若每个子目录都没有被占用，可整体
   移动用户目录；若后台 helper 持续占用小日志导致整个目录不能移动，可分别把 `cache`、
   `machines`、`bin`、`sockets` 等增长目录迁到大盘并在原位置建立目录联接，只让少量日志和
   配置留在系统盘。迁移后核对 `crc setup --check-only`、`crc status` 及实际
   `crc.vhdx` 路径，不能只移动 cache 而把虚机磁盘留在系统盘。
5. 安装器、Helm 发布和新增应用使用 `$DataRoot` 下的安装目录或集群内持久卷。不要接受默认
   下载、解压或安装到系统盘用户目录的路径。

已有机器先查 `docker inspect` 的 Mounts、Docker Desktop 磁盘位置、`crc config get bundle`、用户目录联接和 Hyper-V 的全部附加磁盘。临时下载目录中的 CRC 安装资源确认没有活动引用后迁到 crc/downloads，核对文件数和字节数。命名卷随 Docker 虚拟盘管理，不能把卷内目录当作宿主路径直接移动。已有绑定目录在集群根内即可复用。

迁移额外的 Hyper-V 数据盘前确认 VM 已关机、无活动快照链和文件占用。优先使用平台存储迁移。同卷原子移动时记录原文件 ID、ACL 和挂载路径，保留旧路径联接或更新 VM 挂载。用 Hyper-V 的 Get-VHD 或 Msvm_ImageManagementService.GetVirtualHardDiskSettingData 核验注册路径，失败则回退。磁盘可读与集群已启动分别验收，后者还需确认节点和原 PVC 数据。禁止手搬 Hyper-V 注册配置。

如果 Docker Desktop、WSL 分发或 OKD/CRC 已经在系统盘生成了虚拟磁盘，先停止相关服务，
确认源路径、目标路径和磁盘空间，再迁移并回读路径。迁移成功后清理旧位置，不保留重复的
备份副本；不要在目标位置覆盖已有磁盘。

## 4. WSL 2 网络与 Docker Desktop 基础配置

### 4.1 WSL 必须使用 mirrored 网络

在 `%USERPROFILE%\.wslconfig` 的 `[wsl2]` 段设置：

```ini
[wsl2]
networkingMode=mirrored
```

只合并该键，保留文件中已有的其他 WSL 设置。mirrored 模式让 Windows、WSL 和共享 Docker
Registry 使用一致的宿主网络与回环视图，避免依赖随启动变化的 NAT 网关地址。它不能替代
OKD/CRC 自身的网络连通性验证，也不能替代 Windows 防火墙规则。

修改后按以下顺序重载。若 OKD/CRC 或 K3s 本来未运行，先分别用 `crc status` 和
`docker ps -a` 确认并跳过对应停止命令，不能把停止命令报错当作“已停止”：

```powershell
crc stop
docker stop $K3sContainer
docker desktop stop
wsl --shutdown
docker desktop start
```

验证 WSL 网络的生效值和 Docker Desktop 连接：

```powershell
wsl -d $Distro -- wslinfo --networking-mode
wsl -d $Distro -- docker version
docker desktop status
```

第一条应为 `mirrored`；Docker 客户端和服务端版本应一致，服务端属于 Docker Desktop。若
WSL 分发内还安装了原生 Docker daemon，保留 Docker 客户端但停止、禁用并屏蔽其原生
`docker`、`containerd` 服务，避免连接到错误的 daemon。相关 unit 不存在时视为没有原生
daemon，不为此额外创建服务。

### 4.2 Docker Desktop

- Docker Desktop 使用 WSL 2 引擎、关闭开机自启，并按需开启默认 WSL 分发或实际使用分发
  的集成。
- Docker Desktop 的磁盘位置和使用的 WSL 分发位于非系统盘，设置完成后用引擎信息与
  磁盘实际位置核对。
- Docker Hub 镜像按当前环境的可信镜像清单排序，不长期复制某一时点的镜像站列表。修改后重启引擎并核对：

```powershell
docker info --format '{{json .RegistryConfig.Mirrors}}'
```

- GHCR 等镜像加速由 K3s 的 `registries.yaml` 按域名配置；不要把 Docker Hub 的
  `registry-mirrors` 当作 GHCR 规则。

## 5. 资源预算与集群互斥

### 5.1 统一预算规则

先读取宿主机真实 CPU、内存和磁盘余量，再由本机计算配额。不要复制其他机器的固定数值：

```powershell
Get-CimInstance Win32_ComputerSystem |
  Select-Object NumberOfLogicalProcessors, TotalPhysicalMemory
```

预算按“当前实际运行的集群”计算，不把已停止集群的最大配额相加：

1. 默认只启动 K3s 或 OKD/CRC 中的一个。Docker Desktop 和 Zot 是共享基础服务，可在两种
   模式下保持运行。
2. 先测量当前宿主可用 CPU、内存、磁盘和 Docker Desktop/WSL 实际占用，再决定配额。
   Windows、WSL 集成和 Docker Desktop 控制面必须保留余量；不要为了追求最大 Helm 并发把
   系统推到持续换页或失去响应。
3. Zot 应有与任务相称的 CPU、内存、PID 和文件句柄硬上限，不能无限增长。它作为共享
   Registry，在两种模式下都要计入预算；小规模本地演练不需要为了“看起来严格”预留过大值。
4. K3s 模式只计算 K3s 容器、其实际启用的系统组件和 Zot。K3s 容器的 `--cpus`、
   `--memory`、`--pids-limit` 必须由 Docker 实际执行。Kubelet 读取 Docker Desktop VM
   资源，`system-reserved` 按“VM 资源减去 K3s 容器和运行时余量”估算；允许有安全余量，
   不要求与容器上限机械相等。
5. OKD 模式先停止 K3s，Docker Desktop 中通常只剩 Zot 和基础引擎。根据当时实际可用内存
   给 CRC 设置 `cpus`、`memory` 和磁盘，不要求把 Docker Desktop VM 的显示最大值当作
   当前必然占用。若 OKD 启动后宿主持续换页或 Docker/Zot 不稳定，应降低 OKD 配额或关闭
   无关应用后再试；不要跳过必要的内存预检。若 Hyper-V 明确报告无法分配请求的 RAM，说明
   当时其他应用或缓存确实占用了宿主内存，应关闭无关应用、错峰启动或换更大机器，不能把
   CRC 配置压到工具允许的下限以下来规避。
6. 磁盘配额按两种模式实际使用量、缓存的保留范围和后续增长估算。Docker Desktop 虚拟磁盘、
   `$DataRoot` 上的 K3s/Zot 数据、OKD/CRC 磁盘和应用安装目录都必须保留增长余量。

资源值由宿主和 Helm 目标工作负载决定。高并发或完整产品栈演练可以在关闭无关应用后临时
提高当前活动集群的配额；验证结束后恢复保守值，不把临时峰值固化成所有机器的默认值。

### 5.2 切换规则

K3s 容器的重启策略必须为 `no`，每次手动启动，避免 Docker Desktop 启动时在 OKD 正在运行
的机器上自动拉起 K3s。OKD/CRC 也只手动启动。

从 OKD 切换到 K3s：

```powershell
crc stop
# 确认 CRC VM 和 OKD 均为 Stopped
# Docker Desktop 和共享 Zot 保持运行
docker start $K3sContainer
# 等待 K3s API、节点和系统工作负载就绪
```

从 K3s 切换到 OKD：

```powershell
docker stop $K3sContainer
# 确认 K3s 容器已退出
crc start
# 等待 OKD/CRC 集群和关键 Operator 就绪
```

不要用暂停代替停止，也不要让两个集群同时处于运行状态。

### 5.3 OKD/CRC 配额与共享 Registry 网络

OKD 的镜像仓库指向 Docker 中的 Zot 时，Docker Desktop 和 Zot 必须在 OKD 使用期间保持
运行。CRC 运行在 VM 中时，需要允许 VM 访问宿主上的 Zot 发布地址，并核对配置：

```powershell
crc config set preset okd
crc config set host-network-access true
crc config set cpus $OkdCpus
crc config set memory $OkdMemoryMiB
crc config set disk-size $OkdDiskGiB
crc config view
```

其中 `$OkdCpus`、`$OkdMemoryMiB`、`$OkdDiskGiB` 按 5.1 的资源预算计算并满足 CRC 自身
下限。`disk-size` 只决定 VM 虚拟磁盘；bundle、cache 和机器目录的实际宿主位置仍按第 3 节
放在非系统盘。若 OKD 不是由本机 CRC 提供，则使用该 OKD 自己的配额配置，但仍遵守
同一互斥和资源预留规则。

Zot 的发布地址按消费者决定：

- 只由 Windows 或 mirrored WSL 访问时，默认发布到 `127.0.0.1:$RegistryPort`。
- OKD 节点或 VM 无法访问宿主回环时，优先选择一个 OKD 实际可达的明确宿主地址作为
  `$RegistryBindAddress`。如果 CRC/OKD 会通过多个宿主接口访问 Zot，允许在本机受控演练
  中使用通配监听来兼容这些路径，但应确认 Windows 防火墙只允许本机、测试网段或 OKD VM
  所在网络访问对应端口，并把监听范围记录在本机配置中。
- OKD 使用节点可达且与证书匹配的宿主域名和端口，不能填通配监听地址。启动后从节点或 Pod 验证
  `/v2/`，启用认证时未登录可返回 401，使用授权凭据后应返回 200。再用测试 Pod 验证镜像拉取。

## 6. 共享 Zot

Zot 镜像和配置结构按当前项目锁定的 Zot 版本选择，不把镜像标签和 `distSpecVersion` 写死在
本文。镜像加速地址取当前环境的可信镜像源；未启用漏洞扫描或
同步时关闭对应扩展，启用同步时必须显式配置凭据和范围。

先盘点已有网络、卷和仓库，已有实例直接核对挂载和健康。首次创建时从可信的发行配置或 Chart 中取 image 和 config，按实际镜像核实配置目录。下例使用独立命名卷，数据实际位于 Docker 虚拟磁盘。仅向回环地址发布无认证的测试服务，跨 VM 使用前配置访问控制和 TLS，并同步修改验证 URL 与客户端信任。

```powershell
if ($RegistryBindAddress -ne '127.0.0.1') { throw '此示例仅适用于本机回环地址' }
New-Item -ItemType Directory -Force "$DataRoot\registry" | Out-Null
$configFile = Join-Path $DataRoot 'registry/config.json'
if (Test-Path -LiteralPath $configFile) { throw '已有配置，请核对后复用' }
$spec = Read-Host '输入与镜像版本匹配的 config.distSpecVersion'
if (!$spec) { throw '未指定 distSpecVersion' }
@{
  distSpecVersion = $spec
  storage = @{ rootDirectory = '/var/lib/registry' }
  http = @{ address = '0.0.0.0'; port = '5000' }
  log = @{ level = 'info' }
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $configFile -Encoding utf8NoBOM

docker network create `
  --label "dev.toolchains.rehearsal=$RehearsalId" `
  --label "dev.toolchains.role=registry" `
  $RegistryNetwork

docker volume create `
  --label "dev.toolchains.rehearsal=$RehearsalId" `
  --label "dev.toolchains.role=registry" `
  $RegistryVolume

docker run -d `
  --name $RegistryContainer `
  --hostname $RegistryAlias `
  --label "dev.toolchains.rehearsal=$RehearsalId" `
  --label "dev.toolchains.role=registry" `
  --network $RegistryNetwork `
  --network-alias $RegistryAlias `
  --restart unless-stopped `
  -p "${RegistryBindAddress}:${RegistryPort}:5000" `
  --cpus $ZotCpus `
  --memory "$($ZotMemoryGiB)g" `
  --memory-swap "$($ZotMemoryGiB)g" `
  --pids-limit $ZotPids `
  --ulimit "nofile=$($ZotNofile):$($ZotNofile)" `
  -v "$DataRoot\registry\config.json:/etc/zot/config.json:ro" `
  -v "${RegistryVolume}:/var/lib/registry" `
  $RegistryImage
```

本机健康检查：

```powershell
curl.exe -sS -o NUL -w "registry_v2_http=%{http_code}`n" `
  "http://${RegistryBindAddress}:${RegistryPort}/v2/"
curl.exe -sS "http://${RegistryBindAddress}:${RegistryPort}/v2/_catalog"
```

预期 HTTP 为 200。Zot 官方镜像通常是 distroless，不提供 shell 或包管理器，不要照搬依赖
`sh`、`wget` 或 `curl` 的容器内 healthcheck。

Zot 被 K3s 和 OKD 共用：

- K3s 在专用 Docker 网络内使用 `${RegistryAlias}:5000`，不依赖容器名称。
- OKD 使用从 OKD 节点或 VM 可达的宿主发布地址；如使用 CRC，启用
  `host-network-access` 后仍须按第 5.3 节实测 `/v2/`。
- 清理 K3s 或做镜像拉取演练时，不得停止 Zot、清空 `/var/lib/registry`、删除 Zot 卷或
  重新创建空 Registry。演练只使用独立测试仓库前缀，并只删除该测试仓库。

## 7. K3s 容器、kubeconfig 与 Helm

### 7.1 启动配置

本机 Docker Desktop 只保留一个 K3s 实例，已停止的也算。先执行下面的盘点，检查自定义镜像名、标签和容器名。已有实例时将第 2 节参数对齐到实际名称，按第 5 节启动原容器，直接进入 7.2。日常演练通过独立命名空间、Release 和 PVC 隔离，禁止为测试再启动一个 K3s。下方创建命令仅用于首次部署。

```powershell
docker ps -a --format '{{.Names}} {{.Image}} {{.Status}} {{.Labels}}'
docker network inspect $RegistryNetwork
# 已有实例时执行
docker inspect $K3sContainer --format '{{.Config.Hostname}} {{json .NetworkSettings.Networks}} {{json .Mounts}}'
```

K3s 镜像按当前项目验证范围锁定。启动前确认 OKD/CRC 已停止，并确认 Docker Desktop VM 与
宿主有足够容量。创建配置文件和数据目录后，以手动启动方式运行：

下面是“K3s 服务端数据绑定到宿主目录、containerd 单独使用命名卷”的一种布局；也可以把
整个 `/var/lib/rancher/k3s` 放进一个 Docker 命名卷，避免把 containerd 快照层直接绑到
Windows 目录。两种布局都可行，但必须保持 `$K3sNodeName` 与数据卷中的节点身份一致。复用
旧数据卷时保持旧节点 hostname；网络或节点身份发生变化时先核对第 4、6 节及已有绑定，保留原有卷和镜像仓库配置。重建和数据迁移单独安排，不作为演练步骤。

```powershell
New-Item -ItemType Directory -Force "$DataRoot\k3s\data" | Out-Null
if (!(Test-Path -LiteralPath "$DataRoot\k3s\registries.yaml" -PathType Leaf)) {
  throw '先按本节末尾的 mirrors 示例创建 registries.yaml，再启动 K3s'
}

docker volume create `
  --label "dev.toolchains.rehearsal=$RehearsalId" `
  --label "dev.toolchains.role=k3s" `
  $K3sContainerdVolume

docker run -d `
  --name $K3sContainer `
  --hostname $K3sNodeName `
  --label "dev.toolchains.rehearsal=$RehearsalId" `
  --label "dev.toolchains.role=k3s" `
  --network $RegistryNetwork `
  --restart=no `
  --privileged `
  --cgroupns=host `
  --cpus $K3sCpus `
  --memory "$($K3sMemoryGiB)g" `
  --memory-swap "$($K3sMemoryGiB)g" `
  --pids-limit $K3sPids `
  --ulimit "nofile=$($K3sNofile):$($K3sNofile)" `
  -e "TZ=$TimeZone" `
  -p "127.0.0.1:${K3sApiPort}:6443" `
  --tmpfs "/run:rw,exec,size=256m" `
  --tmpfs "/var/run:rw,exec,size=256m" `
  -v "/sys/fs/cgroup:/sys/fs/cgroup:rw" `
  -v "${K3sContainer}-logs:/var/log" `
  -v "${K3sContainer}-cni:/var/lib/cni" `
  -v "${K3sContainer}-kubelet:/var/lib/kubelet" `
  -v "$DataRoot\k3s\data:/var/lib/rancher/k3s" `
  -v "${K3sContainerdVolume}:/var/lib/rancher/k3s/agent/containerd" `
  -v "$DataRoot\k3s\registries.yaml:/etc/rancher/k3s/registries.yaml:ro" `
  $K3sImage server `
  --tls-san=127.0.0.1 `
  --tls-san=localhost `
  --kubelet-arg="system-reserved=cpu=$KubeSystemReservedCpu,memory=${KubeSystemReservedMemoryGiB}Gi" `
  --private-registry=/etc/rancher/k3s/registries.yaml `
  --write-kubeconfig=/var/lib/rancher/k3s/kubeconfig.yaml `
  --write-kubeconfig-mode=600
```

`$KubeSystemReservedCpu` 和 `$KubeSystemReservedMemoryGiB` 按 5.1 节估算并保留安全
余量，不能为负数，也不能让剩余调度容量显著超过 K3s 容器硬限制。保留 CoreDNS、
local-path-provisioner 和内置 Helm Controller；不要禁用 `helm-controller`。Traefik、
ServiceLB、metrics-server 可按 Helm 演练需要保留或禁用；需要验证 Ingress、HPA 或
metrics API 时，保留对应组件并给它们留足内存和 CPU。

K3s API 默认只发布到 `127.0.0.1`。验证 Ingress 时可按需增加本机回环的 HTTP/HTTPS
端口映射，例如：

```text
-p "127.0.0.1:${K3sHttpPort}:80" `
-p "127.0.0.1:${K3sHttpsPort}:443"
```

这些映射不是所有机器的必选约束；使用前确认端口空闲，并避免把测试 Ingress 暴露到局域网。

`registries.yaml` 至少为 K3s 内部的 `${RegistryAlias}:5000` 配置 HTTP endpoint，并按当前环境的可信镜像清单配置 Docker Hub、GHCR 等镜像加速。示例结构如下，域名和 endpoint 必须由
实际镜像源配置填充：

```yaml
mirrors:
  "<registry-alias>:5000":
    endpoint:
      - "http://<registry-alias>:5000"
```

K3s 镜像引用使用 `${RegistryAlias}:5000/<test-repository>:<fixed-tag>`。不要用容器名作为
跨机器不变的 DNS 名称。

### 7.2 kubeconfig 隔离

K3s 写入 `/var/lib/rancher/k3s/kubeconfig.yaml`。使用 Windows 目录绑定时它位于
`$DataRoot\k3s\data`；使用 Docker 命名卷时用 `docker cp` 导出到 `$DataRoot\k3s`。不要把它
复制到用户默认的 `%USERPROFILE%\.kube\config`，也不要覆盖已有 OKD/CRC 的 context。

生成只指向本机 K3s API 端口的派生文件，并像保护密钥一样限制文件权限：

```powershell
# 目录绑定时：
Copy-Item "$DataRoot\k3s\data\kubeconfig.yaml" `
  "$DataRoot\k3s\kubeconfig.yaml"

# 命名卷时：
# docker cp $K3sContainer:/var/lib/rancher/k3s/kubeconfig.yaml `
#   "$DataRoot\k3s\kubeconfig.yaml"

kubectl --kubeconfig "$DataRoot\k3s\kubeconfig.yaml" `
  config set-cluster default `
  --server="https://127.0.0.1:$K3sApiPort"
```

之后所有 K3s 命令显式设置 `--kubeconfig "$DataRoot\k3s\kubeconfig.yaml"`，或只在当前
PowerShell 会话临时设置 `$env:KUBECONFIG`。执行前核对 context 和 server；OKD/CRC 继续
使用自己的 kubeconfig。

### 7.3 启动后验证

先验证容器级资源、重启策略和挂载，再验证集群对象：

```powershell
docker inspect $K3sContainer `
  --format 'restart={{.HostConfig.RestartPolicy.Name}} cpus={{.HostConfig.NanoCpus}} memory={{.HostConfig.Memory}} pids={{.HostConfig.PidsLimit}}'
docker exec $K3sContainer sh -c `
  'df -hT /var/lib/rancher/k3s /var/lib/rancher/k3s/agent/containerd'

$kubeconfig = "$DataRoot\k3s\kubeconfig.yaml"
kubectl --kubeconfig $kubeconfig get nodes -o wide
kubectl --kubeconfig $kubeconfig get pods -A -o wide
kubectl --kubeconfig $kubeconfig get storageclass
kubectl --kubeconfig $kubeconfig get crd helmcharts.helm.cattle.io helmchartconfigs.helm.cattle.io
kubectl --kubeconfig $kubeconfig get --raw='/readyz?verbose'
```

预期节点 Ready，CoreDNS 和 local-path-provisioner 为 Running，HelmChart 与
HelmChartConfig CRD 存在。K3s 容器硬上限、containerd 命名卷所在文件系统和 Zot/K3s 数据
目录都应位于选定的非系统盘。启用了 Traefik、ServiceLB 或 metrics-server 时，再核对
对应 Pod 和 APIService；它们首次拉取镜像可能较慢，不应把仍在拉取而尚未就绪误判为配置
失败。

### 7.4 Zot 拉取与 Helm 验证

向 Zot 推送一个固定测试镜像，再从 K3s 通过 `${RegistryAlias}:5000` 拉取。测试仓库名带本次
`$RehearsalId`，完成后只删除该测试仓库，不清空共享 Zot：

```powershell
docker pull $SmokeSourceImage
docker tag $SmokeSourceImage `
  "${RegistryBindAddress}:${RegistryPort}/$RehearsalId-smoke:<fixed-tag>"
docker push "${RegistryBindAddress}:${RegistryPort}/$RehearsalId-smoke:<fixed-tag>"
```

在 K3s 中使用 `${RegistryAlias}:5000/$RehearsalId-smoke:<fixed-tag>` 创建工作负载，等待
Ready 并核对日志和 `imageID` 摘要；随后删除测试命名空间或工作负载。保留 Zot 和 OKD
所需的共享仓库。

K3s 内置 Helm Controller，通过 `helm.cattle.io/v1` 的 `HelmChart` 或
`HelmChartConfig` 安装。本机 Helm CLI 应兼容目标集群，项目有锁版时优先沿用。不要把某个 Helm 版本写死成跨机器的长期约定。安装 Chart 时使用
固定版本，验证 HelmChart Job 和 Release 状态。仅从自动部署目录删除 YAML 不会卸载已有
Release；需要卸载时显式删除对应的 `HelmChart`、等待卸载 Job 完成，再清理只属于该验证
环境的命名空间。

## 8. 清理与跨集群保护

清理 OKD 安装介质时先执行 `crc status`、`crc config get bundle`，核对启动脚本和离线恢复需求。以下仅列出候选文件。用户要求删除后逐个核实绝对路径、父目录和文件均无意外重定向，按完整文件名删除已确认不再依赖的介质。保留日志与运行数据。离线重建可能需要重新获取同版本 bundle。

```powershell
$downloads = Join-Path $DataRoot 'crc/downloads'
Get-ChildItem -LiteralPath $downloads -File -Recurse -Force |
  Where-Object { $_.Name -match '^crc.*\.(crcbundle|zip|msi)$' } |
  Select-Object FullName,Length,LinkType
```

完成后重新列出候选、回读 `crc status` 和原盘挂载。crc/cache 中解包的基础盘、machines 中主盘、storage 中 PVC 数据盘及旧路径联接都必须保留。仅清理安装包不要求启动或重建集群。

清理前先确认：

1. 当前对象带有本次 `$RehearsalId` 标签，或经实际名称、容器配置、挂载和路径核对确属本次
   演练；
2. 目标不包含 Zot、OKD/CRC 的 VM、kubeconfig、机器目录或其他共享数据；
3. 目标路径和卷不位于系统盘，需要保留的测试结果已导出到明确位置。

只清理本次 K3s 演练对象：

```powershell
docker ps -a --filter "label=dev.toolchains.rehearsal=$RehearsalId" `
  --filter "label=dev.toolchains.role=k3s"
docker volume ls --filter "label=dev.toolchains.rehearsal=$RehearsalId" `
  --filter "label=dev.toolchains.role=k3s"
```

核对命名卷、数据目录和绑定挂载后再停止/删除 K3s 容器及其独占资源。共享 Zot、Zot 卷、
Registry 网络以及 OKD/CRC 的配置和磁盘不在 K3s 清理范围内。需要停止 OKD/CRC 时先执行
`crc stop`，只有明确授权删除 VM 和其数据时才执行会改变机器数据的删除操作。

## 9. 已知边界

- 这是单节点本地验证环境；资源配额和互斥启动不构成生产容量、HA 或多节点验收。
- mirrored WSL 解决宿主和 WSL 的网络视图问题，不自动授予 OKD/CRC VM 或远程节点访问
  Windows 服务的权限；必须从实际消费者验证 Zot 可达性并配置最小防火墙范围。
- OKD/CRC 与 K3s 同时只运行一个。Docker Desktop 和共享 Zot 可在两种模式间保持运行，
  但 Docker Desktop VM 自身的 CPU、内存和磁盘仍占用宿主资源，必须计入 OKD 预算。
- 任何 WSL 网络模式、Docker Desktop 数据盘或 CRC 磁盘位置的变化都要先停止两个集群，确认
  迁移目标与现有数据的取舍；迁移成功后清理旧位置，不保留备份副本，再回读网络模式、资源
  上限和实际磁盘路径。
- 本文不规定容器名、卷名、网络名、盘符、用户名和固定版本。实际名称由每台机器生成并通过
  标签、挂载及实例标识核对。
