# Attenda Windows 11 bootstrapper.
# Uses only Windows PowerShell 5.1 plus an Internet connection on first setup.
# Python and Node.js are downloaded as project-local runtimes. If needed,
# only the Microsoft Visual C++ Runtime prerequisite is installed system-wide
# through its signed Microsoft installer after the user approves the UAC prompt.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location -LiteralPath $Root
$env:PYTHONPATH = $Root

$ToolsDir = Join-Path $Root '.tools'
$DownloadDir = Join-Path $ToolsDir 'downloads'
$ArchitectureMarker = Join-Path $ToolsDir '.windows-architecture'
$UvDir = Join-Path $ToolsDir 'uv'
$UvExe = Join-Path $UvDir 'uv.exe'
$NodeDir = Join-Path $ToolsDir 'node'
$VenvDir = Join-Path $Root '.venv'
$VenvPython = Join-Path $VenvDir 'Scripts\python.exe'
$FrontendDir = Join-Path $Root 'frontend'
$NpmCli = Join-Path $NodeDir 'node_modules\npm\bin\npm-cli.js'
$EnvFile = Join-Path $Root '.env'
$EnvExample = Join-Path $Root '.env.example'
$Requirements = Join-Path $Root 'backend\requirements.txt'

$PythonVersion = '3.13'

function Write-Section([string]$Message) {
    Write-Host ''
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
    Write-Host $Message -ForegroundColor Cyan
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
}

function Invoke-Checked([string]$FilePath, [string[]]$Arguments, [string]$Description) {
    Write-Host "`n>> $Description" -ForegroundColor Gray
    # Temporarily relax ErrorActionPreference so native tools (uv, npm, python)
    # writing warnings or progress to stderr do not abort PowerShell 5.1.
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        & $FilePath @Arguments
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    if ($exitCode -ne 0) {
        throw "$Description failed with exit code $exitCode."
    }
}

function Invoke-Capture([string]$FilePath, [string[]]$Arguments) {
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        $output = (& $FilePath @Arguments 2>$null | Out-String).Trim()
        return @{
            ExitCode = $LASTEXITCODE
            Output   = $output
        }
    }
    catch {
        return @{
            ExitCode = 1
            Output   = ''
        }
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
}

function Invoke-PythonScript([string]$Code, [string]$Description) {
    # Run inline Python via a temporary ASCII-named script file to avoid
    # PowerShell 5.1 stripping double quotes from native command arguments.
    New-Item -ItemType Directory -Force -Path $DownloadDir | Out-Null
    $scriptName = '_attenda_step_' + [Guid]::NewGuid().ToString('N') + '.py'
    $fullPath = Join-Path $DownloadDir $scriptName
    $relPath = Join-Path '.tools\downloads' $scriptName
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($fullPath, $Code, $utf8NoBom)
    try {
        Invoke-Checked $VenvPython @('-X', 'utf8', $relPath) $Description
    }
    finally {
        Remove-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
    }
}

function Download-File([string]$Url, [string]$Destination, [long]$MinimumBytes = 1) {
    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Force
    }
    Write-Host "Downloading: $Url" -ForegroundColor Gray
    Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -TimeoutSec 900
    if (!(Test-Path -LiteralPath $Destination) -or (Get-Item -LiteralPath $Destination).Length -lt $MinimumBytes) {
        throw "Download failed or returned an invalid file: $Url"
    }
}

function Expand-ZipFast([string]$ArchivePath, [string]$DestinationPath) {
    if (Test-Path -LiteralPath $DestinationPath) {
        Remove-Item -LiteralPath $DestinationPath -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null

    # Windows 10/11 includes bsdtar (tar.exe), which is much faster than Expand-Archive.
    $tarExe = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
    if ($tarExe) {
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $global:LASTEXITCODE = 0
            & $tarExe.Source -xf $ArchivePath -C $DestinationPath
            if ($LASTEXITCODE -eq 0 -and (Get-ChildItem -LiteralPath $DestinationPath | Measure-Object).Count -gt 0) {
                return
            }
        }
        finally {
            $ErrorActionPreference = $previousPreference
        }
        Write-Host '[INFO] tar.exe extraction failed; falling back to Expand-Archive...' -ForegroundColor Yellow
        Remove-Item -LiteralPath $DestinationPath -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null
    }

    Expand-Archive -LiteralPath $ArchivePath -DestinationPath $DestinationPath -Force
}

function Get-WindowsArchitecture {
    $arch = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($arch)) {
        $arch = $env:PROCESSOR_ARCHITECTURE
    }
    switch ($arch.ToUpperInvariant()) {
        'AMD64' { return 'x86_64' }
        'ARM64' { return 'aarch64' }
        default { throw "Unsupported Windows architecture '$arch'. Attenda supports Windows 11 x64 and ARM64." }
    }
}

function Install-VisualCppRuntime([string]$Architecture) {
    $runtimeArch = if ($Architecture -eq 'aarch64') { 'arm64' } else { 'x64' }
    $registryPath = "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$runtimeArch"
    $installed = $false
    try {
        $runtime = Get-ItemProperty -LiteralPath $registryPath -ErrorAction Stop
        $installed = ($runtime.Installed -eq 1)
    } catch {
        $installed = $false
    }

    if ($installed) {
        Write-Host "[OK] Microsoft Visual C++ Runtime ($runtimeArch) is already installed." -ForegroundColor Green
        return
    }

    Write-Host "[INFO] Microsoft Visual C++ Runtime ($runtimeArch) is required by the project-local Python/Node runtimes." -ForegroundColor Yellow
    Write-Host 'Windows will request administrator approval (UAC) to install this Microsoft prerequisite.' -ForegroundColor Yellow

    New-Item -ItemType Directory -Force -Path $DownloadDir | Out-Null
    $installer = Join-Path $DownloadDir "vc_redist.$runtimeArch.exe"
    Download-File "https://aka.ms/vc14/vc_redist.$runtimeArch.exe" $installer 1000000

    $signature = Get-AuthenticodeSignature -LiteralPath $installer
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft') {
        throw 'The Microsoft Visual C++ Runtime installer signature could not be verified.'
    }

    $process = Start-Process -FilePath $installer -ArgumentList '/install', '/quiet', '/norestart' -Verb RunAs -Wait -PassThru
    if ($process.ExitCode -notin @(0, 3010)) {
        throw "Microsoft Visual C++ Runtime installation failed with exit code $($process.ExitCode)."
    }
    Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue

    try {
        $runtime = Get-ItemProperty -LiteralPath $registryPath -ErrorAction Stop
        if ($runtime.Installed -ne 1) { throw 'Runtime registry verification failed.' }
    } catch {
        throw 'Microsoft Visual C++ Runtime installation could not be verified. Reboot if the installer requested it, then run setup.bat again.'
    }
    Write-Host "[OK] Microsoft Visual C++ Runtime ($runtimeArch) is ready." -ForegroundColor Green
}

function Get-UvRuntime([string]$Architecture) {
    if (Test-Path -LiteralPath $UvExe) {
        $existing = Invoke-Capture $UvExe @('--version')
        if ($existing.ExitCode -eq 0 -and $existing.Output -match '^uv\s+\d+\.\d+') {
            Write-Host "[OK] Reusing project-local $($existing.Output)." -ForegroundColor Green
            return
        }
    }

    $target = if ($Architecture -eq 'aarch64') { 'aarch64' } else { 'x86_64' }
    $asset = "uv-$target-pc-windows-msvc.zip"
    $baseUrls = @(
        'https://github.com/astral-sh/uv/releases/latest/download',
        'https://releases.astral.sh/github/uv/releases/latest/download'
    )
    New-Item -ItemType Directory -Force -Path $DownloadDir, $UvDir | Out-Null

    $archive = Join-Path $DownloadDir $asset
    $checksumFile = Join-Path $DownloadDir "$asset.sha256"

    $downloaded = $false
    $lastError = $null
    foreach ($baseUrl in $baseUrls) {
        try {
            Download-File "$baseUrl/$asset" $archive 1000000
            Download-File "$baseUrl/$asset.sha256" $checksumFile 64
            $downloaded = $true
            break
        } catch {
            $lastError = $_.Exception.Message
            Write-Host "[INFO] Mirror failed ($baseUrl): $lastError" -ForegroundColor Yellow
        }
    }
    if (!$downloaded) {
        throw "Could not download uv from official mirrors. Last error: $lastError"
    }

    $checksumText = Get-Content -LiteralPath $checksumFile -Raw
    $hashMatch = [regex]::Match($checksumText, '(?i)\b[0-9a-f]{64}\b')
    $expectedHash = $hashMatch.Value.ToLowerInvariant()
    $actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($expectedHash -notmatch '^[0-9a-f]{64}$' -or $actualHash -ne $expectedHash) {
        throw 'uv archive SHA-256 verification failed. The downloaded file may be damaged.'
    }

    $extractDir = Join-Path $DownloadDir 'uv-extract'
    Expand-ZipFast $archive $extractDir
    $foundUv = Get-ChildItem -LiteralPath $extractDir -Filter 'uv.exe' -Recurse | Select-Object -First 1
    if (!$foundUv) { throw 'The downloaded uv archive did not contain uv.exe.' }
    Copy-Item -LiteralPath $foundUv.FullName -Destination $UvExe -Force
    Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $archive, $checksumFile -Force -ErrorAction SilentlyContinue

    $verified = Invoke-Capture $UvExe @('--version')
    if ($verified.ExitCode -ne 0 -or $verified.Output -notmatch '^uv\s+\d+\.\d+') {
        throw 'uv bootstrap verification failed.'
    }
    Write-Host "[OK] Installed project-local $($verified.Output)." -ForegroundColor Green
}

function Get-NodeRuntime([string]$NodeArchitecture) {
    $nodeExe = Join-Path $NodeDir 'node.exe'
    $npmCli = Join-Path $NodeDir 'node_modules\npm\bin\npm-cli.js'

    # Reuse an existing compatible project-local Node.js (>= v20) without contacting the network.
    if ((Test-Path -LiteralPath $nodeExe) -and (Test-Path -LiteralPath $npmCli)) {
        $existing = Invoke-Capture $nodeExe @('--version')
        $versionMatch = [regex]::Match($existing.Output, '^v(\d+)\.\d+\.\d+$')
        if ($existing.ExitCode -eq 0 -and $versionMatch.Success -and [int]$versionMatch.Groups[1].Value -ge 20) {
            Write-Host "[OK] Reusing project-local Node.js $($existing.Output)." -ForegroundColor Green
            return
        }
    }

    $index = Invoke-RestMethod -Uri 'https://nodejs.org/dist/index.json' -TimeoutSec 120
    # Prefer a proven Node.js 22/24 LTS release for Vite/React compatibility, then fall back to the latest LTS.
    $release = $index | Where-Object { $_.lts -and $_.version -match '^v2[24]\.' } | Select-Object -First 1
    if (!$release) {
        $release = $index | Where-Object { $_.lts } | Select-Object -First 1
    }
    if (!$release) { throw 'Could not find a stable Node.js LTS release on the official Node.js download site.' }

    $nodeArch = if ($NodeArchitecture -eq 'aarch64') { 'arm64' } else { 'x64' }
    $asset = "node-$($release.version)-win-$nodeArch.zip"
    $baseUrl = "https://nodejs.org/dist/$($release.version)"

    New-Item -ItemType Directory -Force -Path $DownloadDir | Out-Null
    $archive = Join-Path $DownloadDir $asset
    $checksumFile = Join-Path $DownloadDir 'node-SHASUMS256.txt'
    Download-File "$baseUrl/$asset" $archive 5000000
    Download-File "$baseUrl/SHASUMS256.txt" $checksumFile 64

    $checksumLine = Get-Content -LiteralPath $checksumFile | Where-Object { $_ -match "\s+$([regex]::Escape($asset))$" } | Select-Object -First 1
    if (!$checksumLine) { throw "No SHA-256 checksum was published for $asset." }
    $expectedHash = (($checksumLine.Trim() -split '\s+')[0]).ToLowerInvariant()
    $actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw 'Node.js archive SHA-256 verification failed. The downloaded file may be damaged.'
    }

    Write-Host 'Extracting Node.js runtime...' -ForegroundColor Gray
    $extractDir = Join-Path $DownloadDir 'node-extract'
    Expand-ZipFast $archive $extractDir
    $foundNode = Get-ChildItem -LiteralPath $extractDir -Filter 'node.exe' -Recurse | Select-Object -First 1
    if (!$foundNode) { throw 'The downloaded Node.js archive did not contain node.exe.' }
    $packageDir = $foundNode.Directory.FullName

    if (Test-Path -LiteralPath $NodeDir) { Remove-Item -LiteralPath $NodeDir -Recurse -Force }
    try {
        Move-Item -LiteralPath $packageDir -Destination $NodeDir -Force
    } catch {
        New-Item -ItemType Directory -Force -Path $NodeDir | Out-Null
        Copy-Item -Path (Join-Path $packageDir '*') -Destination $NodeDir -Recurse -Force
    }
    Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $archive, $checksumFile -Force -ErrorAction SilentlyContinue

    if (!(Test-Path -LiteralPath $nodeExe) -or !(Test-Path -LiteralPath $npmCli)) {
        throw 'Node.js was extracted, but node.exe or npm-cli.js is missing.'
    }
    $verified = Invoke-Capture $nodeExe @('--version')
    if ($verified.ExitCode -ne 0 -or $verified.Output -ne $release.version) {
        throw 'Node.js runtime verification failed.'
    }
    Write-Host "[OK] Installed project-local Node.js $($verified.Output) and npm." -ForegroundColor Green
}

function New-UrlSafeToken([int]$ByteCount) {
    $bytes = New-Object byte[] $ByteCount
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Set-EnvValue([string[]]$Lines, [string]$Name, [string]$Value) {
    $pattern = '^\s*' + [regex]::Escape($Name) + '='
    for ($i = 0; $i -lt $Lines.Length; $i++) {
        if ($Lines[$i] -match $pattern) {
            $Lines[$i] = "$Name=$Value"
            return ,$Lines
        }
    }
    return ,($Lines + "$Name=$Value")
}

function Create-EnvironmentFile {
    if (Test-Path -LiteralPath $EnvFile) {
        Write-Host '[OK] Existing .env found; preserving its settings.' -ForegroundColor Green
        return
    }
    if (!(Test-Path -LiteralPath $EnvExample)) { throw '.env.example is missing.' }

    $lines = @(Get-Content -LiteralPath $EnvExample -Encoding UTF8)
    $password = New-UrlSafeToken 18
    $secret = New-UrlSafeToken 48
    $deviceToken = New-UrlSafeToken 32

    $lines = Set-EnvValue $lines 'ADMIN_USERNAME' 'admin'
    $lines = Set-EnvValue $lines 'ADMIN_PASSWORD' $password
    $lines = Set-EnvValue $lines 'APP_SECRET' $secret
    $lines = Set-EnvValue $lines 'DEVICE_TOKEN' $deviceToken
    $lines = Set-EnvValue $lines 'DEMO_MODE' 'false'

    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($EnvFile, (($lines -join "`r`n") + "`r`n"), $utf8NoBom)

    $script:GeneratedAdminPassword = $password
    Write-Host '[OK] Created a secure .env file.' -ForegroundColor Green
}

function Invoke-Python([string[]]$Arguments, [string]$Description) {
    Invoke-Checked $VenvPython $Arguments $Description
}

try {
    Write-Section 'ATTENDA - WINDOWS 11 FIRST-TIME SETUP'
    Write-Host "Project folder: $Root"
    Write-Host 'This setup downloads project-local Python and Node.js runtimes.'
    Write-Host 'An Internet connection is required for the first setup.'
    Write-Host 'Python and Node.js are not installed system-wide.'
    Write-Host 'If missing, the Microsoft Visual C++ Runtime is installed with a UAC approval.'

    if (!(Test-Path -LiteralPath $Requirements) -or !(Test-Path -LiteralPath (Join-Path $FrontendDir 'package-lock.json'))) {
        throw 'Required backend/frontend dependency files are missing. Make sure the complete project was extracted.'
    }
    if (!(Test-Path -LiteralPath (Join-Path $Root 'database\schema.sql'))) {
        throw 'database\schema.sql is missing.'
    }

    $architecture = Get-WindowsArchitecture
    Write-Host "[OK] Windows architecture: $architecture" -ForegroundColor Green

    # A copied project may carry runtimes from a different Windows CPU architecture.
    # Keep .env and SQLite untouched, but rebuild all downloaded runtimes and .venv.
    if (Test-Path -LiteralPath $ArchitectureMarker) {
        $previousArchitecture = (Get-Content -LiteralPath $ArchitectureMarker -Raw).Trim()
        if ($previousArchitecture -and $previousArchitecture -ne $architecture) {
            Write-Host "[INFO] Project runtime architecture changed from $previousArchitecture to $architecture. Rebuilding local runtimes." -ForegroundColor Yellow
            Remove-Item -LiteralPath $ToolsDir, $VenvDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    New-Item -ItemType Directory -Force -Path $ToolsDir, $DownloadDir | Out-Null
    Set-Content -LiteralPath $ArchitectureMarker -Value $architecture -Encoding ASCII

    Write-Section 'STEP 1/8 - CHECK MICROSOFT C++ RUNTIME'
    Install-VisualCppRuntime $architecture

    Write-Section 'STEP 2/8 - DOWNLOAD UV BOOTSTRAPPER'
    Get-UvRuntime $architecture

    # Keep Python, uv cache and the virtual environment strictly inside this project.
    $env:UV_PYTHON_INSTALL_DIR = Join-Path $ToolsDir 'python'
    $env:UV_PYTHON_BIN_DIR = Join-Path $ToolsDir 'python-bin'
    $env:UV_CACHE_DIR = Join-Path $ToolsDir 'uv-cache'
    $env:UV_PYTHON_NO_REGISTRY = '1'
    $env:UV_PYTHON_PREFERENCE = 'only-managed'
    New-Item -ItemType Directory -Force -Path $env:UV_PYTHON_INSTALL_DIR, $env:UV_PYTHON_BIN_DIR, $env:UV_CACHE_DIR | Out-Null

    Write-Section 'STEP 3/8 - INSTALL PROJECT-LOCAL PYTHON'
    Invoke-Checked $UvExe @('python', 'install', $PythonVersion) "Install managed Python $PythonVersion"

    if (Test-Path -LiteralPath $VenvDir) {
        $validVenv = $false
        if (Test-Path -LiteralPath $VenvPython) {
            $venvCheck = Invoke-Capture $VenvPython @('-c', 'import sys; print(sys.version_info[0], sys.version_info[1], sep=chr(46))')
            $validVenv = ($venvCheck.ExitCode -eq 0 -and $venvCheck.Output -eq $PythonVersion)
        }
        if (!$validVenv) {
            Write-Host '[INFO] Recreating an incompatible or non-Windows .venv.' -ForegroundColor Yellow
            Remove-Item -LiteralPath $VenvDir -Recurse -Force
        }
    }
    if (!(Test-Path -LiteralPath $VenvPython)) {
        # UV_PYTHON_PREFERENCE=only-managed already enforces managed Python; do not pass --managed-python too.
        Invoke-Checked $UvExe @('venv', '--python', $PythonVersion, $VenvDir) 'Create Windows virtual environment'
    } else {
        Write-Host '[OK] Existing Windows virtual environment is compatible.' -ForegroundColor Green
    }

    $pythonCheck = Invoke-Capture $VenvPython @('--version')
    if ($pythonCheck.ExitCode -ne 0 -or $pythonCheck.Output -notmatch "^Python $([regex]::Escape($PythonVersion))\.") {
        throw "Project Python verification failed: $($pythonCheck.Output)"
    }
    Write-Host "[OK] $($pythonCheck.Output)" -ForegroundColor Green

    Write-Section 'STEP 4/8 - CONFIGURE ENVIRONMENT'
    Create-EnvironmentFile

    Write-Section 'STEP 5/8 - INSTALL BACKEND DEPENDENCIES'
    Invoke-Checked $UvExe @('pip', 'install', '--python', $VenvPython, '-r', $Requirements) 'Install FastAPI backend dependencies'
    Invoke-PythonScript @'
import fastapi, uvicorn, pydantic, dotenv, serial, httpx
print("Backend imports: OK")
'@ 'Verify backend packages'
    Invoke-PythonScript @'
import os
from dotenv import load_dotenv
load_dotenv('.env', override=True)
errors = []
if os.getenv('ADMIN_PASSWORD', '') in ('', 'attenda123', 'admin', 'password'):
    errors.append('ADMIN_PASSWORD con de mac dinh')
secret = os.getenv('APP_SECRET', '')
if len(secret) < 32 or secret.startswith('replace-'):
    errors.append('APP_SECRET phai la chuoi ngau nhien >= 32 ky tu')
device = os.getenv('DEVICE_TOKEN', '')
if len(device) < 20 or device.startswith('replace-') or device in ('demo-device-token-change-me', 'device-token', 'changeme'):
    errors.append('DEVICE_TOKEN can doi thanh khoa moi >= 20 ky tu')
if errors:
    for e in errors:
        print('[SECURITY]', e)
    raise SystemExit(1)
print('Secrets meet local LAN checks.')
'@ 'Validate local LAN security settings'

    Write-Section 'STEP 6/8 - INITIALIZE SQLITE'
    Invoke-PythonScript @'
from dotenv import load_dotenv
load_dotenv('.env', override=True)
from database.db import initialize
print("SQLite ready:", initialize())
'@ 'Create or upgrade SQLite database without adding demo records'

    Write-Section 'STEP 7/8 - DOWNLOAD PORTABLE NODE.JS AND BUILD FRONTEND'
    Get-NodeRuntime $architecture
    $env:PATH = "$NodeDir;$env:PATH"
    $NodeExe = Join-Path $NodeDir 'node.exe'
    if (!(Test-Path -LiteralPath $NpmCli)) { throw 'npm CLI is missing from the portable Node.js runtime.' }
    Push-Location -LiteralPath $FrontendDir
    try {
        Invoke-Checked $NodeExe @($NpmCli, 'ci', '--no-audit', '--no-fund') 'Install locked frontend dependencies'
        Invoke-Checked $NodeExe @($NpmCli, 'run', 'build') 'Build React/TypeScript dashboard'
    }
    finally {
        Pop-Location
    }

    $distIndex = Join-Path $FrontendDir 'dist\index.html'
    if (!(Test-Path -LiteralPath $distIndex)) { throw 'Frontend build did not generate frontend\dist\index.html.' }
    Write-Host '[OK] Frontend production build exists.' -ForegroundColor Green

    Write-Section 'STEP 8/8 - FINAL HEALTH CHECK'
    Invoke-PythonScript @'
from backend.app.main import app
print("FastAPI app:", app.title)
'@ 'Import FastAPI application'
    Invoke-PythonScript @'
from database.db import connect
with connect() as db:
    result = db.execute("PRAGMA integrity_check").fetchone()[0]
    print("SQLite integrity:", result)
    assert result == "ok", result
'@ 'Check SQLite integrity'

    Write-Section 'SETUP COMPLETED'
    Write-Host 'Python runtime: .tools\python (project-local)' -ForegroundColor Green
    Write-Host 'Python environment: .venv\Scripts\python.exe' -ForegroundColor Green
    Write-Host 'Node.js runtime: .tools\node (project-local, used for frontend build)' -ForegroundColor Green
    Write-Host 'Dashboard build: frontend\dist\index.html' -ForegroundColor Green
    Write-Host 'Database: database\attendance.db' -ForegroundColor Green
    Write-Host ''
    Write-Host 'Next step: double-click start.bat.' -ForegroundColor Cyan
    Write-Host 'When Windows Firewall asks, allow access on Private networks only.' -ForegroundColor Yellow
    Write-Host 'Keep this project folder in a writable location (not Program Files).' -ForegroundColor Yellow

    if ($script:GeneratedAdminPassword) {
        Write-Host ''
        Write-Host 'FIRST ADMIN LOGIN' -ForegroundColor Cyan
        Write-Host 'Username: admin'
        Write-Host "Password: $script:GeneratedAdminPassword" -ForegroundColor Yellow
        Write-Host 'Save this password. It is stored in the local .env file.'
    } else {
        Write-Host 'Existing .env was preserved; use its current admin credentials.'
    }
    exit 0
}
catch {
    Write-Host ''
    Write-Host '[SETUP FAILED]' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ''
    Write-Host 'Check the Internet connection and try setup.bat again.'
    exit 1
}
