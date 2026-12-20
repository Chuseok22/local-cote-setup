# local-cote-setup (Windows): Ollama, gpt-oss 모델, final_exam 폴더를 설치하고 제거한다.
#
#   설치: irm https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.ps1 | iex
#   제거: $env:COTE_ACTION = "uninstall"; irm https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main/install.ps1 | iex
#
# 환경 변수 옵션: COTE_DIR, COTE_YES=1, COTE_SKIP_OLLAMA=1, COTE_SKIP_MODEL=1, COTE_SKIP_PYTHON=1, COTE_SKIP_CHECK=1, COTE_DRY_RUN=1
# 스크립트 옵션: -Uninstall -Yes -Dir 경로 -SkipOllama -SkipModel -SkipPython -SkipCheck -DryRun
# 파일로 직접 실행할 때는 UTF-8로 읽어야 한글이 깨지지 않는다: Get-Content -Raw -Encoding UTF8 .\install.ps1 | iex
param(
    [switch]$Uninstall,
    [switch]$Yes,
    [string]$Dir = "",
    [switch]$SkipOllama,
    [switch]$SkipModel,
    [switch]$SkipPython,
    [switch]$SkipCheck,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Get-Setting([string]$Name, [string]$Default) {
    $value = [Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrEmpty($value)) { return $Default }
    return $value
}

$BaseUrl = Get-Setting "COTE_BASE_URL" "https://raw.githubusercontent.com/Chuseok22/local-cote-setup/main"
$Model = "gpt-oss:20b"
$Files = @("prompts/solve.py", "prompts/system_v5.txt", "prompts/output_rules.txt")

if ((Get-Setting "COTE_ACTION" "install") -eq "uninstall") { $Uninstall = $true }
if ((Get-Setting "COTE_YES" "0") -eq "1") { $Yes = $true }
if ((Get-Setting "COTE_SKIP_OLLAMA" "0") -eq "1") { $SkipOllama = $true }
if ((Get-Setting "COTE_SKIP_MODEL" "0") -eq "1") { $SkipModel = $true }
if ((Get-Setting "COTE_SKIP_PYTHON" "0") -eq "1") { $SkipPython = $true }
if ((Get-Setting "COTE_SKIP_CHECK" "0") -eq "1") { $SkipCheck = $true }
if ((Get-Setting "COTE_DRY_RUN" "0") -eq "1") { $DryRun = $true }
if (-not $Dir) {
    $profileDir = [Environment]::GetFolderPath("UserProfile")
    $Dir = Get-Setting "COTE_DIR" (Join-Path $profileDir "final_exam")
}
$Manifest = Join-Path $Dir ".cote-install"
$script:InstalledOllama = $false
$script:InstalledPython = $false
$script:InstalledModel = $false
$script:Ollama = "ollama"
$script:PythonCommand = "python"

function Say([string]$Text) { Write-Host $Text }
function Show-Step([string]$Number, [string]$Title) { Write-Host ""; Write-Host "[$Number] $Title" }
function Stop-Setup([string]$Text) { Write-Host "오류: $Text" -ForegroundColor Red; throw $Text }

# -DryRun이면 실행하지 않고 설명만 보여 준다
function Invoke-Action([string]$Description, [scriptblock]$Action) {
    if ($DryRun) { Say "  (dry-run) $Description" } else { & $Action }
}

function Read-Answer([string]$Question, [bool]$DefaultYes) {
    if ($Yes) { return $DefaultYes }
    $hint = if ($DefaultYes) { "[Y/n]" } else { "[y/N]" }
    try { $answer = Read-Host "$Question $hint" } catch { return $DefaultYes }
    if ([string]::IsNullOrWhiteSpace($answer)) { return $DefaultYes }
    return ($answer -match '^(y|yes)$')
}

function Test-Flag([string]$Name) {
    if (-not (Test-Path $Manifest)) { return $false }
    return [bool](Select-String -Path $Manifest -Pattern "^$Name=1$" -Quiet)
}

function Get-LocalAppData { return [Environment]::GetEnvironmentVariable("LOCALAPPDATA") }

function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$user;$machine;$env:Path"
}

function Find-Ollama {
    $command = Get-Command ollama -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $localAppData = Get-LocalAppData
    if ($localAppData) {
        $candidate = Join-Path $localAppData "Programs\Ollama\ollama.exe"
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}

function Test-Server {
    try { Invoke-RestMethod -Uri "http://localhost:11434" -TimeoutSec 3 | Out-Null; return $true } catch { return $false }
}

function Test-Model {
    try {
        $lines = & $script:Ollama list 2>$null
        foreach ($line in ($lines | Select-Object -Skip 1)) {
            if (($line -split '\s+')[0] -eq $Model) { return $true }
        }
    } catch { }
    return $false
}

# 진짜 Python 3.8 이상이 있는지 찾는다. Microsoft Store 안내용 가짜 python.exe는 걸러진다.
function Find-Python {
    foreach ($name in @("python", "py", "python3")) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if (-not $command) { continue }
        try { $version = (& $command.Source --version 2>&1 | Out-String) } catch { continue }
        if ($LASTEXITCODE -eq 0 -and $version -match "Python 3\.(\d+)" -and [int]$Matches[1] -ge 8) { return $name }
    }
    return $null
}

# ---------------------------------------------------------------- 설치

function Test-Spec {
    Show-Step "1" "사양 검사"
    if ($SkipCheck) { Say "건너뜀 (-SkipCheck)"; return }
    $memoryGb = $null
    $diskGb = $null
    try { $memoryGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB) } catch { }
    try {
        $root = [System.IO.Path]::GetPathRoot($Dir)
        $diskGb = [math]::Round(([System.IO.DriveInfo]$root).AvailableFreeSpace / 1GB)
    } catch { }
    Say ("메모리 {0}GB, 디스크 여유 {1}GB (권장: 메모리 16GB 이상, 디스크 20GB 이상)" -f $(if ($null -ne $memoryGb) { $memoryGb } else { "?" }), $(if ($null -ne $diskGb) { $diskGb } else { "?" }))
    $low = (($null -ne $memoryGb) -and ($memoryGb -lt 16)) -or (($null -ne $diskGb) -and ($diskGb -lt 20))
    if ($low) {
        Say "사양이 권장보다 낮습니다. 모델이 매우 느리거나 실행되지 않을 수 있습니다."
        if (-not (Read-Answer "그래도 계속할까요?" $false)) { Stop-Setup "설치를 중단했습니다." }
    }
}

function Install-Ollama {
    Show-Step "2" "Ollama"
    if ($SkipOllama) {
        $found = Find-Ollama
        if ($found) { $script:Ollama = $found }
        Say "건너뜀 (-SkipOllama)"
        return
    }
    $found = Find-Ollama
    if ($found) {
        $script:Ollama = $found
        Say "이미 설치되어 있습니다: $found"
    } else {
        Say "Ollama를 설치합니다 (공식 스크립트, 관리자 권한은 필요 없습니다)"
        Invoke-Action "irm https://ollama.com/install.ps1 | iex" { Invoke-Expression (Invoke-RestMethod "https://ollama.com/install.ps1") }
        $script:InstalledOllama = $true
        Update-SessionPath
        $found = Find-Ollama
        if ($found) { $script:Ollama = $found }
    }
    if (-not $DryRun -and -not (Test-Server)) {
        Say "Ollama 서버를 시작합니다"
        $localAppData = Get-LocalAppData
        $app = if ($localAppData) { Join-Path $localAppData "Programs\Ollama\ollama app.exe" } else { "" }
        if ($app -and (Test-Path $app)) { Start-Process $app }
        for ($waited = 0; -not (Test-Server); $waited++) {
            if ($waited -ge 30) { Stop-Setup "Ollama 서버가 시작되지 않았습니다. Ollama 앱을 직접 실행한 뒤 다시 시도하세요." }
            Start-Sleep -Seconds 1
        }
    }
    Say "Ollama 서버 준비 완료"
}

function Install-Python {
    Show-Step "3" "Python"
    if ($SkipPython) { Say "건너뜀 (-SkipPython)"; return }
    $found = Find-Python
    if ($found) {
        $script:PythonCommand = $found
        Say "이미 설치되어 있습니다: $found"
        return
    }
    if (-not $DryRun -and -not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Stop-Setup "winget을 찾을 수 없습니다. https://www.python.org/downloads/ 에서 Python 3.8 이상을 설치한 뒤 다시 실행하세요."
    }
    Say "winget으로 Python을 설치합니다"
    $ids = @("Python.Python.3.12", "Python.Python.3.13", "Python.Python.3.11")
    Invoke-Action "winget install -e --id $($ids -join ' 또는 ') (첫 번째로 성공하는 것)" {
        $installed = $false
        foreach ($id in $ids) {
            & winget install -e --id $id --silent --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -eq 0) { $installed = $true; break }
        }
        if (-not $installed) { Stop-Setup "Python을 설치하지 못했습니다. https://www.python.org/downloads/ 에서 직접 설치한 뒤 다시 실행하세요." }
    }
    $script:InstalledPython = $true
    Update-SessionPath
    $found = Find-Python
    if ($found) { $script:PythonCommand = $found }
}

function Install-Model {
    Show-Step "4" "모델 $Model"
    if ($SkipModel) { Say "건너뜀 (-SkipModel)"; return }
    if (Test-Model) { Say "이미 내려받았습니다"; return }
    Say "모델을 내려받습니다 (약 13GB, 시간이 걸립니다)"
    Invoke-Action "$($script:Ollama) pull $Model" {
        & $script:Ollama pull $Model
        if ($LASTEXITCODE -ne 0) { Stop-Setup "모델을 내려받지 못했습니다." }
    }
    $script:InstalledModel = $true
}

function Get-RepoFile([string]$Relative) {
    $target = Join-Path $Dir $Relative
    if ($DryRun) { Say "  (dry-run) $BaseUrl/final_exam/$Relative → $target"; return }
    $temporary = [System.IO.Path]::GetTempFileName()
    if ($BaseUrl -match '^https?://') {
        Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/final_exam/$Relative" -OutFile $temporary
    } else {
        Copy-Item (Join-Path $BaseUrl "final_exam/$Relative") $temporary -Force
    }
    if ((Test-Path $target) -and ((Get-FileHash $temporary).Hash -ne (Get-FileHash $target).Hash)) {
        Move-Item $target "$target.bak" -Force
        Say "기존 $Relative 는 $Relative.bak 으로 보관했습니다"
    }
    Copy-Item $temporary $target -Force
    Remove-Item $temporary -Force
}

function Install-Files {
    Show-Step "5" "파일과 폴더: $Dir"
    foreach ($folder in @("prompts", "problems", "answers")) {
        Invoke-Action "폴더 만들기 $(Join-Path $Dir $folder)" { New-Item -ItemType Directory -Force -Path (Join-Path $Dir $folder) | Out-Null }
    }
    foreach ($relative in $Files) { Get-RepoFile $relative }
}

function Write-Manifest {
    if ($DryRun) { return }
    $ollamaFlag = if ((Test-Flag "ollama_by_us") -or $script:InstalledOllama) { 1 } else { 0 }
    $pythonFlag = if ((Test-Flag "python_by_us") -or $script:InstalledPython) { 1 } else { 0 }
    $modelFlag = if ((Test-Flag "model_by_us") -or $script:InstalledModel) { 1 } else { 0 }
    Set-Content -Path $Manifest -Encoding ASCII -Value @("ollama_by_us=$ollamaFlag", "python_by_us=$pythonFlag", "model_by_us=$modelFlag")
}

function Invoke-Install {
    Test-Spec
    Install-Ollama
    Install-Python
    Install-Model
    Install-Files
    Write-Manifest
    Show-Step "6" "완료"
    Say "1) $(Join-Path $Dir 'problems') 에 문제를 problem1.txt 처럼 저장합니다"
    Say "2) $($script:PythonCommand) $(Join-Path $Dir 'prompts\solve.py') 를 실행합니다"
}

# ---------------------------------------------------------------- 제거

function Assert-SafeDir {
    $full = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\', '/')
    $profileDir = [Environment]::GetFolderPath("UserProfile").TrimEnd('\', '/')
    if ([string]::IsNullOrEmpty($full)) { Stop-Setup "안전하지 않은 폴더입니다: $Dir" }
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($root) { $root = $root.TrimEnd('\', '/') }
    if ($full -eq $root -or $full -eq $profileDir) { Stop-Setup "안전하지 않은 폴더입니다: $Dir" }
    if (-not (Test-Path $Dir)) { Stop-Setup "설치 폴더가 없습니다: $Dir" }
}

function Remove-OllamaApp {
    Invoke-Action "Ollama 프로세스 종료" { Get-Process -Name "ollama*" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
    $localAppData = Get-LocalAppData
    $uninstaller = if ($localAppData) { Join-Path $localAppData "Programs\Ollama\unins000.exe" } else { "" }
    if ($uninstaller -and (Test-Path $uninstaller)) {
        Invoke-Action "Ollama 제거 프로그램 실행 ($uninstaller)" { Start-Process $uninstaller -Wait }
    } else {
        Say "Ollama 제거 프로그램을 찾지 못했습니다. 설정 > 앱 에서 Ollama를 삭제하세요."
    }
    Say "모델 폴더 $(Join-Path ([Environment]::GetFolderPath('UserProfile')) '.ollama') 는 남아 있습니다. 필요하면 직접 삭제하세요."
}

function Invoke-Uninstall {
    Assert-SafeDir
    Show-Step "1" "프로그램 파일 (solve.py, 규칙 파일)"
    if (Read-Answer "삭제할까요?" $true) {
        foreach ($relative in $Files) {
            $path = Join-Path $Dir $relative
            Invoke-Action "삭제 $path" { Remove-Item $path, "$path.bak" -Force -ErrorAction SilentlyContinue }
        }
        $promptsDir = Join-Path $Dir "prompts"
        Invoke-Action "빈 폴더 정리 $promptsDir" {
            if ((Test-Path $promptsDir) -and -not (Get-ChildItem $promptsDir -Force)) { Remove-Item $promptsDir -Force }
        }
    }

    Show-Step "2" "내가 만든 문제와 풀이 (problems, answers)"
    if (Read-Answer "이 폴더도 삭제할까요? 지우면 되돌릴 수 없습니다." $false) {
        foreach ($folder in @("problems", "answers")) {
            $path = Join-Path $Dir $folder
            Invoke-Action "삭제 $path" { Remove-Item $path -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } else {
        Say "그대로 둡니다"
    }

    Show-Step "3" "모델 $Model"
    $found = Find-Ollama
    if ($found) { $script:Ollama = $found }
    if ($found -and (Test-Model)) {
        if (Read-Answer "모델(약 13GB)을 삭제할까요?" (Test-Flag "model_by_us")) {
            Invoke-Action "$($script:Ollama) rm $Model" { & $script:Ollama rm $Model }
        }
    } else {
        Say "삭제할 모델이 없습니다"
    }

    Show-Step "4" "Ollama 앱"
    if (Test-Flag "ollama_by_us") {
        if (Read-Answer "이 설치가 설치한 Ollama 앱을 삭제할까요? 다른 용도로 쓰고 있다면 N을 권장합니다." $false) { Remove-OllamaApp }
    } else {
        Say "이 설치 도구가 설치한 것이 아니어서 그대로 둡니다"
    }

    if (Test-Flag "python_by_us") {
        Say "Python은 지우지 않습니다. 필요하면 설정 > 앱 에서 직접 삭제하세요."
    }
    Invoke-Action "설치 기록 삭제" {
        Remove-Item $Manifest -Force -ErrorAction SilentlyContinue
        if ((Test-Path $Dir) -and -not (Get-ChildItem $Dir -Force)) { Remove-Item $Dir -Force }
    }
    Say "제거를 마쳤습니다"
}

if ($Uninstall) { Invoke-Uninstall } else { Invoke-Install }
