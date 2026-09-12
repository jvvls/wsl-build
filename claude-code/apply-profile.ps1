# claude-code/apply-profile.ps1
# Aplica o modulo claude-code/ em %USERPROFILE%\.claude. Idempotente. Nunca lanca
# erro terminante: cada etapa roda dentro de Invoke-ProfileStep, que captura
# excecoes e emite warning; o script nunca sai com exit code != 0.

$ErrorActionPreference = "Continue"

$ModuleDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ClaudeHome = Join-Path $env:USERPROFILE ".claude"
$BackupDir = Join-Path $ClaudeHome "backups"

function Write-ProfileLog {
    param([string]$Message)
    Write-Host "`n[claude-code-profile] $Message" -ForegroundColor Gray
}

function Write-ProfileWarn {
    param([string]$Message)
    Write-Warning "[claude-code-profile] $Message"
}

function Invoke-ProfileStep {
    param(
        [string]$Name,
        [scriptblock]$Block
    )

    try {
        & $Block
    } catch {
        Write-ProfileWarn "$Name falhou: $($_.Exception.Message)"
    }
}

function Copy-ClaudeMd {
    New-Item -ItemType Directory -Force -Path $ClaudeHome -ErrorAction Stop | Out-Null
    Copy-Item -Path (Join-Path $ModuleDir "CLAUDE.md") -Destination (Join-Path $ClaudeHome "CLAUDE.md") -Force -ErrorAction Stop
}

function Copy-Hooks {
    $targetHooks = Join-Path $ClaudeHome "hooks"
    New-Item -ItemType Directory -Force -Path $targetHooks -ErrorAction Stop | Out-Null
    Copy-Item -Path (Join-Path $ModuleDir "hooks\*") -Destination $targetHooks -Force -ErrorAction Stop
}

function Backup-Settings {
    $target = Join-Path $ClaudeHome "settings.json"
    if (Test-Path $target) {
        New-Item -ItemType Directory -Force -Path $BackupDir -ErrorAction Stop | Out-Null
        $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        Copy-Item -Path $target -Destination (Join-Path $BackupDir "settings.json.backup.$stamp") -Force -ErrorAction Stop
    }
}

function Get-ResolvedClaudeHomePath {
    return ($ClaudeHome -replace '\\', '/')
}

function Get-ResolvedNodeBin {
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd) {
        return ($cmd.Source -replace '\\', '/')
    }
    Write-ProfileWarn "node nao encontrado no PATH; {{NODE_BIN}} sera resolvido para 'node'"
    return "node"
}

function Merge-Hashtable {
    param(
        [hashtable]$Existing,
        [hashtable]$Template
    )

    foreach ($key in $Template.Keys) {
        if ($Existing.ContainsKey($key) -and $Existing[$key] -is [hashtable] -and $Template[$key] -is [hashtable]) {
            $Existing[$key] = Merge-Hashtable -Existing $Existing[$key] -Template $Template[$key]
        } else {
            $Existing[$key] = $Template[$key]
        }
    }

    return $Existing
}

function Apply-Settings {
    $templatePath = Join-Path $ModuleDir "settings.template.json"
    if (-not (Test-Path $templatePath)) {
        Write-ProfileWarn "settings.template.json nao encontrado em $ModuleDir"
        return
    }

    $nodeBin = Get-ResolvedNodeBin
    $claudeHomePath = Get-ResolvedClaudeHomePath

    $rendered = (Get-Content -Path $templatePath -Raw) `
        -replace [regex]::Escape("{{NODE_BIN}}"), $nodeBin `
        -replace [regex]::Escape("{{CLAUDE_HOME}}"), $claudeHomePath

    try {
        $templateData = $rendered | ConvertFrom-Json -AsHashtable
    } catch {
        Write-ProfileWarn "settings.template.json renderizado nao e JSON valido; settings.json nao foi alterado"
        return
    }

    $target = Join-Path $ClaudeHome "settings.json"
    $existing = @{}
    if (Test-Path $target) {
        try {
            $existing = Get-Content -Path $target -Raw | ConvertFrom-Json -AsHashtable
        } catch {
            Write-ProfileWarn "settings.json existente nao e JSON valido; sera substituido pelo template"
            $existing = @{}
        }
    }

    Backup-Settings

    $existing = Merge-Hashtable -Existing $existing -Template $templateData

    New-Item -ItemType Directory -Force -Path $ClaudeHome -ErrorAction Stop | Out-Null
    ($existing | ConvertTo-Json -Depth 20) | Set-Content -Path $target -Encoding utf8 -ErrorAction Stop
}

function Test-MarketplaceInstalled {
    param([string]$Id)
    $known = Join-Path $ClaudeHome "plugins\known_marketplaces.json"
    if (-not (Test-Path $known)) { return $false }
    try {
        $data = Get-Content -Path $known -Raw | ConvertFrom-Json -AsHashtable
        return $data.ContainsKey($Id)
    } catch {
        return $false
    }
}

function Test-PluginInstalled {
    param([string]$Id)
    $installed = Join-Path $ClaudeHome "plugins\installed_plugins.json"
    if (-not (Test-Path $installed)) { return $false }
    try {
        $data = Get-Content -Path $installed -Raw | ConvertFrom-Json -AsHashtable
        return $data.plugins.ContainsKey($Id)
    } catch {
        return $false
    }
}

function Install-ClaudeCli {
    $claudeCmd = Get-Command claude -ErrorAction SilentlyContinue

    if ($claudeCmd) {
        Write-ProfileLog "Claude Code CLI ja instalado; garantindo canal stable..."
        try {
            & claude install stable
            if ($LASTEXITCODE -ne 0) { Write-ProfileWarn "Falhou garantir canal stable do Claude Code CLI (exit $LASTEXITCODE)" }
        } catch {
            Write-ProfileWarn "Falha ao garantir canal stable do Claude Code CLI: $($_.Exception.Message)"
        }
    } else {
        Write-ProfileLog "Instalando Claude Code CLI (canal stable)..."
        try {
            $installScript = Invoke-RestMethod "https://claude.ai/install.ps1"
            & ([scriptblock]::Create($installScript)) -Target stable
        } catch {
            Write-ProfileWarn "Falha ao instalar Claude Code CLI: $($_.Exception.Message)"
            return
        }

        $env:PATH = (Join-Path $env:USERPROFILE ".local\bin") + ";" + $env:PATH
    }

    $claudeCmd = Get-Command claude -ErrorAction SilentlyContinue
    if ($claudeCmd) {
        Write-ProfileLog "Claude Code CLI disponivel em $($claudeCmd.Source)"
    } else {
        Write-ProfileWarn "Claude Code CLI nao ficou disponivel no PATH apos a instalacao"
    }
}

function Apply-PluginsManifest {
    $claudeCmd = Get-Command claude -ErrorAction SilentlyContinue
    if (-not $claudeCmd) {
        Write-ProfileWarn "CLI 'claude' nao encontrada no PATH; pulando marketplaces/plugins"
        return
    }

    $manifestPath = Join-Path $ModuleDir "plugins.manifest"
    if (-not (Test-Path $manifestPath)) {
        Write-ProfileWarn "plugins.manifest nao encontrado em $ModuleDir"
        return
    }

    foreach ($line in Get-Content -Path $manifestPath) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith("#")) { continue }
        $fields = $line -split "`t"
        $kind = $fields[0]

        if ($kind -eq "marketplace") {
            $id = $fields[1]
            $url = $fields[2]
            if (Test-MarketplaceInstalled $id) {
                Write-ProfileLog "Marketplace ja presente: $id"
            } else {
                Invoke-ProfileStep "Adicionar marketplace $id" {
                    & claude plugin marketplace add $url
                    if ($LASTEXITCODE -ne 0) { Write-ProfileWarn "Falhou adicionar marketplace $id" }
                }
            }
        } elseif ($kind -eq "plugin") {
            $id = $fields[1]
            if (Test-PluginInstalled $id) {
                Write-ProfileLog "Plugin ja instalado: $id"
            } else {
                Invoke-ProfileStep "Instalar plugin $id" {
                    & claude plugin install $id
                    if ($LASTEXITCODE -ne 0) { Write-ProfileWarn "Falhou instalar plugin $id" }
                }
            }
        }
    }
}

Write-ProfileLog "Aplicando perfil Claude Code em $ClaudeHome"
Invoke-ProfileStep "Copiar CLAUDE.md" { Copy-ClaudeMd }
Invoke-ProfileStep "Copiar hooks" { Copy-Hooks }
Invoke-ProfileStep "Aplicar settings.json" { Apply-Settings }
Invoke-ProfileStep "Instalar/atualizar Claude Code CLI" { Install-ClaudeCli }
Invoke-ProfileStep "Aplicar plugins.manifest" { Apply-PluginsManifest }
Write-ProfileLog "Perfil Claude Code aplicado."
