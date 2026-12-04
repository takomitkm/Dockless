# ============================================================
# Dockless packaging: portable ZIP + per-user Inno Setup installer
# ============================================================
param(
    [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$BuildExe = "",
    [string]$Iscc = "S:\apps\llm\agentwork\.tmp\innosetup-extracted\app\ISCC.exe"
)
$ErrorActionPreference = 'Stop'
if (-not $BuildExe) { $BuildExe = Join-Path $RepoRoot 'build-out\Dockless.exe' }
$Dist = Join-Path $RepoRoot 'dist'
$Stage = Join-Path $Dist 'stage'
$StagePortable = Join-Path $Dist 'stage-portable'

if (-not (Test-Path $BuildExe)) { throw "Dockless.exe not found: $BuildExe (build first)" }
if (-not (Test-Path $Iscc)) { throw "ISCC.exe not found: $Iscc" }

Remove-Item -Recurse -Force $Stage, $StagePortable -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $Stage, $StagePortable | Out-Null

# ---- stage layout (identical for installer and portable) ----
Copy-Item -Force $BuildExe (Join-Path $Stage 'Dockless.exe')
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'bin\qemu') (Join-Path $Stage 'qemu')
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'app\resources\scripts') (Join-Path $Stage 'scripts')
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'kernel') (Join-Path $Stage 'kernel')
Copy-Item -Recurse -Force (Join-Path $RepoRoot 'guest') (Join-Path $Stage 'guest')
Copy-Item -Force (Join-Path $RepoRoot 'app\config.xml') (Join-Path $Stage 'config.xml')
Copy-Item -Force (Join-Path $RepoRoot 'LICENSE') (Join-Path $Stage 'LICENSE')
Copy-Item -Force (Join-Path $RepoRoot 'app\src\icon.ico') (Join-Path $Stage 'icon.ico')

# Drop build-only artifacts from guest staging.
Remove-Item -Force (Join-Path $Stage 'guest\build-alpine-image.sh') -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $Stage 'guest\authorized_keys') -ErrorAction SilentlyContinue

# ---- portable ZIP (same layout + portable.mode marker) ----
Copy-Item -Recurse -Force $Stage\* $StagePortable
New-Item -ItemType File -Force -Path (Join-Path $StagePortable 'portable.mode') | Out-Null
$zip = Join-Path $Dist 'Dockless_Portable.zip'
Remove-Item -Force $zip -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $StagePortable '*') -DestinationPath $zip -CompressionLevel Optimal
Write-Host "Portable ZIP: $zip"

# ---- Inno Setup installer ----
$isccArgs = @("/DSourceRoot=$Stage", "/O$Dist", "/FDockless_Setup", (Join-Path $RepoRoot 'installer.iss'))
& $Iscc @isccArgs
if ($LASTEXITCODE -ne 0) { throw "ISCC failed: $LASTEXITCODE" }

Get-ChildItem $Dist -Filter '*.exe' | Select-Object Name, Length
Get-Item $zip | Select-Object Name, Length
