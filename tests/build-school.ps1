# Build Dockless.exe with the school machine's MSVC toolchain (per-user)
param(
    [string]$RepoRoot = "S:\apps\llm\agentwork\Dockless",
    [string]$Out     = "S:\apps\llm\agentwork\Dockless\build-out"
)
$ErrorActionPreference = 'Stop'

$vc   = "D:\BuildTools\VC\Tools\MSVC\14.44.35207"
$sdk  = "D:\BuildTools\Windows Kits\10\bin\10.0.26100.0\x64"
$sdki = "D:\BuildTools\Windows Kits\10\Include\10.0.26100.0"
$sdkl = "D:\BuildTools\Windows Kits\10\Lib\10.0.26100.0"

$cl   = "$vc\bin\Hostx64\x64\cl.exe"
$rc   = "$sdk\rc.exe"
$link = "$vc\bin\Hostx64\x64\link.exe"

if (-not (Test-Path $RepoRoot)) { throw "repo not found: $RepoRoot" }
foreach ($t in @($cl, $rc, $link)) {
    if (-not (Test-Path $t)) { throw "tool not found: $t" }
}

New-Item -ItemType Directory -Force -Path $Out | Out-Null

$env:INCLUDE = "$vc\include;$sdki\ucrt;$sdki\um;$sdki\shared;$sdki\winrt;$sdki\cppwinrt"
$env:LIB     = "$vc\lib\x64;$sdkl\ucrt\x64;$sdkl\um\x64"
$env:PATH    = "$vc\bin\Hostx64\x64;$sdk;$env:PATH"

$srcs = @(
    'app\src\main.cpp', 'app\src\app\Window.cpp', 'app\src\app\Config.cpp',
    'app\src\system\DwmManager.cpp', 'app\src\docker\DockerClient.cpp',
    'app\src\qemu\QemuManager.cpp', 'app\src\qemu\QmpClient.cpp',
    'app\src\qemu\PortForwarder.cpp', 'app\src\rendering\Renderer.cpp',
    'app\src\ui\Sidebar.cpp', 'app\src\ui\ContainersView.cpp',
    'app\src\ui\ImagesView.cpp', 'app\src\ui\VolumesView.cpp',
    'app\src\ui\NetworksView.cpp'
) | ForEach-Object { Join-Path $RepoRoot $_ }

# 1. Resources
& $rc /nologo /fo "$Out\app.res" (Join-Path $RepoRoot 'app\src\resource.rc')
if ($LASTEXITCODE -ne 0) { throw "rc failed" }

# 2. Compile objects
foreach ($s in $srcs) {
    $obj = Join-Path $Out ((Split-Path $s -Leaf).Replace('.cpp', '.obj'))
    & $cl /nologo /c /EHsc /std:c++20 /MT /O2 /W4 /utf-8 /DUNICODE /D_UNICODE /DWIN32_LEAN_AND_MEAN /DNOMINMAX /Fo:"$obj" "$s"
    if ($LASTEXITCODE -ne 0) { throw "cl failed on $s" }
}

# 3. Link
$objs = (Get-ChildItem "$Out\*.obj" | ForEach-Object { $_.FullName })
& $link /nologo /MACHINE:X64 /SUBSYSTEM:WINDOWS /OUT:"$Out\Dockless.exe" @objs "$Out\app.res" /LIBPATH:"$vc\lib\x64" /LIBPATH:"$sdkl\ucrt\x64" /LIBPATH:"$sdkl\um\x64" d3d11.lib dxgi.lib dcomp.lib d2d1.lib dwrite.lib windowscodecs.lib dwmapi.lib winhttp.lib ws2_32.lib shlwapi.lib user32.lib gdi32.lib shell32.lib ole32.lib advapi32.lib comctl32.lib
if ($LASTEXITCODE -ne 0) { throw "link failed" }

# 4. Arrange the runtime layout (identical to the portable ZIP)
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'app\resources\scripts\*') (Join-Path $Out 'scripts')
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'kernel') (Join-Path $Out 'kernel')
New-Item -ItemType Directory -Force -Path (Join-Path $Out 'guest') | Out-Null
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'bin\qemu') (Join-Path $Out 'qemu')
Copy-Item -Force (Join-Path $RepoRoot 'app\config.xml') (Join-Path $Out 'config.xml')

Write-Host "BUILD OK -> $Out\Dockless.exe"
Get-Item "$Out\Dockless.exe" | Select-Object Length, LastWriteTime
