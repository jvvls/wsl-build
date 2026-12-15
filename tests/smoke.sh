#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_SH="$ROOT_DIR/install.sh"
DATAVIVA_SETUP_SH="$ROOT_DIR/dataviva-setup.sh"
WINDOWS_PS1="$ROOT_DIR/windows/setp-windows.ps1"
VALIDATE_WINDOWS_PS1="$ROOT_DIR/tests/validate-windows.ps1"
VALIDATE_WSL_SH="$ROOT_DIR/tests/validate-wsl.sh"
README="$ROOT_DIR/README.md"
CLAUDE_CODE_APPLY_SH="$ROOT_DIR/claude-code/apply-profile.sh"
CLAUDE_CODE_APPLY_PS1="$ROOT_DIR/claude-code/apply-profile.ps1"

passed=0
skipped=0

ok() {
  passed=$((passed + 1))
  printf '[ok] %s\n' "$1"
}

skip() {
  skipped=$((skipped + 1))
  printf '[skip] %s\n' "$1"
}

fail() {
  printf '[fail] %s\n' "$1" >&2
  exit 1
}

assert_file_contains() {
  local file="$1"
  local pattern="$2"
  local message="$3"

  if grep -qF -- "$pattern" "$file"; then
    ok "$message"
  else
    fail "$message"
  fi
}

assert_file_matches() {
  local file="$1"
  local pattern="$2"
  local message="$3"

  if grep -Eq -- "$pattern" "$file"; then
    ok "$message"
  else
    fail "$message"
  fi
}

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

# Caminho que o pwsh entende: no Git Bash do Windows, /c/... vira C:\...;
# no Linux/WSL o caminho segue igual.
ps_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    printf '%s' "$1"
  fi
}

bash -n "$INSTALL_SH"
ok "install.sh tem sintaxe Bash valida"

bash -n "$VALIDATE_WSL_SH"
ok "validate-wsl.sh tem sintaxe Bash valida"

bash -n "$DATAVIVA_SETUP_SH"
ok "dataviva-setup.sh tem sintaxe Bash valida"

assert_file_contains "$DATAVIVA_SETUP_SH" 'GITHUB_ORG="DataViva"' "dataviva-setup.sh clona da org DataViva"
assert_file_contains "$DATAVIVA_SETUP_SH" 'require_tools' "dataviva-setup.sh valida pre-requisitos antes de rodar"
assert_file_contains "$DATAVIVA_SETUP_SH" 'pip install -e "$core_dir"' "dataviva-setup.sh instala o core em modo editavel"

if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -Command "\$errors = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile('$(ps_path "$WINDOWS_PS1")', [ref]\$null, [ref]\$errors); if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }"
  ok "setp-windows.ps1 tem sintaxe PowerShell valida"
  pwsh -NoProfile -Command "\$errors = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile('$(ps_path "$VALIDATE_WINDOWS_PS1")', [ref]\$null, [ref]\$errors); if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }"
  ok "validate-windows.ps1 tem sintaxe PowerShell valida"
else
  skip "pwsh nao encontrado; validacao sintatica PowerShell pulada"
fi

# Sem BOM, o Windows PowerShell 5.1 le .ps1 como ANSI: qualquer caractere fora do
# ASCII (acento, travessao) vira lixo e quebra o parse. Manter os scripts em ASCII puro.
for ps1 in "$WINDOWS_PS1" "$VALIDATE_WINDOWS_PS1"; do
  if LC_ALL=C grep -q $'[\x80-\xFF]' "$ps1"; then
    fail "$(basename "$ps1") tem caracteres fora do ASCII (quebra no PowerShell 5.1)"
  else
    ok "$(basename "$ps1") so tem caracteres ASCII (compativel com PowerShell 5.1)"
  fi
done

assert_file_contains "$INSTALL_SH" 'local wsl_default_user=""' "install.sh preserva usuario default do WSL"
assert_file_contains "$INSTALL_SH" '[user]\ndefault=%s\n' "install.sh reescreve secao [user] quando existente"
assert_file_contains "$INSTALL_SH" 'INSTALL_SPARK_SELECTED="${INSTALL_SPARK_SELECTED:-true}"' "install.sh instala Spark por padrao"
assert_file_contains "$INSTALL_SH" 'sudo apt-get install -y openjdk-11-jdk' "install.sh instala so o JDK 11 via APT"
assert_file_not_contains "$INSTALL_SH" 'openjdk-17-jdk' "install.sh nao instala mais JDK 17"
assert_file_contains "$INSTALL_SH" 'sudo update-alternatives --set java "$JAVA_11_HOME/bin/java"' "install.sh define Java 11 como default"
assert_file_not_contains "$INSTALL_SH" 'JAVA_17_HOME' "install.sh nao referencia mais JAVA_17_HOME"
assert_file_contains "$INSTALL_SH" 'export JAVA_11_HOME=' "install.sh exporta JAVA_11_HOME"
assert_file_contains "$INSTALL_SH" 'archive.apache.org/dist/spark' "install.sh baixa Spark via tarball Apache"
assert_file_contains "$INSTALL_SH" 'apache.osuosl.org/spark' "install.sh tenta mirror OSUOSL do Spark"
assert_file_contains "$INSTALL_SH" 'mirror.its.dal.ca/apache/spark' "install.sh tenta mirror Dalhousie do Spark"
assert_file_contains "$INSTALL_SH" 'SPARK_EXTRA_URLS' "install.sh aceita mirrors extras para Spark"
assert_file_contains "$INSTALL_SH" 'download_with_retries "$spark_archive_path"' "install.sh baixa Spark com retentativas"
assert_file_contains "$INSTALL_SH" 'curl -fL --retry 5' "install.sh usa retry no download"
assert_file_contains "$INSTALL_SH" 'export JAVA_HOME="$JAVA_11_HOME"' "install.sh fixa Spark para usar Java 11"
assert_file_contains "$INSTALL_SH" 'python_externally_managed' "install.sh detecta Python gerenciado por PEP 668"
assert_file_contains "$INSTALL_SH" 'pulando upgrade de pip --user' "install.sh evita erro PEP 668 do pip --user"
assert_file_contains "$INSTALL_SH" 'apply_claude_code_profile()' "install.sh define apply_claude_code_profile"
assert_file_contains "$INSTALL_SH" 'claude-code/apply-profile.sh' "install.sh chama o applier do Claude Code"
assert_file_contains "$INSTALL_SH" 'git clone --depth 1' "install.sh clona o repo como fallback quando rodado via curl|bash"

assert_file_contains "$WINDOWS_PS1" 'function Test-NvidiaGpu' "Windows tem funcao de deteccao NVIDIA"
assert_file_contains "$WINDOWS_PS1" 'Win32_VideoController' "Deteccao NVIDIA consulta adaptadores de video"
assert_file_contains "$WINDOWS_PS1" 'Win32_PnPEntity' "Deteccao NVIDIA consulta dispositivos PnP"
assert_file_contains "$WINDOWS_PS1" 'VEN_10DE' "Deteccao NVIDIA usa vendor PCI NVIDIA"
assert_file_matches "$WINDOWS_PS1" 'auto\|detect\|detectar' "Parametro InstallNvidiaTools aceita modo automatico explicito"
assert_file_contains "$WINDOWS_PS1" 'Deseja habilitar e configurar o WSL agora?' "Windows pergunta antes de configurar WSL por padrao"
assert_file_contains "$WINDOWS_PS1" 'function Install-SparkWinutils' "Windows tem funcao para configurar winutils do Spark"
assert_file_contains "$WINDOWS_PS1" 'spark-$sparkVersion-bin-hadoop3' "Windows baixa Spark 3.5.1 com Hadoop 3"
assert_file_contains "$WINDOWS_PS1" 'hadoop-3.0.0/bin' "Windows baixa winutils da versao Hadoop 3.0.0"
assert_file_contains "$WINDOWS_PS1" 'INSTALL_SPARK_SELECTED=true bash' "Windows aciona instalacao do Spark no WSL"
assert_file_contains "$WINDOWS_PS1" '[Environment]::SetEnvironmentVariable("SPARK_HOME"' "Windows configura SPARK_HOME no sistema"
assert_file_contains "$WINDOWS_PS1" '[Environment]::SetEnvironmentVariable("HADOOP_HOME"' "Windows configura HADOOP_HOME no sistema"
assert_file_contains "$WINDOWS_PS1" 'appendWindowsPath=false' "Windows configura isolamento do PATH no bootstrap WSL"
assert_file_contains "$WINDOWS_PS1" 'systemd=true' "Windows configura systemd no bootstrap WSL"

assert_file_contains "$WINDOWS_PS1" 'NOPASSWD:ALL' "Windows cria sudo temporario para bootstrap"
assert_file_contains "$WINDOWS_PS1" 'rm -f /etc/sudoers.d/$safeUser-bootstrap' "Windows remove sudo temporario ao final"
assert_file_contains "$WINDOWS_PS1" 'Assert-NativeSuccess' "Windows verifica exit code de comandos nativos"

assert_file_contains "$WINDOWS_PS1" '[bool]$InstallDevRuntimes = $true' "Windows tem parametro InstallDevRuntimes"
assert_file_contains "$WINDOWS_PS1" 'Temurin.21.JDK' "Windows instala Temurin JDK 21"
assert_file_not_contains "$WINDOWS_PS1" 'Temurin.11.JDK' "Windows nao instala mais Temurin JDK 11"
assert_file_not_contains "$WINDOWS_PS1" 'Temurin.17.JDK' "Windows nao instala mais Temurin JDK 17"

assert_file_contains "$WINDOWS_PS1" '[bool]$InstallClink = $true' "Windows tem parametro InstallClink"
assert_file_contains "$WINDOWS_PS1" 'function Configure-Clink' "Windows tem funcao Configure-Clink"
assert_file_matches "$WINDOWS_PS1" '^Configure-Clink$' "Windows chama Configure-Clink no fluxo principal"
assert_file_contains "$WINDOWS_PS1" 'chrisant996.Clink' "Windows instala Clink via winget"
assert_file_contains "$WINDOWS_PS1" 'Anthropic.ClaudeCode' "Windows instala Claude Code via winget"
assert_file_contains "$WINDOWS_PS1" '#w::{' "Windows cria hotkey Win+W para encerrar o programa ativo"
assert_file_contains "$WINDOWS_PS1" '$shortcut.TargetPath = $ahkExePath' "Windows aponta o atalho de inicializacao para o executavel do AutoHotkey"
assert_file_contains "$WINDOWS_PS1" 'autorun install' "Windows ativa autorun do Clink no cmd"
assert_file_contains "$WINDOWS_PS1" 'clink.promptfilter' "Windows cria prompt do Clink com pasta e branch"
assert_file_contains "$WINDOWS_PS1" '{0caa0dad-35be-5f56-a8ff-afceeeaa6101}' "Windows define cmd como perfil padrao do Windows Terminal"
assert_file_contains "$WINDOWS_PS1" 'clink-completions/archive/refs/tags/' "Windows instala clink-completions por versao pinada"
assert_file_contains "$WINDOWS_PS1" 'installscripts' "Windows registra clink-completions no Clink"
assert_file_contains "$WINDOWS_PS1" 'terminal.integrated.defaultProfile.windows' "Windows define cmd como terminal padrao do VS Code"
assert_file_not_contains "$WINDOWS_PS1" 'OhMyPosh' "Windows nao instala mais Oh My Posh"
assert_file_not_contains "$WINDOWS_PS1" 'oh-my-posh' "Windows nao mexe mais no profile do PowerShell"

assert_file_not_contains "$WINDOWS_PS1" 'TurnOffWindowsCopilot' "Apply-ManualSafeDebloat nao duplica desativacao do Copilot"
assert_file_not_contains "$WINDOWS_PS1" 'BingSearchEnabled' "Apply-ManualSafeDebloat nao duplica desativacao do Bing"
assert_file_not_contains "$WINDOWS_PS1" 'SubscribedContent-338388Enabled' "Apply-ManualSafeDebloat nao duplica bloqueio de sugestoes"
assert_file_not_contains "$WINDOWS_PS1" 'MouseThreshold1' "Apply-ManualSafeDebloat nao duplica aceleracao do mouse"
assert_file_not_contains "$WINDOWS_PS1" 'TaskbarDa' "Apply-ManualSafeDebloat nao duplica ajustes de taskbar"
assert_file_not_contains "$WINDOWS_PS1" 'HiberbootEnabled' "Apply-ManualSafeDebloat nao duplica Fast Startup"
assert_file_contains "$WINDOWS_PS1" 'DisableWindowsConsumerFeatures' "Apply-ManualSafeDebloat mantem DisableWindowsConsumerFeatures"
assert_file_contains "$WINDOWS_PS1" 'github.com/Raphire/Win11Debloat/archive/refs/tags/' "Windows usa URL pinada do Win11Debloat"
assert_file_contains "$WINDOWS_PS1" 'archive/refs/tags/' "Windows baixa o Win11Debloat como pacote completo (nao arquivo isolado)"
assert_file_not_contains "$WINDOWS_PS1" 'debloat.raphi.re' "Windows nao usa mais o redirect debloat.raphi.re"

assert_file_contains "$README" '-InstallNvidiaTools auto' "README documenta modo NVIDIA automatico"
assert_file_contains "$README" '-InstallSparkTools $true' "README documenta instalacao de Spark"
assert_file_contains "$README" 'SPARK_URL=' "README documenta override de mirror Spark"
assert_file_contains "$README" 'SPARK_EXTRA_URLS=' "README documenta mirrors extras do Spark"
assert_file_contains "$README" 'C:\apps\spark\bin\spark-shell.cmd' "README documenta Spark no Windows"
assert_file_contains "$README" 'C:\apps\hadoop\bin\winutils.exe' "README documenta winutils no Windows"
assert_file_contains "$README" '-InstallDevRuntimes $false' "README documenta parametro InstallDevRuntimes"
assert_file_contains "$README" '-InstallClink $false' "README documenta parametro InstallClink"
assert_file_contains "$README" 'Sem informar `-ConfigureWsl`, o script pergunta' "README documenta prompt padrao do WSL"
assert_file_contains "$README" '- `-ConfigureWsl $true`: habilita e configura o WSL sem perguntar' "README documenta forcar WSL sem prompt"
assert_file_contains "$README" './tests/validate-wsl.sh' "README documenta validador WSL"
assert_file_contains "$README" 'validate-windows.ps1' "README documenta validador Windows"
assert_file_contains "$README" 'dedicado ao projeto DataViva' "README documenta WSL dedicado ao DataViva"
assert_file_contains "$README" './dataviva-setup.sh' "README documenta o script de setup do Dataviva"
assert_file_not_contains "$README" 'JAVA_17_HOME' "README nao referencia mais JAVA_17_HOME"
assert_file_contains "$VALIDATE_WSL_SH" 'expected_home="/home/$(whoami)"' "validador WSL confere HOME em /home/usuario"
assert_file_contains "$VALIDATE_WSL_SH" 'PATH nao contem caminhos do Windows' "validador WSL confere PATH sem Windows"
assert_file_contains "$VALIDATE_WSL_SH" 'check_command_not_windows_path node' "validador WSL confere binarios fora de /mnt"
assert_file_contains "$VALIDATE_WSL_SH" 'Java default e 11' "validador WSL confere Java 11 default"
assert_file_contains "$VALIDATE_WSL_SH" 'REQUIRE_SPARK' "validador WSL aceita exigir Spark"
assert_file_contains "$VALIDATE_WSL_SH" 'Spark usa Java 11 em conf/spark-env.sh' "validador WSL confere Spark com Java 11"
assert_file_contains "$VALIDATE_WINDOWS_PS1" 'HOME do WSL esta no filesystem Linux' "validador Windows confere HOME do WSL"
assert_file_contains "$VALIDATE_WINDOWS_PS1" 'Spark encontrado no WSL' "validador Windows confere Spark no WSL"
assert_file_contains "$VALIDATE_WINDOWS_PS1" 'HADOOP_HOME do sistema configurado' "validador Windows confere HADOOP_HOME"

CLAUDE_CODE_DIR="$ROOT_DIR/claude-code"

[ -f "$CLAUDE_CODE_DIR/CLAUDE.md" ] && ok "claude-code/CLAUDE.md existe" || fail "claude-code/CLAUDE.md nao encontrado"

expected_hooks="block-git-push.js claude-stop-notify.sh context-mode-cache-heal.mjs gsd-check-update.js gsd-check-update-worker.js gsd-context-monitor.js gsd-phase-boundary.sh gsd-prompt-guard.js gsd-read-guard.js gsd-read-injection-scanner.js gsd-session-state.sh gsd-statusline.js gsd-update-banner.js gsd-validate-commit.sh gsd-workflow-guard.js pre-commit.js"
for hook in $expected_hooks; do
  if [ -f "$CLAUDE_CODE_DIR/hooks/$hook" ]; then
    ok "claude-code/hooks/$hook existe"
  else
    fail "claude-code/hooks/$hook nao encontrado"
  fi
done

assert_file_contains "$CLAUDE_CODE_DIR/plugins.manifest" "marketplace	claude-plugins-official" "plugins.manifest lista marketplace claude-plugins-official"
assert_file_contains "$CLAUDE_CODE_DIR/plugins.manifest" "plugin	superpowers@claude-plugins-official" "plugins.manifest lista plugin superpowers"

assert_file_contains "$CLAUDE_CODE_DIR/settings.template.json" '$HOME/.claude/hooks' "settings.template.json aponta hooks via \$HOME/.claude (portatil entre Windows e WSL)"

if grep -qE '/var/home/linuxbrew|/home/jal/.claude/hooks|[A-Za-z]:[/\\]|\{\{|"enabledPlugins"|"extraKnownMarketplaces"' "$CLAUDE_CODE_DIR/settings.template.json"; then
  fail "settings.template.json contem path absoluto, placeholder ou chave local desta maquina"
else
  ok "settings.template.json nao tem paths absolutos nem chaves locais (portatil entre Windows e WSL)"
fi

if command -v jq >/dev/null 2>&1; then
  jq empty "$CLAUDE_CODE_DIR/settings.template.json" >/dev/null 2>&1 && ok "settings.template.json e JSON valido" || fail "settings.template.json nao e JSON valido"
else
  skip "jq nao encontrado; validacao JSON de settings.template.json pulada"
fi

bash -n "$CLAUDE_CODE_APPLY_SH"
ok "claude-code/apply-profile.sh tem sintaxe Bash valida"

assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'set -uo pipefail' "apply-profile.sh nao usa set -e (nao pode abortar o chamador)"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'exit 0' "apply-profile.sh sempre termina com exit 0"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" '.[0] * .[1]' "apply-profile.sh mescla settings.json existente com o template"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'install_claude_cli()' "apply-profile.sh instala/atualiza o Claude Code CLI"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'install.sh | bash -s stable' "apply-profile.sh instala o Claude Code CLI pinado no canal stable"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'claude install stable' "apply-profile.sh reforca o canal stable em instalacoes existentes"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'link_windows_profile()' "apply-profile.sh compartilha ~/.claude com o perfil do Windows"

# Funcional: HOME e Windows falsos num diretorio temporario.
link_tmp="$(mktemp -d)"
link_out="$(
  export HOME="$link_tmp/home" CLAUDE_WINDOWS_HOME="$link_tmp/win"
  mkdir -p "$HOME/.claude/plugins" "$HOME/.claude/projects" "$link_tmp/win/.claude"
  printf 'linux\n' > "$HOME/.claude/projects/only-linux.txt"
  printf 'linux\n' > "$HOME/.claude/plugins/linux-only.json"
  printf 'windows\n' > "$link_tmp/win/.claude/CLAUDE.md"
  printf 'linux\n' > "$HOME/.claude/CLAUDE.md"
  # shellcheck disable=SC1090
  source "$CLAUDE_CODE_APPLY_SH"
  link_windows_profile >/dev/null 2>&1
  link_windows_profile >/dev/null 2>&1   # idempotente
  [ -L "$HOME/.claude" ] && echo "symlink"
  [ "$(readlink -f "$HOME/.claude")" = "$(readlink -f "$link_tmp/win/.claude")" ] && echo "destino"
  [ "$(cat "$link_tmp/win/.claude/CLAUDE.md")" = "windows" ] && echo "windows-vence"
  [ -f "$link_tmp/win/.claude/projects/only-linux.txt" ] && echo "mescla"
  [ ! -e "$link_tmp/win/.claude/plugins/linux-only.json" ] && echo "sem-plugins-linux"
  ls -d "$HOME"/.claude.wsl-backup-* >/dev/null 2>&1 && echo "backup"
)"
rm -rf "$link_tmp"
for expected in symlink destino windows-vence mescla sem-plugins-linux backup; do
  if printf '%s\n' "$link_out" | grep -qx "$expected"; then
    ok "link_windows_profile: $expected"
  else
    fail "link_windows_profile: $expected nao verificado (saida: $(printf '%s' "$link_out" | tr '\n' ' '))"
  fi
done

if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -Command "\$errors = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile('$(ps_path "$CLAUDE_CODE_APPLY_PS1")', [ref]\$null, [ref]\$errors); if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }"
  ok "claude-code/apply-profile.ps1 tem sintaxe PowerShell valida"
else
  skip "pwsh nao encontrado; validacao sintatica de apply-profile.ps1 pulada"
fi

assert_file_contains "$CLAUDE_CODE_APPLY_PS1" '$ErrorActionPreference = "Continue"' "apply-profile.ps1 nao aborta em erro nao tratado"
assert_file_contains "$CLAUDE_CODE_APPLY_PS1" 'function Invoke-ProfileStep' "apply-profile.ps1 encapsula cada etapa em try/catch"
assert_file_contains "$CLAUDE_CODE_APPLY_PS1" '-AsHashtable' "apply-profile.ps1 mescla settings.json sem dependencia de jq"
assert_file_contains "$CLAUDE_CODE_APPLY_PS1" 'function Install-ClaudeCli' "apply-profile.ps1 instala/atualiza o Claude Code CLI"
assert_file_contains "$CLAUDE_CODE_APPLY_PS1" '-Target stable' "apply-profile.ps1 instala o Claude Code CLI pinado no canal stable"
assert_file_contains "$CLAUDE_CODE_APPLY_PS1" 'claude install stable' "apply-profile.ps1 reforca o canal stable em instalacoes existentes"

assert_file_contains "$WINDOWS_PS1" 'Aplicar perfil Claude Code' "Windows chama o applier do Claude Code"
assert_file_contains "$WINDOWS_PS1" 'claude-code\apply-profile.ps1' "Windows aponta para claude-code/apply-profile.ps1"
assert_file_contains "$WINDOWS_PS1" 'git clone --depth 1' "windows aciona clone do repo como fallback quando rodado via irm|iex"

printf '\nSmoke tests passaram: %s ok, %s skip\n' "$passed" "$skipped"
