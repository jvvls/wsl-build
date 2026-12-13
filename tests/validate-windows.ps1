# validate-windows.ps1
# Valida a instalacao Windows depois de rodar windows/setp-windows.ps1.

param(
    [string]$WslDistro = "Ubuntu",
    [switch]$RequireNvidiaTools,
    [switch]$SkipSparkTools,
    [switch]$SkipDevRuntimes
)

$ErrorActionPreference = "Continue"
$Passed = 0
$Failed = 0
$Skipped = 0

function Pass {
    param([string]$Message)
    $script:Passed++
    Write-Host "[ok] $Message" -ForegroundColor Green
}

function Fail {
    param([string]$Message)
    $script:Failed++
    Write-Host "[fail] $Message" -ForegroundColor Red
}

function Skip {
    param([string]$Message)
    $script:Skipped++
    Write-Host "[skip] $Message" -ForegroundColor Yellow
}

function Test-CommandAvailable {
    param(
        [string]$Command,
        [string]$Label = $Command
    )

    if (Get-Command $Command -ErrorAction SilentlyContinue) {
        Pass "$Label encontrado"
    } else {
        Fail "$Label nao encontrado"
    }
}

function Test-WingetPackage {
    param(
        [string]$Name,
        [string[]]$Ids,
        [bool]$Required = $true
    )

    foreach ($id in $Ids) {
        $output = & winget list --id $id -e --accept-source-agreements 2>$null | Out-String
        if ($LASTEXITCODE -eq 0 -and $output -match [regex]::Escape($id)) {
            Pass "$Name instalado ($id)"
            return
        }
    }

    if ($Required) {
        Fail "$Name nao encontrado via winget"
    } else {
        Skip "$Name nao encontrado via winget"
    }
}

function Test-NvidiaGpu {
    $detected = @()

    try {
        $gpus = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue
        foreach ($gpu in $gpus) {
            if ($gpu.Name -match "NVIDIA" -or $gpu.PNPDeviceID -match "VEN_10DE") {
                $detected += $gpu.Name
            }
        }
    } catch {}

    try {
        $displayDevices = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
            Where-Object {
                ($_.PNPClass -eq "Display" -or $_.Class -eq "Display") -and
                ($_.Name -match "NVIDIA" -or $_.DeviceID -match "VEN_10DE")
            }

        foreach ($device in $displayDevices) {
            $detected += $device.Name
        }
    } catch {}

    return @($detected | Where-Object { $_ } | Select-Object -Unique)
}

Write-Host ""
Write-Host "== Windows base ==" -ForegroundColor Cyan
Test-CommandAvailable winget "WinGet"
Test-CommandAvailable git "Git"
Test-CommandAvailable gh "GitHub CLI"
Test-CommandAvailable wt "Windows Terminal"
Test-CommandAvailable pwsh "PowerShell 7"

Write-Host ""
Write-Host "== Apps Winget ==" -ForegroundColor Cyan
Test-WingetPackage "7-Zip" @("7zip.7zip")
Test-WingetPackage "Windows Terminal" @("Microsoft.WindowsTerminal")
Test-WingetPackage "PowerShell 7" @("Microsoft.PowerShell")
Test-WingetPackage "Git" @("Git.Git")
Test-WingetPackage "GitHub CLI" @("GitHub.cli")
Test-WingetPackage "Claude Code" @("Anthropic.ClaudeCode")
Test-WingetPackage "Brave" @("Brave.Brave", "BraveSoftware.BraveBrowser")
Test-WingetPackage "VS Code" @("Microsoft.VisualStudioCode")
Test-WingetPackage "Docker Desktop" @("Docker.DockerDesktop")
Test-WingetPackage "DBeaver Community" @("DBeaver.DBeaver.Community")
Test-WingetPackage "MongoDB Compass" @("MongoDB.Compass.Full")
Test-WingetPackage "AutoHotkey v2" @("AutoHotkey.AutoHotkey")
Test-WingetPackage "Flow Launcher" @("Flow-Launcher.Flow-Launcher")
Test-WingetPackage "GlazeWM" @("glzr-io.glazewm", "GlazeWM") $false

Write-Host ""
Write-Host "== Dev runtimes ==" -ForegroundColor Cyan
if ($SkipDevRuntimes) {
    Skip "validacao de dev runtimes pulada por parametro"
} else {
    Test-WingetPackage "Node.js LTS" @("OpenJS.NodeJS.LTS")
    Test-WingetPackage "Go" @("GoLang.Go")
    Test-WingetPackage "Python 3.12" @("Python.Python.3.12")
    Test-WingetPackage "Temurin JDK 21" @("EclipseAdoptium.Temurin.21.JDK")

    $javaVersionOutput = & java -version 2>&1 | Out-String
    if ($javaVersionOutput -match '"21\.') {
        Pass "java -version reporta Java 21"
    } else {
        Fail "java -version nao reporta Java 21: $javaVersionOutput"
    }
}

Write-Host ""
Write-Host "== cmd + Clink ==" -ForegroundColor Cyan
Test-WingetPackage "Clink" @("chrisant996.Clink") $false

$cmdAutoRun = (Get-ItemProperty "HKCU:\Software\Microsoft\Command Processor" -Name AutoRun -ErrorAction SilentlyContinue).AutoRun
if ($cmdAutoRun -match "clink") {
    Pass "Clink configurado no autorun do cmd"
} else {
    Fail "Clink nao encontrado no autorun do cmd"
}

$clinkPrompt = Join-Path $env:LOCALAPPDATA "clink\prompt.lua"
if (Test-Path $clinkPrompt) {
    Pass "Prompt do Clink presente: $clinkPrompt"
} else {
    Fail "Prompt do Clink nao encontrado: $clinkPrompt"
}

$clinkCompletions = Join-Path $env:LOCALAPPDATA "clink\completions\git.lua"
if (Test-Path $clinkCompletions) {
    Pass "clink-completions presente em $(Split-Path -Parent $clinkCompletions)"
} else {
    Fail "clink-completions nao encontrado: $(Split-Path -Parent $clinkCompletions)"
}

$vscodeSettings = Join-Path $env:APPDATA "Code\User\settings.json"
if ((Test-Path $vscodeSettings) -and ((Get-Content $vscodeSettings -Raw) -match '"terminal\.integrated\.defaultProfile\.windows"\s*:\s*"Command Prompt"')) {
    Pass "VS Code abre o terminal integrado no cmd"
} else {
    Fail "VS Code nao esta com o cmd como terminal padrao: $vscodeSettings"
}

$wtSettings = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
if ((Test-Path $wtSettings) -and ((Get-Content $wtSettings -Raw) -match '"defaultProfile"\s*:\s*"\{0caa0dad-35be-5f56-a8ff-afceeeaa6101\}"')) {
    Pass "Windows Terminal abre no Prompt de Comando por padrao"
} else {
    Fail "Windows Terminal nao esta com o cmd como perfil padrao: $wtSettings"
}

Write-Host ""
Write-Host "== NVIDIA ==" -ForegroundColor Cyan
$nvidiaGpus = Test-NvidiaGpu
if ($nvidiaGpus.Count -gt 0) {
    foreach ($gpu in $nvidiaGpus) {
        Pass "GPU NVIDIA detectada: $gpu"
    }

    Test-WingetPackage "NVIDIA GeForce Experience" @("Nvidia.GeForceExperience") $false
    Test-WingetPackage "NVCleanstall" @("TechPowerUp.NVCleanstall") $false
    Test-WingetPackage "Display Driver Uninstaller" @("Wagnardsoft.DisplayDriverUninstaller") $false
} elseif ($RequireNvidiaTools) {
    Fail "RequireNvidiaTools foi usado, mas nenhuma GPU NVIDIA foi detectada"
} else {
    Skip "nenhuma GPU NVIDIA detectada"
}

Write-Host ""
Write-Host "== WSL ==" -ForegroundColor Cyan
Test-CommandAvailable wsl "WSL"

$wslStatus = & wsl --status 2>&1 | Out-String
if ($LASTEXITCODE -eq 0) {
    Pass "wsl --status responde"
} else {
    Fail "wsl --status falhou: $wslStatus"
}

$distros = & wsl -l -q 2>$null
if ($distros -match [regex]::Escape($WslDistro)) {
    Pass "distro $WslDistro instalada"
} else {
    Fail "distro $WslDistro nao encontrada"
}

$wslVersionOutput = & wsl -l -v 2>$null | Out-String
if ($wslVersionOutput -match $WslDistro -and $wslVersionOutput -match "\s2\s") {
    Pass "$WslDistro esta em WSL2"
} else {
    Fail "nao consegui confirmar $WslDistro em WSL2"
}

$wslConf = & wsl -d $WslDistro -- bash -lc "cat /etc/wsl.conf" 2>$null | Out-String
if ($LASTEXITCODE -eq 0 -and $wslConf -match "systemd=true") {
    Pass "WSL systemd configurado"
} else {
    Fail "WSL systemd nao confirmado"
}

if ($wslConf -match "appendWindowsPath=false") {
    Pass "WSL appendWindowsPath=false configurado"
} else {
    Fail "WSL appendWindowsPath=false nao confirmado"
}

$defaultUser = & wsl -d $WslDistro -- bash -lc "whoami" 2>$null | Out-String
if ($LASTEXITCODE -eq 0 -and $defaultUser.Trim() -and $defaultUser.Trim() -ne "root") {
    Pass "usuario default do WSL nao-root: $($defaultUser.Trim())"
} else {
    Fail "usuario default do WSL parece root ou nao respondeu"
}

$homePath = & wsl -d $WslDistro -- bash -lc 'printf "%s" "$HOME"' 2>$null | Out-String
$homePath = $homePath.Trim()
if ($LASTEXITCODE -eq 0 -and $homePath -match "^/home/[^/]+$") {
    Pass "HOME do WSL esta no filesystem Linux: $homePath"
} else {
    Fail "HOME do WSL fora do esperado: $homePath"
}

$pathHasWindowsMount = & wsl -d $WslDistro -- bash -lc 'case "$PATH" in *"/mnt/c/"*) exit 1 ;; *) exit 0 ;; esac' 2>$null
if ($LASTEXITCODE -eq 0) {
    Pass "PATH do WSL nao contem /mnt/c"
} else {
    Fail "PATH do WSL contem /mnt/c"
}

$sparkInWsl = & wsl -d $WslDistro -- bash -lc 'command -v spark-shell >/dev/null 2>&1 && test -f "$HOME/apps/spark/conf/spark-env.sh" && grep -q "java-11-openjdk" "$HOME/apps/spark/conf/spark-env.sh"' 2>$null
if ($LASTEXITCODE -eq 0) {
    Pass "Spark encontrado no WSL usando Java 11"
} elseif ($SkipSparkTools) {
    Skip "Spark no WSL pulado por parametro"
} else {
    Fail "Spark nao encontrado no WSL; rode o setup com -InstallSparkTools `$true"
}

$devPath = & wsl -d $WslDistro -- bash -lc 'printf "%s" "$HOME/dev"' 2>$null | Out-String
$devPath = $devPath.Trim()
if ($devPath -match "^/home/[^/]+/dev$") {
    Pass "pasta de projetos esperada no WSL: $devPath"
} else {
    Fail "pasta de projetos fora do esperado: $devPath"
}

Write-Host ""
Write-Host "== Configs geradas ==" -ForegroundColor Cyan
$ahkFile = Join-Path $env:USERPROFILE "dev-setup\windows\ahk\jal-hotkeys.ahk"
$glazeFile = Join-Path $env:USERPROFILE ".glzr\glazewm\config.yaml"

if (Test-Path $ahkFile) {
    Pass "AutoHotkey config existe"
} else {
    Fail "AutoHotkey config nao encontrada em $ahkFile"
}

if (Test-Path $glazeFile) {
    Pass "GlazeWM config existe"
} else {
    Skip "GlazeWM config nao encontrada em $glazeFile"
}

Write-Host ""
Write-Host "== Claude Code ==" -ForegroundColor Cyan
Test-CommandAvailable claude "Claude Code CLI"

$repoClaudeMd = Join-Path $PSScriptRoot "..\claude-code\CLAUDE.md"
$installedClaudeMd = Join-Path $env:USERPROFILE ".claude\CLAUDE.md"

if ((Test-Path $repoClaudeMd) -and (Test-Path $installedClaudeMd)) {
    $repoHash = (Get-FileHash $repoClaudeMd -Algorithm SHA256).Hash
    $installedHash = (Get-FileHash $installedClaudeMd -Algorithm SHA256).Hash
    if ($repoHash -eq $installedHash) {
        Pass "CLAUDE.md em %USERPROFILE%\.claude identico ao do repositorio"
    } else {
        Fail "CLAUDE.md em %USERPROFILE%\.claude diverge do repositorio"
    }
} else {
    Fail "CLAUDE.md nao encontrado em %USERPROFILE%\.claude ou no repositorio"
}

$installedHooksDir = Join-Path $env:USERPROFILE ".claude\hooks"
if (Test-Path $installedHooksDir) {
    Pass "diretorio de hooks existe em %USERPROFILE%\.claude\hooks"
} else {
    Fail "diretorio de hooks nao encontrado em %USERPROFILE%\.claude\hooks"
}

Write-Host ""
Write-Host "== Spark / Hadoop Windows ==" -ForegroundColor Cyan
if ($SkipSparkTools) {
    Skip "validacao de Spark/Hadoop Windows pulada por parametro"
} else {
    $sparkHome = [Environment]::GetEnvironmentVariable("SPARK_HOME", "Machine")
    if ($sparkHome -eq "C:\apps\spark") {
        Pass "SPARK_HOME do sistema configurado: $sparkHome"
    } else {
        Fail "SPARK_HOME do sistema fora do esperado: $sparkHome"
    }

    $sparkShell = "C:\apps\spark\bin\spark-shell.cmd"
    if (Test-Path $sparkShell) {
        Pass "spark-shell.cmd encontrado"
    } else {
        Fail "spark-shell.cmd nao encontrado em $sparkShell"
    }

    $hadoopHome = [Environment]::GetEnvironmentVariable("HADOOP_HOME", "Machine")
    if ($hadoopHome -eq "C:\apps\hadoop") {
        Pass "HADOOP_HOME do sistema configurado: $hadoopHome"
    } else {
        Fail "HADOOP_HOME do sistema fora do esperado: $hadoopHome"
    }

    $winutils = "C:\apps\hadoop\bin\winutils.exe"
    $hadoopDll = "C:\apps\hadoop\bin\hadoop.dll"
    if (Test-Path $winutils) {
        Pass "winutils.exe encontrado"
    } else {
        Fail "winutils.exe nao encontrado em $winutils"
    }

    if (Test-Path $hadoopDll) {
        Pass "hadoop.dll encontrado"
    } else {
        Fail "hadoop.dll nao encontrado em $hadoopDll"
    }

    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    if ($machinePath -match [regex]::Escape("%SPARK_HOME%\bin")) {
        Pass "PATH do sistema contem %SPARK_HOME%\bin"
    } else {
        Fail "PATH do sistema nao contem %SPARK_HOME%\bin"
    }

    if ($machinePath -match [regex]::Escape("%HADOOP_HOME%\bin")) {
        Pass "PATH do sistema contem %HADOOP_HOME%\bin"
    } else {
        Fail "PATH do sistema nao contem %HADOOP_HOME%\bin"
    }
}

Write-Host ""
Write-Host "Resultado: $Passed ok, $Failed fail, $Skipped skip"

if ($Failed -gt 0) {
    exit 1
}
