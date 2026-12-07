<#
.SYNOPSIS
    从官方离线安装包构建 Windows 版 Chrome 免安装（绿色便携）包。

.DESCRIPTION
    下载官方 standalone 离线安装包，逐层解开四层嵌套压缩包，组装出可整体拷贝的
    免安装目录（含原生 EXE 启动器与说明文件），做 headless 冒烟测试，并可选打包 ZIP。

    包内文件名一律使用 ASCII：7-Zip 会把非 ASCII 条目名按本地 ANSI 代码页写入且不置
    UTF-8 标志位，换到其他语言系统解压会乱码。

.PARAMETER OutputDir
    免安装目录的输出位置。目录非空时需要 -Force。

.PARAMETER WorkDir
    下载与解包用的临时目录。默认在系统临时目录下新建。

.PARAMETER InstallerPath
    已有的 ChromeStandaloneSetup64.exe，指定后不再下载。

.PARAMETER InstallerUrl
    官方离线安装包直链。

.PARAMETER ExpectedVersion
    期望的版本号，解包结果不符时直接报错退出。

.PARAMETER MakeZip
    额外生成 <OutputDir>.zip。

.PARAMETER KeepWork
    保留解包中间产物（默认只保留下载下来的安装包）。

.EXAMPLE
    pwsh -File build-portable-chrome.ps1 -OutputDir .\out\ChromePortable -WorkDir .\work -MakeZip
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [string]$WorkDir,
    [string]$InstallerPath,
    [string]$InstallerUrl = 'https://dl.google.com/chrome/install/standalonesetup64.exe',
    [string]$ExpectedVersion,
    [switch]$MakeZip,
    [switch]$KeepWork,
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SevenZipPath {
    $cmd = Get-Command 7z -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, $env:USERPROFILE) |
        Where-Object { $_ }
    foreach ($root in $roots) {
        foreach ($relative in '7-Zip\7z.exe', 'Programs\7-Zip\7z.exe', 'scoop\shims\7z.exe') {
            $candidate = Join-Path $root $relative
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    throw '找不到 7z.exe，请先安装 7-Zip（例如 scoop install 7zip）。'
}

function Expand-NestedArchive {
    param(
        [Parameter(Mandatory = $true)][string]$SevenZip,
        [Parameter(Mandatory = $true)][string]$Archive,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    if (Test-Path -LiteralPath $Destination) { throw "解包目标已存在：$Destination" }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null

    $log = & $SevenZip x $Archive "-o$Destination" -y 2>&1
    $code = $LASTEXITCODE
    # 7z 退出码：0 正常，1 警告（外层两层的资源段必然如此），>=2 才是失败。
    if ($code -gt 1) {
        throw "7z 解包失败 (exit=$code)：$Archive`n$((@($log) | Select-Object -Last 15) -join "`n")"
    }
    return @($log)
}

function Find-FirstFile {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Filter
    )
    $file = Get-ChildItem -LiteralPath $Root -Recurse -File -Filter $Filter -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $file) { throw "在 $Root 下找不到 $Filter" }
    return $file.FullName
}

function Get-VersionBase {
    param([string]$Version)
    if (-not $Version) { return '' }
    $parts = $Version.Split('.')
    if ($parts.Count -ge 3) { return ($parts[0..2] -join '.') }
    return $Version
}

function Get-CSharpCompilerPath {
    $windowsDir = $env:WINDIR
    if (-not $windowsDir) { $windowsDir = $env:SystemRoot }
    if (-not $windowsDir) { throw '找不到 Windows 目录，无法定位 C# 编译器。' }

    $candidates = @(
        (Join-Path $windowsDir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
        (Join-Path $windowsDir 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    throw '找不到 .NET Framework 4.x 的 csc.exe，无法生成 EXE 启动器。'
}

function New-ChromeIcon {
    param(
        [Parameter(Mandatory = $true)][string]$ChromeExe,
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$SourceDir
    )

    $source = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

internal static class ChromeIconExtractor
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint PrivateExtractIcons(
        string file, int iconIndex, int cx, int cy,
        IntPtr[] icons, uint[] iconIds, uint count, uint flags);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr icon);

    private sealed class Frame
    {
        public int Size;
        public byte[] Png;
    }

    private static int Main(string[] args)
    {
        if (args.Length != 2)
        {
            Console.Error.WriteLine("Usage: ChromeIconExtractor.exe <chrome.exe> <output.ico>");
            return 2;
        }

        int[] sizes = { 16, 20, 24, 32, 40, 48, 64, 128, 256 };
        var frames = new List<Frame>();
        foreach (int size in sizes)
        {
            IntPtr[] handles = new IntPtr[1];
            uint[] ids = new uint[1];
            uint count = PrivateExtractIcons(args[0], 0, size, size, handles, ids, 1, 0);
            if (count == 0 || handles[0] == IntPtr.Zero) continue;

            try
            {
                using (Icon icon = Icon.FromHandle(handles[0]))
                using (Bitmap bitmap = new Bitmap(size, size, PixelFormat.Format32bppArgb))
                using (Graphics graphics = Graphics.FromImage(bitmap))
                using (MemoryStream png = new MemoryStream())
                {
                    graphics.Clear(Color.Transparent);
                    graphics.DrawIcon(icon, new Rectangle(0, 0, size, size));
                    bitmap.Save(png, ImageFormat.Png);
                    frames.Add(new Frame { Size = size, Png = png.ToArray() });
                }
            }
            finally
            {
                DestroyIcon(handles[0]);
            }
        }

        if (frames.Count == 0)
        {
            Console.Error.WriteLine("No icon frames were extracted from " + args[0]);
            return 3;
        }

        using (FileStream stream = File.Create(args[1]))
        using (BinaryWriter writer = new BinaryWriter(stream))
        {
            writer.Write((ushort)0);
            writer.Write((ushort)1);
            writer.Write((ushort)frames.Count);

            int offset = 6 + (16 * frames.Count);
            foreach (Frame frame in frames)
            {
                writer.Write((byte)(frame.Size >= 256 ? 0 : frame.Size));
                writer.Write((byte)(frame.Size >= 256 ? 0 : frame.Size));
                writer.Write((byte)0);
                writer.Write((byte)0);
                writer.Write((ushort)1);
                writer.Write((ushort)32);
                writer.Write((uint)frame.Png.Length);
                writer.Write((uint)offset);
                offset += frame.Png.Length;
            }
            foreach (Frame frame in frames) writer.Write(frame.Png);
        }

        Console.WriteLine(frames.Count);
        return 0;
    }
}
'@

    $sourcePath = Join-Path $SourceDir 'ChromeIconExtractor.cs'
    $extractorPath = Join-Path $SourceDir 'ChromeIconExtractor.exe'
    [System.IO.File]::WriteAllText($sourcePath, $source, [System.Text.Encoding]::ASCII)
    if (Test-Path -LiteralPath $extractorPath) {
        [System.IO.File]::Delete($extractorPath)
    }

    $compiler = Get-CSharpCompilerPath
    $compilerLog = & $compiler /nologo /target:exe /platform:anycpu `
        /reference:System.dll /reference:System.Drawing.dll `
        "/out:$extractorPath" $sourcePath 2>&1
    $compilerCode = $LASTEXITCODE
    if ($compilerCode -ne 0) {
        throw "Chrome 图标提取器编译失败 (exit=$compilerCode)：`n$((@($compilerLog) | Select-Object -Last 15) -join "`n")"
    }

    if (Test-Path -LiteralPath $Destination) {
        [System.IO.File]::Delete($Destination)
    }
    $extractLog = & $extractorPath $ChromeExe $Destination 2>&1
    $extractCode = $LASTEXITCODE
    if ($extractCode -ne 0 -or -not (Test-Path -LiteralPath $Destination)) {
        throw "Chrome 图标提取失败 (exit=$extractCode)：`n$((@($extractLog) | Select-Object -Last 15) -join "`n")"
    }

    $iconBytes = [System.IO.File]::ReadAllBytes($Destination)
    if ($iconBytes.Length -lt 6 -or
        [System.BitConverter]::ToUInt16($iconBytes, 2) -ne 1 -or
        [System.BitConverter]::ToUInt16($iconBytes, 4) -lt 1) {
        throw "生成的 Chrome 图标无效：$Destination"
    }
}

function New-PortableLauncher {
    param(
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$SourceDir,
        [Parameter(Mandatory = $true)][string]$IconPath
    )

    $source = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

internal static class Program
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

    [STAThread]
    private static int Main(string[] args)
    {
        string root = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string chromeBin = Path.Combine(root, "Chrome-bin");
        string chromeExe = Path.Combine(chromeBin, "chrome.exe");
        if (!File.Exists(chromeExe))
        {
            MessageBoxW(
                IntPtr.Zero,
                "Chrome-bin\\chrome.exe was not found. Keep the portable chrome.exe beside the Chrome-bin folder.",
                "Chrome Portable",
                0x10);
            return 2;
        }

        var commandLine = new StringBuilder();
        commandLine.Append("--user-data-dir=");
        commandLine.Append(Quote(Path.Combine(root, "UserData")));
        commandLine.Append(" --no-first-run --no-default-browser-check");
        foreach (string arg in args)
        {
            commandLine.Append(' ');
            commandLine.Append(Quote(arg));
        }

        try
        {
            var startInfo = new ProcessStartInfo(chromeExe, commandLine.ToString());
            startInfo.UseShellExecute = false;
            startInfo.WorkingDirectory = chromeBin;
            Process.Start(startInfo);
            return 0;
        }
        catch (Exception ex)
        {
            MessageBoxW(
                IntPtr.Zero,
                "Failed to start Chrome:\n" + ex.Message,
                "Chrome Portable",
                0x10);
            return 1;
        }
    }

    private static string Quote(string value)
    {
        if (String.IsNullOrEmpty(value)) return "\"\"";
        if (value.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return value;

        var result = new StringBuilder("\"");
        int backslashes = 0;
        foreach (char c in value)
        {
            if (c == '\\')
            {
                backslashes++;
                continue;
            }
            if (c == '"')
            {
                result.Append('\\', backslashes * 2 + 1);
                result.Append('"');
            }
            else
            {
                result.Append('\\', backslashes);
                result.Append(c);
            }
            backslashes = 0;
        }
        result.Append('\\', backslashes * 2);
        result.Append('"');
        return result.ToString();
    }
}
'@

    $sourcePath = Join-Path $SourceDir 'PortableLauncher.cs'
    [System.IO.File]::WriteAllText($sourcePath, $source, [System.Text.Encoding]::ASCII)
    if (Test-Path -LiteralPath $Destination) {
        [System.IO.File]::Delete($Destination)
    }

    $compiler = Get-CSharpCompilerPath
    $compilerLog = & $compiler /nologo /target:winexe /platform:anycpu `
        /reference:System.dll "/win32icon:$IconPath" "/out:$Destination" $sourcePath 2>&1
    $compilerCode = $LASTEXITCODE
    if ($compilerCode -ne 0) {
        throw "EXE 启动器编译失败 (exit=$compilerCode)：`n$((@($compilerLog) | Select-Object -Last 15) -join "`n")"
    }
    if (-not (Test-Path -LiteralPath $Destination)) {
        throw "EXE 启动器没有生成：$Destination"
    }
}

function Get-StableVersionInfo {
    $info = [ordered]@{ RolloutFull = $null; CfTStable = $null }
    try {
        $releases = (Invoke-RestMethod -TimeoutSec 60 -Uri `
                'https://versionhistory.googleapis.com/v1/chrome/platforms/win64/channels/stable/versions/all/releases?pageSize=50').releases
        $full = $releases |
            Where-Object { $_.fraction -ge 1 } |
            Sort-Object { [datetime]$_.serving.startTime } -Descending |
            Select-Object -First 1
        if ($full) { $info.RolloutFull = $full.version }
    }
    catch { Write-Warning "查询稳定通道灰度失败：$($_.Exception.Message)" }

    try {
        $cft = Invoke-RestMethod -TimeoutSec 60 -Uri `
            'https://googlechromelabs.github.io/chrome-for-testing/last-known-good-versions.json'
        $info.CfTStable = $cft.channels.Stable.version
    }
    catch { Write-Warning "查询 Chrome for Testing 失败：$($_.Exception.Message)" }

    return [pscustomobject]$info
}

function Remove-DirectoryInside {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Boundary
    )
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $root = (Resolve-Path -LiteralPath $Boundary).Path
    if (-not $resolved.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "拒绝删除边界外的目录：$resolved"
    }
    [System.IO.Directory]::Delete($resolved, $true)
}

function Stop-ChromeUnder {
    param([Parameter(Mandatory = $true)][string]$Path)
    $mine = @(Get-Process chrome -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($Path, [System.StringComparison]::OrdinalIgnoreCase) })
    foreach ($process in $mine) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    if ($mine.Count -gt 0) { Start-Sleep -Seconds 3 }
    return $mine.Count
}

$sevenZip = Get-SevenZipPath

$OutputDir = [System.IO.Path]::GetFullPath($OutputDir)
if (-not $WorkDir) {
    $WorkDir = Join-Path ([System.IO.Path]::GetTempPath()) `
        ('build-portable-chrome-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
}
$WorkDir = [System.IO.Path]::GetFullPath($WorkDir)

if ((Test-Path -LiteralPath $OutputDir) -and
    (Get-ChildItem -LiteralPath $OutputDir -Force -ErrorAction SilentlyContinue)) {
    if (-not $Force) { throw "输出目录非空：$OutputDir（确认覆盖请加 -Force）" }
}
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

Write-Host '==> 1/6 获取官方离线安装包'
if ($InstallerPath) {
    $installer = (Resolve-Path -LiteralPath $InstallerPath).Path
}
else {
    $installer = Join-Path $WorkDir 'ChromeStandaloneSetup64.exe'
    if (-not (Test-Path -LiteralPath $installer)) {
        Write-Host "    下载 $InstallerUrl"
        & curl.exe -L -sS --fail --retry 3 --max-time 1800 -o $installer $InstallerUrl
        if ($LASTEXITCODE -ne 0) { throw "下载失败：$InstallerUrl" }
    }
}
Write-Host ('    安装包 {0:N1} MB' -f ((Get-Item -LiteralPath $installer).Length / 1MB))

Write-Host '==> 2/6 四层解包'
$layer1 = Join-Path $WorkDir 'layer1'
$layer2 = Join-Path $WorkDir 'layer2'
$layer3 = Join-Path $WorkDir 'layer3'
$layer4 = Join-Path $WorkDir 'layer4'
$null = Expand-NestedArchive -SevenZip $sevenZip -Archive $installer -Destination $layer1
$updater = Find-FirstFile -Root $layer1 -Filter 'updater.7z'
$null = Expand-NestedArchive -SevenZip $sevenZip -Archive $updater -Destination $layer2
$installerExe = Find-FirstFile -Root $layer2 -Filter '*_chrome_installer.exe'
$manifestFile = Find-FirstFile -Root $layer2 -Filter 'OfflineManifest.gup'
$null = Expand-NestedArchive -SevenZip $sevenZip -Archive $installerExe -Destination $layer3
$chromeArchive = Find-FirstFile -Root $layer3 -Filter 'chrome.7z'
$null = Expand-NestedArchive -SevenZip $sevenZip -Archive $chromeArchive -Destination $layer4

$chromeBin = Join-Path $layer4 'Chrome-bin'
$sourceExe = Join-Path $chromeBin 'chrome.exe'
if (-not (Test-Path -LiteralPath $sourceExe)) { throw "解包结果里没有 Chrome-bin\chrome.exe：$layer4" }

$version = (Get-Item -LiteralPath $sourceExe).VersionInfo.ProductVersion
$manifestVersion = $null
try {
    $manifestVersion = ([xml](Get-Content -LiteralPath $manifestFile -Raw)).response.app.updatecheck.manifest.version
}
catch { Write-Warning "读取 OfflineManifest.gup 失败：$($_.Exception.Message)" }

$versionInfo = Get-StableVersionInfo
Write-Host "    安装包内版本 : $version"
if ($manifestVersion) { Write-Host "    官方清单版本 : $manifestVersion" }
Write-Host "    全量灰度版本 : $($versionInfo.RolloutFull)"
Write-Host "    CfT Stable   : $($versionInfo.CfTStable)"

if ($ExpectedVersion -and $version -ne $ExpectedVersion) {
    throw "版本不符：期望 $ExpectedVersion，安装包内是 $version"
}
if ($versionInfo.RolloutFull -and (Get-VersionBase $version) -ne (Get-VersionBase $versionInfo.RolloutFull)) {
    Write-Warning "安装包 ($version) 与全量灰度版本 ($($versionInfo.RolloutFull)) 的主版本不同，官方直链可能尚未更新。"
}

Write-Host '==> 3/6 组装免安装目录'
$baseline = [ordered]@{}
Get-ChildItem -LiteralPath $chromeBin -Recurse -File | ForEach-Object {
    $baseline[$_.FullName.Substring($chromeBin.Length).TrimStart('\')] = $_.Length
}

$destinationBin = Join-Path $OutputDir 'Chrome-bin'
robocopy $chromeBin $destinationBin /E /NFL /NDL /NJH /NJS /NP /R:2 /W:2 | Out-Null
if ($LASTEXITCODE -gt 7) { throw "复制 Chrome-bin 失败 (robocopy exit=$LASTEXITCODE)" }

foreach ($legacyLauncher in 'Start-Chrome.exe', 'Start-Chrome.cmd', 'Start-Chrome.bat') {
    $legacyPath = Join-Path $OutputDir $legacyLauncher
    if (Test-Path -LiteralPath $legacyPath) {
        [System.IO.File]::Delete($legacyPath)
    }
}

$launcherPath = Join-Path $OutputDir 'chrome.exe'
$chromeIcon = Join-Path $WorkDir 'chrome.ico'
New-ChromeIcon -ChromeExe $sourceExe -Destination $chromeIcon -SourceDir $WorkDir
New-PortableLauncher -Destination $launcherPath -SourceDir $WorkDir -IconPath $chromeIcon

$exeHash = (Get-FileHash -LiteralPath $sourceExe -Algorithm SHA256).Hash
$launcherHash = (Get-FileHash -LiteralPath $launcherPath -Algorithm SHA256).Hash
$installerHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash
$binFiles = Get-ChildItem -LiteralPath $chromeBin -Recurse -File
$fileCount = $binFiles.Count
$totalMb = [math]::Round((($binFiles | Measure-Object -Sum Length).Sum / 1MB), 1)

$readme = @"
Google Chrome 离线免安装版（64 位）
=====================================

版本：$version
架构：Windows x64（64 位系统）
大小：约 $totalMb MB / $fileCount 个程序文件
制作日期：$(Get-Date -Format 'yyyy-MM-dd')

说明：包内文件名使用英文，是为了避免在不同语言版本的 Windows 上解压时出现中文乱码。
下面用中文说明用法。


一、目录结构
------------

$(Split-Path -Leaf $OutputDir)\
├─ chrome.exe             便携启动入口（已嵌入 Chrome 图标，无命令行窗口）
├─ Chrome-bin\            浏览器本体（不要改名、不要拆散）
│  ├─ chrome.exe          主程序
│  ├─ chrome_proxy.exe
│  └─ $version\      该版本的程序文件与资源
└─ README.txt             本文件

首次运行后会自动生成 UserData\ 目录，存放书签、密码、扩展、缓存等个人数据。


二、使用方法
------------

1. 把整个文件夹解压/复制到任意位置（U 盘、D 盘、桌面都可以）。
2. 双击根目录的「chrome.exe」直接启动，不需要经过命令提示符。

根目录 chrome.exe 会自动带上这些启动参数：
  --user-data-dir=".\UserData"   个人数据保存在本文件夹内，真正做到免安装、可整体拷贝
  --no-first-run                 跳过首次运行向导
  --no-default-browser-check     不弹出「设为默认浏览器」的提示

也可以把网址或参数直接传给根目录 chrome.exe；启动器会原样转发给 Chrome。

直接双击 Chrome-bin\chrome.exe 也能用，但数据会存到系统默认位置，就不是便携版了。
因此日常启动请始终使用根目录的 chrome.exe。


三、关于便携性与更新
--------------------

· 本版本由官方离线安装包解包而来，不含 Google 更新服务（GoogleUpdate），因此不会自动
  升级，也不会在系统里注册安装信息，属于纯绿色版本。
· 整个文件夹可以直接拷到另一台电脑使用，个人数据一并带走。
· 想升级到更高版本时，用同样的解包流程重新解一次，把新的 Chrome-bin 覆盖过来即可；
  UserData\ 不要动，书签和密码都会完整保留。


四、校验值（SHA256）
--------------------

来源安装包 ChromeStandaloneSetup64.exe：
  $installerHash

Chrome-bin\chrome.exe：
  $exeHash

根目录 chrome.exe（便携启动器）：
  $launcherHash

Chrome-bin\chrome.exe 的程序属性显示：Google Chrome / $version / Google LLC


五、制作方法与来源
------------------

官方离线安装包直链：
  $InstallerUrl
（网页入口：https://www.google.cn/chrome?standalone=1&platform=win64）

解包步骤：
  1. 7z x ChromeStandaloneSetup64.exe   → updater.7z
  2. 7z x updater.7z                    → <版本号>_chrome_installer.exe
  3. 7z x <版本号>_chrome_installer.exe  → chrome.7z
  4. 7z x chrome.7z                     → Chrome-bin\

第 1、3 步会提示「警告 / 解压错误」，属于正常现象，文件其实已经解出来了。
"@
[System.IO.File]::WriteAllText(
    (Join-Path $OutputDir 'README.txt'),
    $readme,
    (New-Object System.Text.UTF8Encoding($true)))

Write-Host '==> 4/6 冒烟测试（headless 渲染）'
$smokeProfile = Join-Path $WorkDir 'smoke-profile'
$smokeOut = Join-Path $WorkDir 'smoke-stdout.txt'
$smokeErr = Join-Path $WorkDir 'smoke-stderr.txt'
New-Item -ItemType Directory -Path $smokeProfile -Force | Out-Null
$smoke = Start-Process -FilePath (Join-Path $destinationBin 'chrome.exe') -Wait -NoNewWindow -PassThru `
    -RedirectStandardOutput $smokeOut -RedirectStandardError $smokeErr `
    -ArgumentList @(
        '--headless=new'
        '--disable-gpu'
        '--no-first-run'
        "--user-data-dir=$smokeProfile"
        '--dump-dom'
        'data:text/html,<h1>PORTABLE_OK</h1>'
    )
$dom = if (Test-Path -LiteralPath $smokeOut) { Get-Content -LiteralPath $smokeOut -Raw } else { '' }
if ($dom -notmatch 'PORTABLE_OK') {
    throw "冒烟测试失败：headless 没有渲染出预期内容（exit=$($smoke.ExitCode)）。详见 $smokeErr"
}
Write-Host "    渲染正常，退出码 $($smoke.ExitCode)"

Write-Host '==> 5/6 清理测试痕迹并核对文件清单'
$killed = Stop-ChromeUnder -Path $destinationBin
if ($killed -gt 0) { Write-Host "    结束测试进程 $killed 个" }

# 运行过的 Chrome 会在程序目录落下拼写词典，交付包要还原成纯净解包结果。
Remove-DirectoryInside -Path (Join-Path $destinationBin 'Dictionaries') -Boundary $destinationBin
Remove-DirectoryInside -Path $smokeProfile -Boundary $WorkDir

$actual = [ordered]@{}
Get-ChildItem -LiteralPath $destinationBin -Recurse -File | ForEach-Object {
    $actual[$_.FullName.Substring($destinationBin.Length).TrimStart('\')] = $_.Length
}
$diff = Compare-Object -ReferenceObject @($baseline.Keys) -DifferenceObject @($actual.Keys)
if ($diff) {
    Write-Warning '交付目录与解包基线不一致：'
    $diff | ForEach-Object { Write-Warning ("    {0} {1}" -f $_.SideIndicator, $_.InputObject) }
}
else {
    Write-Host "    与解包基线一致（$($actual.Count) 个文件）"
}

$badNames = @(Get-ChildItem -LiteralPath $OutputDir -Recurse -File |
    Where-Object { $_.Name -match '[^\x00-\x7F]' })
if ($badNames) {
    Write-Warning "存在非 ASCII 文件名，打进 ZIP 后可能在其他语言系统上乱码：$($badNames.Name -join ', ')"
}

$zipPath = "$OutputDir.zip"
if ($MakeZip) {
    Write-Host '==> 6/6 打包 ZIP'
    if (Test-Path -LiteralPath $zipPath) { [System.IO.File]::Delete($zipPath) }
    Push-Location (Split-Path -Parent $OutputDir)
    try {
        # 重复构建时保留本地 UserData，但不能把个人配置打进分发 ZIP。
        $null = & $sevenZip a -tzip -mx=5 -mmt=on $zipPath (Split-Path -Leaf $OutputDir) `
            '-xr!UserData' '-xr!Dictionaries' 2>&1
        $zipCode = $LASTEXITCODE
    }
    finally { Pop-Location }
    if ($zipCode -gt 1) { throw "打包失败 (exit=$zipCode)" }
    Write-Host ('    {0}  {1:N1} MB' -f (Split-Path -Leaf $zipPath), ((Get-Item -LiteralPath $zipPath).Length / 1MB))
}

if (-not $KeepWork) {
    foreach ($layer in $layer1, $layer2, $layer3, $layer4) {
        Remove-DirectoryInside -Path $layer -Boundary $WorkDir
    }
}

Write-Host ''
Write-Host '完成'
Write-Host "    版本      : $version"
Write-Host "    交付目录  : $OutputDir"
if ($MakeZip) {
    Write-Host "    ZIP       : $zipPath"
    Write-Host "    ZIP SHA256: $((Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash)"
}
Write-Host "    临时目录  : $WorkDir"
