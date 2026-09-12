# Windows dev runtimes, Oh My Posh e debloat revisado — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fazer do `windows/setp-windows.ps1` o instalador do ambiente de dev geral (Java 21, Node, Python, Go), com Oh My Posh no PowerShell e um bloco de debloat sem duplicidade entre `Apply-ManualSafeDebloat` e `Apply-Win11DebloatSafeFlags`, terminando com a chamada ao futuro applier do perfil Claude Code.

**Architecture:** Mudanças aditivas dentro do arquivo único `windows/setp-windows.ps1` (não há novos arquivos PowerShell): um novo bloco de pacotes de runtimes gated por `-InstallDevRuntimes`, uma nova função `Configure-OhMyPosh` que escreve um bloco idempotente nos profiles do PowerShell, edição in-place das duas funções de debloat existentes para remover duplicidade, e uma chamada `Invoke-Safely` ao script externo `claude-code/apply-profile.ps1` (produzido por outro plano, em paralelo). Testes vivem em `tests/smoke.sh` (grep estático, roda em qualquer SO) e `tests/validate-windows.ps1` (checagem em runtime, só roda de verdade numa máquina Windows).

**Tech Stack:** PowerShell 5.1/7 (`windows/setp-windows.ps1`), Bash (`tests/smoke.sh`), winget.

**Spec:** `docs/superpowers/specs/2026-09-11-windows-wsl-role-split-design.md`

## Global Constraints

- Mudanças são **aditivas**: nada do que já existe em `windows/setp-windows.ps1` é removido, exceto a duplicidade de debloat entre `Apply-ManualSafeDebloat` e `Apply-Win11DebloatSafeFlags` (única exceção explícita da spec).
- Toda instalação nova usa `Invoke-Safely` (padrão já existente no arquivo) para não abortar o setup inteiro se uma etapa falhar.
- Decisão do dono do repo (fora da spec original, fechada nesta conversa): **WSL fica só com Java 11** (outro plano cuida disso) e **Windows fica só com Java 21** — nenhum JDK 11/17 deve sobrar instalado via winget no Windows depois deste plano.
- `-OhMyPoshTheme`: parâmetro string com valor padrão razoável (não pode ficar sem default).
- Debloat: cada tweak deve existir em exatamente um dos dois blocos (`Apply-ManualSafeDebloat` ou `Apply-Win11DebloatSafeFlags`), nunca nos dois.
- URL do Win11Debloat deve ser pinada a uma tag/commit específico do repositório `Raphire/Win11Debloat`, não mais `https://debloat.raphi.re/` (que sempre aponta para o `latest`).
- Se a chamada ao applier do Claude Code falhar, o restante do setup não deve ser abortado — mesmo padrão `Invoke-Safely`/erro não fatal do resto do script.
- Repositório é público (`wsl-build`): nenhum segredo/token/credencial pode entrar em nenhum arquivo tocado por este plano.

---

## Nota sobre execução dos testes

Este repositório é desenvolvido em WSL/Linux, mas `windows/setp-windows.ps1` só roda de verdade em Windows. Por isso, o ciclo TDD de cada tarefa usa `tests/smoke.sh` (grep estático sobre o conteúdo do script + parse de sintaxe via `pwsh` se disponível) como "teste que falha depois passa" — é isso que dá pra rodar aqui. As extensões de `tests/validate-windows.ps1` são o deliverable de verificação em runtime real; elas só podem ser exercitadas na "Rollout / validação antes da formatação real" (VM ou Windows Sandbox), conforme a spec já prevê. Cada tarefa abaixo deixa isso explícito.

---

### Task 1: Dev runtimes (Java 21 no Windows) + `-InstallDevRuntimes`

**Files:**
- Modify: `windows/setp-windows.ps1:5-19` (bloco `param()`)
- Modify: `windows/setp-windows.ps1:450-521` (`Install-Packages`)
- Modify: `tests/validate-windows.ps1` (novo bloco `== Java runtime ==` + novo switch `-SkipDevRuntimes`)
- Modify: `tests/smoke.sh` (novas asserções)
- Modify: `README.md:186` (nova linha de parâmetro)

**Interfaces:**
- Consumes: `Install-WingetPackage -Name <string> -Ids <string[]> -Silent <bool>` (já existe, `windows/setp-windows.ps1:373`).
- Produces: parâmetro `[bool]$InstallDevRuntimes = $true` (usado só dentro deste arquivo, nenhuma outra task/plano depende dele).

- [ ] **Step 1: Escrever asserção que falha em `tests/smoke.sh`**

Adicione, depois da linha `assert_file_contains "$WINDOWS_PS1" 'Assert-NativeSuccess' ...` (a última asserção sobre `$WINDOWS_PS1` do bloco original):

```bash
assert_file_contains "$WINDOWS_PS1" '[bool]$InstallDevRuntimes = $true' "Windows tem parametro InstallDevRuntimes"
assert_file_contains "$WINDOWS_PS1" 'Temurin.21.JDK' "Windows instala Temurin JDK 21"
assert_file_not_contains "$WINDOWS_PS1" 'Temurin.11.JDK' "Windows nao instala mais Temurin JDK 11"
assert_file_not_contains "$WINDOWS_PS1" 'Temurin.17.JDK' "Windows nao instala mais Temurin JDK 17"
```

Como `assert_file_not_contains` ainda não existe, adicione-o junto de `assert_file_contains`/`assert_file_matches` (topo do arquivo, depois de `assert_file_matches`):

```bash
assert_file_not_contains() {
  local file="$1"
  local pattern="$2"
  local message="$3"

  if grep -qF -- "$pattern" "$file"; then
    fail "$message"
  else
    ok "$message"
  fi
}
```

- [ ] **Step 2: Rodar `tests/smoke.sh` e confirmar que falha**

Run: `bash tests/smoke.sh`
Expected: FAIL em `Windows tem parametro InstallDevRuntimes` (o parâmetro ainda não existe) — o script para no primeiro `fail`.

- [ ] **Step 3: Adicionar o parâmetro `-InstallDevRuntimes`**

Em `windows/setp-windows.ps1`, no bloco `param()` (linhas 5-19), adicione a nova linha logo depois de `[bool]$InstallDevGuiApps = $true,`:

```powershell
param(
    [string]$WslDistro = "Ubuntu",
    [string]$WslSetupUrl = "https://raw.githubusercontent.com/jvvls/wsl-build/main/install.sh",
    [string]$DotfilesRepo = "",
    [bool]$UseWin11Debloat = $true,
    [object]$InstallNvidiaTools = $null,
    [bool]$InstallGamingApps = $true,
    [bool]$InstallDevGuiApps = $true,
    [bool]$InstallDevRuntimes = $true,
    [bool]$InstallWindowManager = $true,
    [bool]$InstallSparkTools = $true,
    [object]$ConfigureWsl = $null,
    [bool]$RemoveOneDrive = $false,
    [bool]$AutoReboot = $false,
    [switch]$ContinueAfterReboot
)
```

- [ ] **Step 4: Mover Node/Go/Python para o novo bloco e trocar JDK 11+17 por JDK 21**

Em `Install-Packages` (linhas 450-521), substitua o bloco `if ($InstallDevGuiApps) { ... }` (linhas 471-483) por:

```powershell
    if ($InstallDevGuiApps) {
        $packages += @(
            @{ Name = "VS Code"; Ids = @("Microsoft.VisualStudioCode"); Silent = $true },
            @{ Name = "Docker Desktop"; Ids = @("Docker.DockerDesktop"); Silent = $true },
            @{ Name = "DBeaver Community"; Ids = @("DBeaver.DBeaver.Community"); Silent = $true },
            @{ Name = "MongoDB Compass"; Ids = @("MongoDB.Compass.Full"); Silent = $true }
        )
    }

    if ($InstallDevRuntimes) {
        $packages += @(
            @{ Name = "Node.js LTS"; Ids = @("OpenJS.NodeJS.LTS"); Silent = $true },
            @{ Name = "Go"; Ids = @("GoLang.Go"); Silent = $true },
            @{ Name = "Python 3.12"; Ids = @("Python.Python.3.12"); Silent = $true },
            @{ Name = "Temurin JDK 21"; Ids = @("EclipseAdoptium.Temurin.21.JDK"); Silent = $true }
        )
    }
```

(`Node.js LTS`, `Go` e `Python 3.12` saem de dentro do `if ($InstallDevGuiApps)` e vão para o novo `if ($InstallDevRuntimes)`; `Temurin JDK 11` e `Temurin JDK 17` são removidos e substituídos por `Temurin JDK 21` no novo bloco.)

- [ ] **Step 5: Rodar `tests/smoke.sh` e confirmar que passa**

Run: `bash tests/smoke.sh`
Expected: PASS em todas as quatro novas asserções (e nas antigas, que continuam intactas).

- [ ] **Step 6: Extender `tests/validate-windows.ps1` (deliverable, roda só em Windows real)**

Adicione, depois do bloco `== Apps Winget ==` (depois da linha `Test-WingetPackage "GlazeWM" ...`):

```powershell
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
```

E adicione o parâmetro `-SkipDevRuntimes` ao `param()` do topo do arquivo (mesmo padrão de `-SkipSparkTools`):

```powershell
param(
    [string]$WslDistro = "Ubuntu",
    [switch]$RequireNvidiaTools,
    [switch]$SkipSparkTools,
    [switch]$SkipDevRuntimes
)
```

- [ ] **Step 7: Documentar no README**

Em `README.md`, depois da linha 186 (`- \`-InstallDevGuiApps $false\`: pula apps graficos de desenvolvimento`), adicione:

```markdown
- `-InstallDevRuntimes $false`: pula Java 21, Node.js, Python e Go (o Windows deixa de ser o ambiente de dev geral)
```

Adicione também em `tests/smoke.sh`, junto das asserções de README já existentes (perto da linha 106):

```bash
assert_file_contains "$README" '-InstallDevRuntimes $false' "README documenta parametro InstallDevRuntimes"
```

- [ ] **Step 8: Rodar `tests/smoke.sh` de novo e commitar**

Run: `bash tests/smoke.sh`
Expected: PASS em tudo.

```bash
git add windows/setp-windows.ps1 tests/smoke.sh tests/validate-windows.ps1 README.md
git commit --no-gpg-sign -m "feat(windows): adiciona -InstallDevRuntimes com Java 21, remove JDK 11/17

- windows/setp-windows.ps1 ganha bloco de dev runtimes (Java 21, Node, Python, Go) separado de InstallDevGuiApps
- Temurin JDK 11 e JDK 17 saem do winget do Windows; so JDK 21 fica
- tests/validate-windows.ps1 e tests/smoke.sh cobrem o novo bloco

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

### Task 2: Oh My Posh

**Files:**
- Modify: `windows/setp-windows.ps1:5-19` (bloco `param()`)
- Modify: `windows/setp-windows.ps1` (nova função `Set-ProfileBlock` + nova função `Configure-OhMyPosh`, e uma entrada em `Install-Packages`)
- Modify: `windows/setp-windows.ps1:1227-1268` (fluxo principal — chamar `Configure-OhMyPosh`)
- Modify: `tests/validate-windows.ps1`, `tests/smoke.sh`, `README.md`

**Interfaces:**
- Consumes: `Invoke-Safely` (já existe), `Install-WingetPackage` (já existe).
- Produces: `[bool]$InstallOhMyPosh = $true`, `[string]$OhMyPoshTheme = "jandedobbeleer"`, função `Set-ProfileBlock -ProfilePath <string> -Marker <string> -Content <string>` (idempotente — nenhuma outra task deste plano depende dela, mas é reaproveitável se um plano futuro precisar editar profiles do PowerShell).

- [ ] **Step 1: Escrever asserções que falham em `tests/smoke.sh`**

```bash
assert_file_contains "$WINDOWS_PS1" '[bool]$InstallOhMyPosh = $true' "Windows tem parametro InstallOhMyPosh"
assert_file_contains "$WINDOWS_PS1" '[string]$OhMyPoshTheme = "jandedobbeleer"' "Windows tem parametro OhMyPoshTheme com default"
assert_file_contains "$WINDOWS_PS1" 'function Set-ProfileBlock' "Windows tem funcao idempotente para editar profile do PowerShell"
assert_file_contains "$WINDOWS_PS1" 'function Configure-OhMyPosh' "Windows tem funcao Configure-OhMyPosh"
assert_file_contains "$WINDOWS_PS1" 'JanDeDobbeleer.OhMyPosh' "Windows instala Oh My Posh via winget"
assert_file_contains "$WINDOWS_PS1" 'oh-my-posh init pwsh' "Windows inicializa Oh My Posh no profile do PowerShell"
```

- [ ] **Step 2: Rodar `tests/smoke.sh` e confirmar que falha**

Run: `bash tests/smoke.sh`
Expected: FAIL em `Windows tem parametro InstallOhMyPosh`.

- [ ] **Step 3: Adicionar parâmetros**

No `param()` (resultado do Step 3 da Task 1), adicione `-InstallOhMyPosh` e `-OhMyPoshTheme` logo depois de `[bool]$InstallDevRuntimes = $true,`:

```powershell
param(
    [string]$WslDistro = "Ubuntu",
    [string]$WslSetupUrl = "https://raw.githubusercontent.com/jvvls/wsl-build/main/install.sh",
    [string]$DotfilesRepo = "",
    [bool]$UseWin11Debloat = $true,
    [object]$InstallNvidiaTools = $null,
    [bool]$InstallGamingApps = $true,
    [bool]$InstallDevGuiApps = $true,
    [bool]$InstallDevRuntimes = $true,
    [bool]$InstallOhMyPosh = $true,
    [string]$OhMyPoshTheme = "jandedobbeleer",
    [bool]$InstallWindowManager = $true,
    [bool]$InstallSparkTools = $true,
    [object]$ConfigureWsl = $null,
    [bool]$RemoveOneDrive = $false,
    [bool]$AutoReboot = $false,
    [switch]$ContinueAfterReboot
)
```

- [ ] **Step 4: Adicionar o pacote Oh My Posh em `Install-Packages`**

Depois do bloco `if ($InstallDevRuntimes) { ... }` criado na Task 1, adicione:

```powershell
    if ($InstallOhMyPosh) {
        $packages += @(
            @{ Name = "Oh My Posh"; Ids = @("JanDeDobbeleer.OhMyPosh"); Silent = $true }
        )
    }
```

- [ ] **Step 5: Criar `Set-ProfileBlock` (equivalente PowerShell de `append_shell_block`/`upsert_shell_block`)**

Adicione esta função logo depois de `Install-WingetPackage` (depois da linha 436, antes de `function Create-RestorePointSafe`):

```powershell
function Set-ProfileBlock {
    param(
        [string]$ProfilePath,
        [string]$Marker,
        [string]$Content
    )

    $profileDir = Split-Path -Parent $ProfilePath
    if (-not (Test-Path $profileDir)) {
        New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
    }
    if (-not (Test-Path $ProfilePath)) {
        New-Item -ItemType File -Force -Path $ProfilePath | Out-Null
    }

    $existing = Get-Content -Path $ProfilePath -Raw -ErrorAction SilentlyContinue
    if ($null -eq $existing) { $existing = "" }

    $startMarker = "# >>> $Marker"
    $endMarker = "# <<< $Marker"

    if ($existing -match [regex]::Escape($startMarker)) {
        $pattern = "(?s)" + [regex]::Escape($startMarker) + ".*?" + [regex]::Escape($endMarker)
        $replacement = "$startMarker`n$Content`n$endMarker"
        $updated = [regex]::Replace($existing, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $replacement })
        Set-Content -Path $ProfilePath -Value $updated -Encoding UTF8 -NoNewline
    } else {
        Add-Content -Path $ProfilePath -Value "`n$startMarker`n$Content`n$endMarker`n" -Encoding UTF8
    }
}
```

- [ ] **Step 6: Criar `Configure-OhMyPosh`**

Adicione logo depois de `Set-ProfileBlock`:

```powershell
function Configure-OhMyPosh {
    if (-not $InstallOhMyPosh) {
        Write-Warn "Oh My Posh desativado por parametro."
        return
    }

    Write-Section "Configurando Oh My Posh"

    $ohMyPoshLine = "oh-my-posh init pwsh --config `"`$env:POSH_THEMES_PATH\$OhMyPoshTheme.omp.json`" | Invoke-Expression"

    $pwshProfile = Join-Path $env:USERPROFILE "Documents\PowerShell\Microsoft.PowerShell_profile.ps1"
    $winPsProfile = Join-Path $env:USERPROFILE "Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1"

    Set-ProfileBlock -ProfilePath $pwshProfile -Marker "JAL DEV SETUP - OH MY POSH" -Content $ohMyPoshLine
    Set-ProfileBlock -ProfilePath $winPsProfile -Marker "JAL DEV SETUP - OH MY POSH" -Content $ohMyPoshLine

    Write-Ok "Oh My Posh configurado com tema '$OhMyPoshTheme' em $pwshProfile e $winPsProfile"
}
```

Note que `` `$env:POSH_THEMES_PATH `` fica escapado (literal no arquivo de profile, resolvido só quando o profile carregar), enquanto `$OhMyPoshTheme` é interpolado agora — mesmo padrão usado em `install_java_jdks` (`install.sh:462-469`) para `$JAVA_11_HOME` (interpolado) vs `\$JAVA_HOME` (escapado).

- [ ] **Step 7: Chamar `Configure-OhMyPosh` no fluxo principal**

No final do arquivo (linhas 1227-1268), insira a chamada depois de `Apply-Win11DebloatSafeFlags` e antes de `Configure-Git` — respeitando a ordem "debloat revisado → Oh My Posh → keybinds/GlazeWM" da seção "Fluxo de execução" da spec:

```powershell
Create-RestorePointSafe

if (-not (Ensure-Winget)) {
    Stop-Transcript | Out-Null
    exit 1
}

Resolve-OptionalInstallChoices
Install-Packages
Install-SparkWinutils
Apply-ManualSafeDebloat
Apply-Win11DebloatSafeFlags
Configure-OhMyPosh
Configure-Git
Clone-Dotfiles
Configure-AutoHotkey
Configure-GlazeWM
Enable-WslFeatures
```

(As linhas depois de `Enable-WslFeatures` até o fim do arquivo não mudam nesta task.)

- [ ] **Step 8: Rodar `tests/smoke.sh` e confirmar que passa**

Run: `bash tests/smoke.sh`
Expected: PASS em todas as novas asserções.

- [ ] **Step 9: Extender `tests/validate-windows.ps1` (deliverable, roda só em Windows real)**

Adicione, depois do bloco `== Dev runtimes ==` da Task 1:

```powershell
Write-Host ""
Write-Host "== Oh My Posh ==" -ForegroundColor Cyan
Test-WingetPackage "Oh My Posh" @("JanDeDobbeleer.OhMyPosh") $false

$pwshProfile = Join-Path $env:USERPROFILE "Documents\PowerShell\Microsoft.PowerShell_profile.ps1"
if ((Test-Path $pwshProfile) -and ((Get-Content $pwshProfile -Raw) -match "oh-my-posh init pwsh")) {
    Pass "Oh My Posh presente no profile do PowerShell 7"
} else {
    Fail "Oh My Posh nao encontrado no profile do PowerShell 7: $pwshProfile"
}
```

- [ ] **Step 10: Documentar no README**

Depois da linha adicionada na Task 1 (`-InstallDevRuntimes $false: ...`), adicione:

```markdown
- `-InstallOhMyPosh $false`: pula Oh My Posh no PowerShell
- `-OhMyPoshTheme <nome>`: troca o tema do Oh My Posh (default `jandedobbeleer`)
```

E em `tests/smoke.sh`:

```bash
assert_file_contains "$README" '-InstallOhMyPosh $false' "README documenta parametro InstallOhMyPosh"
```

- [ ] **Step 11: Rodar `tests/smoke.sh` de novo e commitar**

Run: `bash tests/smoke.sh`
Expected: PASS em tudo.

```bash
git add windows/setp-windows.ps1 tests/smoke.sh tests/validate-windows.ps1 README.md
git commit --no-gpg-sign -m "feat(windows): adiciona Oh My Posh ao PowerShell

- nova funcao Set-ProfileBlock (idempotente, mesmo espirito de upsert_shell_block do install.sh)
- Configure-OhMyPosh instala via winget e inicializa nos profiles pwsh e Windows PowerShell
- tests/validate-windows.ps1 e tests/smoke.sh cobrem a nova etapa

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

### Task 3: Debloat sem duplicidade + versão pinada do Win11Debloat

**Files:**
- Modify: `windows/setp-windows.ps1:640-771` (`Apply-ManualSafeDebloat` e `Apply-Win11DebloatSafeFlags`)
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: nenhuma (edita só o corpo das duas funções, assinatura não muda).
- Produces: nenhuma nova interface — resultado é as duas funções sem sobreposição de tweaks.

**Auditoria (decisão registrada, aplique como está):**

`Apply-Win11DebloatSafeFlags` já cobre, via flag do script de terceiro, os seguintes tweaks que `Apply-ManualSafeDebloat` também fazia via registry direto:

| Tweak | Fica em | Sai de |
|---|---|---|
| Copilot desativado | `-DisableCopilot` (Win11Debloat) | `Set-Dword ...WindowsCopilot TurnOffWindowsCopilot` (Manual, HKCU e HKLM) |
| Bing search | `-DisableBing` (Win11Debloat) | `Set-Dword ...Search BingSearchEnabled 0` (Manual) |
| Sugestões/conteúdo patrocinado | `-DisableSuggestions` (Win11Debloat) | as 7 chaves `ContentDeliveryManager Subscribed-Content-*`/`SilentInstalledAppsEnabled`/`SystemPaneSuggestionsEnabled`/`OemPreInstalledAppsEnabled`/`PreInstalledAppsEnabled`/`ContentDeliveryAllowed` (Manual) |
| Aceleração do mouse | `-DisableMouseAcceleration` (Win11Debloat) | `Set-StringValue "HKCU:\Control Panel\Mouse" MouseSpeed/MouseThreshold1/MouseThreshold2` (Manual) |
| Task View / Chat / busca na taskbar | `-HideTaskview`/`-HideChat`/`-HideSearchTb` (Win11Debloat) | `ShowTaskViewButton`/`TaskbarDa`/`TaskbarMn`/`SearchboxTaskbarMode` (Manual) |
| Extensões visíveis / pastas ocultas / Explorer abre em "Este PC" | `-ShowHiddenFolders`/`-ShowKnownFileExt`/`-ExplorerToThisPC` (Win11Debloat) | `Hidden`/`HideFileExt`/`LaunchTo` (Manual) |
| Fast Startup | `-DisableFastStartup` (Win11Debloat) | `Set-Dword ...Power HiberbootEnabled 0` (Manual) |

Ficam só em `Apply-ManualSafeDebloat` (sem equivalente nas flags do Win11Debloat usadas): remoção de Appx bloatware (`Remove-BloatAppx`), remoção do OneDrive, `DisableWindowsConsumerFeatures` (política distinta de `-DisableSuggestions`), tema escuro (`AppsUseLightTheme`/`SystemUsesLightTheme`), e desabilitar apps de startup (`StartupApproved\Run`).

- [ ] **Step 1: Escrever asserções que falham em `tests/smoke.sh`**

```bash
assert_file_not_contains "$WINDOWS_PS1" 'TurnOffWindowsCopilot' "Apply-ManualSafeDebloat nao duplica desativacao do Copilot"
assert_file_not_contains "$WINDOWS_PS1" 'BingSearchEnabled' "Apply-ManualSafeDebloat nao duplica desativacao do Bing"
assert_file_not_contains "$WINDOWS_PS1" 'SubscribedContent-338388Enabled' "Apply-ManualSafeDebloat nao duplica bloqueio de sugestoes"
assert_file_not_contains "$WINDOWS_PS1" 'MouseThreshold1' "Apply-ManualSafeDebloat nao duplica aceleracao do mouse"
assert_file_not_contains "$WINDOWS_PS1" 'TaskbarDa' "Apply-ManualSafeDebloat nao duplica ajustes de taskbar"
assert_file_not_contains "$WINDOWS_PS1" 'HiberbootEnabled' "Apply-ManualSafeDebloat nao duplica Fast Startup"
assert_file_contains "$WINDOWS_PS1" 'DisableWindowsConsumerFeatures' "Apply-ManualSafeDebloat mantem DisableWindowsConsumerFeatures"
assert_file_contains "$WINDOWS_PS1" 'raw.githubusercontent.com/Raphire/Win11Debloat' "Windows usa URL pinada do Win11Debloat"
assert_file_not_contains "$WINDOWS_PS1" 'debloat.raphi.re' "Windows nao usa mais o redirect debloat.raphi.re"
```

- [ ] **Step 2: Rodar `tests/smoke.sh` e confirmar que falha**

Run: `bash tests/smoke.sh`
Expected: FAIL nas asserções `assert_file_not_contains` (as chaves duplicadas ainda estão lá) e na asserção da URL pinada.

- [ ] **Step 3: Remover os tweaks duplicados de `Apply-ManualSafeDebloat`**

Reescreva o corpo de `Apply-ManualSafeDebloat` (linhas 640-717) para:

```powershell
function Apply-ManualSafeDebloat {
    Write-Section "Aplicando debloat conservador manual"

    $bloatApps = @(
        "Microsoft.BingNews",
        "Microsoft.BingWeather",
        "Microsoft.GetHelp",
        "Microsoft.Getstarted",
        "Microsoft.MicrosoftSolitaireCollection",
        "Microsoft.People",
        "Microsoft.PowerAutomateDesktop",
        "Microsoft.Todos",
        "Microsoft.WindowsFeedbackHub",
        "Microsoft.ZuneMusic",
        "Microsoft.ZuneVideo",
        "Microsoft.Clipchamp",
        "MicrosoftTeams",
        "MSTeams",
        "Microsoft.OutlookForWindows",
        "Microsoft.MicrosoftOfficeHub",
        "Microsoft.Copilot"
    )

    Remove-BloatAppx -Patterns $bloatApps

    if ($RemoveOneDrive) {
        Invoke-Safely "Remover OneDrive" {
            taskkill /f /im OneDrive.exe 2>$null
            $oneDriveSetup1 = "$env:SystemRoot\System32\OneDriveSetup.exe"
            $oneDriveSetup2 = "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"

            if (Test-Path $oneDriveSetup1) { & $oneDriveSetup1 /uninstall }
            if (Test-Path $oneDriveSetup2) { & $oneDriveSetup2 /uninstall }
        }
    } else {
        Write-Warn "OneDrive não foi removido por padrão para evitar perda/confusão com pastas sincronizadas."
    }

    Set-Dword "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent" "DisableWindowsConsumerFeatures" 1

    Set-Dword "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" "AppsUseLightTheme" 0
    Set-Dword "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" "SystemUsesLightTheme" 0

    Invoke-Safely "Desabilitar apps de startup comuns" {
        reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" /f | Out-Null
    }

    Write-Ok "Debloat manual aplicado."
}
```

(Removidos: bloco `WindowsCopilot` HKCU/HKLM, chaves `ContentDeliveryManager` de sugestões, chaves `Search` de Bing/Cortana, chaves de taskbar/Explorer `ShowTaskViewButton`/`TaskbarDa`/`TaskbarMn`/`SearchboxTaskbarMode`/`Hidden`/`HideFileExt`/`LaunchTo`, chaves de mouse `MouseSpeed`/`MouseThreshold1`/`MouseThreshold2`, e `HiberbootEnabled`. Mantidos: Appx removal, OneDrive, `DisableWindowsConsumerFeatures`, tema escuro, startup apps.)

- [ ] **Step 4: Pinar a versão do Win11Debloat**

Resolva a tag mais recente do repositório real (rode isto localmente e anote o valor de `tag_name` retornado):

```bash
curl -s https://api.github.com/repos/Raphire/Win11Debloat/releases/latest | grep '"tag_name"'
```

Use o valor retornado (formato `vX.Y.Z`) para montar a URL pinada. Substitua o corpo de `Apply-Win11DebloatSafeFlags` (linhas 719-771), trocando só o `Invoke-Safely` final — o resto da função (guard `$UseWin11Debloat`, `Write-Section`, array `$flags`) não muda:

```powershell
    Invoke-Safely "Executar Win11Debloat via GitHub (versao pinada)" {
        $win11DebloatVersion = "v3.6"
        $win11DebloatUrl = "https://raw.githubusercontent.com/Raphire/Win11Debloat/$win11DebloatVersion/Win11Debloat.ps1"
        $script = [scriptblock]::Create((Invoke-RestMethod $win11DebloatUrl))
        & $script @flags
    }
```

Troque `"v3.6"` pelo valor real obtido no `curl` acima antes de commitar — esse valor precisa ser conferido/atualizado manualmente no futuro se a versão pinada parar de funcionar (trade-off aceito explicitamente na spec, seção "Riscos e decisões registradas").

- [ ] **Step 5: Rodar `tests/smoke.sh` e confirmar que passa**

Run: `bash tests/smoke.sh`
Expected: PASS em todas as novas asserções.

- [ ] **Step 6: Rodar o parse de sintaxe PowerShell (se `pwsh` disponível)**

Run: `pwsh -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('windows/setp-windows.ps1', [ref]$null, [ref]$errors); if ($errors.Count -gt 0) { $errors | ForEach-Object { Write-Error $_.Message } }"`
Expected: nenhum erro impresso (já coberto por `tests/smoke.sh`, mas rode isolado para confirmar depois da edição manual das funções).

- [ ] **Step 7: Commitar**

```bash
git add windows/setp-windows.ps1 tests/smoke.sh
git commit --no-gpg-sign -m "fix(windows): remove duplicidade de debloat e pina versao do Win11Debloat

- Apply-ManualSafeDebloat perde os tweaks ja cobertos pelas flags do Win11Debloat (Copilot, Bing, sugestoes, mouse, taskbar, Explorer, Fast Startup)
- URL do Win11Debloat passa de debloat.raphi.re (sempre latest) para uma tag pinada do repo Raphire/Win11Debloat

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

### Task 4: Chamada ao applier do Claude Code

**Files:**
- Modify: `windows/setp-windows.ps1:1227-1268` (fluxo principal)
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: `claude-code/apply-profile.ps1` — script PowerShell **sem argumentos obrigatórios**, idempotente, que nunca lança erro fatal (produzido por outro plano em paralelo; até esse plano ser executado, o arquivo não existe no repositório).
- Produces: nenhuma — última etapa deste plano.

- [ ] **Step 1: Escrever asserção que falha em `tests/smoke.sh`**

```bash
assert_file_contains "$WINDOWS_PS1" 'Aplicar perfil Claude Code' "Windows chama o applier do Claude Code"
assert_file_contains "$WINDOWS_PS1" 'claude-code\apply-profile.ps1' "Windows aponta para claude-code/apply-profile.ps1"
```

- [ ] **Step 2: Rodar `tests/smoke.sh` e confirmar que falha**

Run: `bash tests/smoke.sh`
Expected: FAIL em `Windows chama o applier do Claude Code`.

- [ ] **Step 3: Inserir a chamada no fluxo principal**

Complete o fluxo principal (resultado acumulado das Tasks 1-3), inserindo a chamada ao applier imediatamente depois de `Configure-GlazeWM` e antes de `Enable-WslFeatures` — ordem exigida pela seção "Fluxo de execução" da spec ("keybinds/GlazeWM (como hoje) → claude-code/apply-profile.ps1 → pergunta/configura WSL (como hoje)"):

```powershell
Create-RestorePointSafe

if (-not (Ensure-Winget)) {
    Stop-Transcript | Out-Null
    exit 1
}

Resolve-OptionalInstallChoices
Install-Packages
Install-SparkWinutils
Apply-ManualSafeDebloat
Apply-Win11DebloatSafeFlags
Configure-OhMyPosh
Configure-Git
Clone-Dotfiles
Configure-AutoHotkey
Configure-GlazeWM

Invoke-Safely "Aplicar perfil Claude Code" {
    $claudeCodeApplier = Join-Path $PSScriptRoot "..\claude-code\apply-profile.ps1"
    if (Test-Path $claudeCodeApplier) {
        & $claudeCodeApplier
    } else {
        Write-Warn "claude-code/apply-profile.ps1 nao encontrado em $claudeCodeApplier — pulando."
    }
}

Enable-WslFeatures

if (Test-RebootPending -and -not $ContinueAfterReboot) {
    Write-Section "Reboot necessário"

    Register-ResumeAfterReboot

    if ($AutoReboot) {
        Write-Warn "Reiniciando automaticamente em 15 segundos..."
        Stop-Transcript | Out-Null
        Start-Sleep -Seconds 15
        Restart-Computer -Force
        exit
    } else {
        Write-Warn "O Windows pediu reboot. A continuação foi registrada em RunOnce."
        Write-Host "Reinicie o PC e o script tentará continuar automaticamente."
        Stop-Transcript | Out-Null
        exit
    }
}

Configure-WslDistro
Final-Cleanup

Stop-Transcript | Out-Null
```

O `if (Test-Path $claudeCodeApplier)` dentro do `Invoke-Safely` garante que o script não quebra enquanto `claude-code/apply-profile.ps1` ainda não existir (plano em paralelo) — o `Write-Warn` documenta isso claramente no log em vez de deixar `Invoke-Safely` reportar uma falha genérica de "arquivo não encontrado".

- [ ] **Step 4: Rodar `tests/smoke.sh` e confirmar que passa**

Run: `bash tests/smoke.sh`
Expected: PASS em todas as asserções.

- [ ] **Step 5: Rodar o parse de sintaxe PowerShell (se `pwsh` disponível)**

Run: `pwsh -NoProfile -Command "$null = [System.Management.Automation.Language.Parser]::ParseFile('windows/setp-windows.ps1', [ref]$null, [ref]$errors); if ($errors.Count -gt 0) { $errors | ForEach-Object { Write-Error $_.Message } }"`
Expected: nenhum erro impresso.

- [ ] **Step 6: Nota de verificação pendente**

Este step não tem código — é um lembrete: a verificação de que `claude-code/apply-profile.ps1` roda de verdade e aplica o perfil só é possível depois que o plano do módulo `claude-code/` for executado (`docs/superpowers/plans/` — outro arquivo, em paralelo). Depois disso, a validação completa (chamada não falha, perfil aplicado) acontece na etapa "Rollout / validação antes da formatação real" da spec, numa VM ou Windows Sandbox.

- [ ] **Step 7: Commitar**

```bash
git add windows/setp-windows.ps1 tests/smoke.sh
git commit --no-gpg-sign -m "feat(windows): chama claude-code/apply-profile.ps1 no fim do setup

- Invoke-Safely aplica o perfil do Claude Code depois de GlazeWM/keybinds e antes da configuracao do WSL
- tolera claude-code/apply-profile.ps1 ainda nao existir (plano do modulo roda em paralelo)

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Self-Review

**Cobertura da spec (Componente 1 — `windows/setp-windows.ps1`):**
- Bloco de dev runtimes atrás de `-InstallDevRuntimes` (default `$true`), Java 21 via winget → Task 1. ✅
- Node.js, Python, Go via winget → Task 1 (movidos de `$InstallDevGuiApps`). ✅
- Cada instalação usa `Invoke-Safely` → Task 1 reaproveita `Install-WingetPackage`, que já usa o padrão de retry/silent existente; nenhuma chamada nova ignora o padrão. ✅
- Oh My Posh atrás de `-InstallOhMyPosh` (default `$true`), instala via winget, bloco idempotente no `$PROFILE`, tema via `-OhMyPoshTheme` → Task 2. ✅
- Debloat revisado: tweaks auditados e sem duplicidade, URL pinada → Task 3. ✅
- Aplicação do perfil Claude Code como etapa do script → Task 4. ✅
- Testes estendidos (`tests/validate-windows.ps1`, `tests/smoke.sh`) → dentro de cada task. ✅

**Fora deste plano (por design, tratado em outros planos):** conteúdo de `claude-code/apply-profile.ps1` e `claude-code/` como um todo; mudanças em `install.sh`/WSL (Java 11); testes de `tests/validate-wsl.sh`.

**Scan de placeholder:** nenhum "TODO"/"TBD"/"implement later" no plano. O único valor que depende de um comando externo (tag do Win11Debloat) tem o comando exato para resolvê-lo (Task 3, Step 4) e uma instrução explícita para substituir o valor antes de commitar — não é um placeholder deixado em aberto, é um step de descoberta seguido de um step de aplicação.

**Consistência de tipos/nomes:** `$InstallDevRuntimes`, `$InstallOhMyPosh`, `$OhMyPoshTheme` usados de forma consistente entre `param()`, `Install-Packages` e `Configure-OhMyPosh` em todas as tasks. `Set-ProfileBlock` tem a mesma assinatura (`-ProfilePath`, `-Marker`, `-Content`) em toda task que a referencia (só a Task 2). A chamada ao applier do Claude Code na Task 4 usa o mesmo contrato (`claude-code/apply-profile.ps1`, sem argumentos) descrito na spec e nas Interfaces da Task 4.
