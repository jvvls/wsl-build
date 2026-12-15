#!/usr/bin/env bash
# claude-code/apply-profile.sh
# Aplica o modulo claude-code/ em ~/.claude/. Idempotente. Nunca aborta com erro:
# todo problema interno vira warning em stderr, o script sempre termina com exit 0.
set -uo pipefail

MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_HOME="$HOME/.claude"
BACKUP_DIR="$CLAUDE_HOME/backups"

log() {
  printf '\n[claude-code-profile] %s\n' "$1"
}

warn() {
  printf '\n[claude-code-profile][warn] %s\n' "$1" >&2
}

# Pasta de perfil do usuario no Windows, como caminho Linux (ex.: /mnt/c/Users/jal).
# CLAUDE_WINDOWS_HOME sobrescreve a deteccao (usado nos testes). Retorna 1 fora do WSL.
windows_profile_dir() {
  if [ -n "${CLAUDE_WINDOWS_HOME:-}" ]; then
    printf '%s\n' "$CLAUDE_WINDOWS_HOME"
    return 0
  fi

  grep -qi microsoft /proc/version 2>/dev/null || return 1
  command -v wslpath >/dev/null 2>&1 || return 1

  local cmd_exe raw
  cmd_exe="$(command -v cmd.exe || true)"
  [ -n "$cmd_exe" ] || cmd_exe="/mnt/c/Windows/System32/cmd.exe"
  [ -x "$cmd_exe" ] || return 1

  raw="$(cd /mnt/c 2>/dev/null && "$cmd_exe" /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r' | tail -n 1)"
  [ -n "$raw" ] || return 1
  wslpath -u "$raw"
}

# Faz ~/.claude apontar para %USERPROFILE%\.claude: hooks, skills, plugins, login e
# tudo que o Claude grava la (audit, memoria, historico) passam a ser um so nos dois lados.
# O conteudo local pre-existente e mesclado sem sobrescrever (menos plugins/, que guarda
# caminhos do Linux) e a pasta original fica como ~/.claude.wsl-backup-<timestamp>.
link_windows_profile() {
  local win_home target
  if ! win_home="$(windows_profile_dir)"; then
    log "Windows nao detectado; usando perfil local em $CLAUDE_HOME"
    return 0
  fi

  target="$win_home/.claude"

  if [ -L "$CLAUDE_HOME" ]; then
    if [ "$(readlink -f "$CLAUDE_HOME")" = "$(readlink -f "$target")" ]; then
      log "$CLAUDE_HOME ja aponta para $target"
    else
      warn "$CLAUDE_HOME e um symlink para outro destino ($(readlink "$CLAUDE_HOME")); nao alterado"
    fi
    return 0
  fi

  mkdir -p "$target" || { warn "Nao foi possivel criar $target"; return 1; }

  local backup=""
  if [ -e "$CLAUDE_HOME" ]; then
    backup="$CLAUDE_HOME.wsl-backup-$(date +%s)"
    mv "$CLAUDE_HOME" "$backup" || { warn "Nao foi possivel mover $CLAUDE_HOME para $backup"; return 1; }

    local item
    for item in "$backup"/* "$backup"/.[!.]*; do
      [ -e "$item" ] || continue
      [ "$(basename "$item")" = "plugins" ] && continue
      cp -rn "$item" "$target"/ 2>/dev/null || warn "Nao foi possivel mesclar $(basename "$item") em $target"
    done
  fi

  if ! ln -s "$target" "$CLAUDE_HOME"; then
    warn "Falha ao criar symlink $CLAUDE_HOME -> $target"
    [ -n "$backup" ] && mv "$backup" "$CLAUDE_HOME"
    return 1
  fi

  log "$CLAUDE_HOME agora aponta para $target (backup local: ${backup:-nenhum})"
}

# Plugins instalados pelo Windows gravam installPath como C:\...; o Linux nao resolve isso.
check_shared_plugins() {
  local installed="$CLAUDE_HOME/plugins/installed_plugins.json"
  [ -L "$CLAUDE_HOME" ] && [ -f "$installed" ] || return 0
  if grep -qE '"(installPath|installLocation)"[[:space:]]*:[[:space:]]*"[A-Za-z]:' "$installed" "$CLAUDE_HOME/plugins/known_marketplaces.json" 2>/dev/null; then
    warn "plugins/ compartilhado tem caminhos do Windows (C:\\...). Se 'claude plugin list' no WSL nao achar os plugins, eles precisam de ajuste manual."
  fi
}

apply_claude_md() {
  mkdir -p "$CLAUDE_HOME"
  cp "$MODULE_DIR/CLAUDE.md" "$CLAUDE_HOME/CLAUDE.md"
}

apply_hooks() {
  mkdir -p "$CLAUDE_HOME/hooks"
  cp -p "$MODULE_DIR"/hooks/* "$CLAUDE_HOME/hooks/" || return 1
  chmod +x "$CLAUDE_HOME"/hooks/*.sh "$CLAUDE_HOME"/hooks/*.js "$CLAUDE_HOME"/hooks/*.mjs 2>/dev/null || true
}

backup_settings() {
  if [ -f "$CLAUDE_HOME/settings.json" ]; then
    mkdir -p "$BACKUP_DIR"
    local stamp
    stamp="$(date +%s)"
    cp "$CLAUDE_HOME/settings.json" "$BACKUP_DIR/settings.json.backup.$stamp"
  fi
}

apply_settings() {
  if ! command -v jq >/dev/null 2>&1; then
    warn "jq nao encontrado; pulando aplicacao de settings.json (instale jq e rode o applier de novo)"
    return
  fi

  # O template e portatil (node do PATH e $HOME/.claude): o mesmo settings.json
  # serve ao Windows e ao WSL quando ~/.claude e compartilhado.
  local rendered
  rendered="$(mktemp)"
  cp "$MODULE_DIR/settings.template.json" "$rendered"

  if ! jq empty "$rendered" >/dev/null 2>&1; then
    warn "settings.template.json nao e JSON valido; settings.json nao foi alterado"
    rm -f "$rendered"
    return
  fi

  mkdir -p "$CLAUDE_HOME"
  backup_settings

  if [ -f "$CLAUDE_HOME/settings.json" ]; then
    local merged
    merged="$(mktemp)"
    if jq -s '.[0] * .[1]' "$CLAUDE_HOME/settings.json" "$rendered" > "$merged"; then
      mv "$merged" "$CLAUDE_HOME/settings.json"
    else
      warn "Falha ao mesclar settings.json existente; settings.json nao foi alterado"
      rm -f "$merged"
    fi
  else
    mv "$rendered" "$CLAUDE_HOME/settings.json"
    rendered=""
  fi

  if [ -n "$rendered" ]; then
    rm -f "$rendered"
  fi
}

install_claude_cli() {
  if command -v claude >/dev/null 2>&1; then
    log "Claude Code CLI ja instalado ($(claude --version 2>/dev/null | head -1)); garantindo canal stable..."
    claude install stable || warn "Falha ao garantir canal stable do Claude Code CLI"
  else
    log "Instalando Claude Code CLI (canal stable)..."
    if ! curl -fsSL https://claude.ai/install.sh | bash -s stable; then
      warn "Falha ao instalar Claude Code CLI"
      return
    fi
  fi

  export PATH="$HOME/.local/bin:$PATH"

  if command -v claude >/dev/null 2>&1; then
    log "Claude Code CLI disponivel: $(claude --version 2>/dev/null | head -1)"
  else
    warn "Claude Code CLI nao ficou disponivel no PATH apos a instalacao (esperado em $HOME/.local/bin/claude)"
  fi
}

marketplace_installed() {
  local id="$1"
  local known="$CLAUDE_HOME/plugins/known_marketplaces.json"
  [ -f "$known" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  jq -e --arg id "$id" 'has($id)' "$known" >/dev/null 2>&1
}

plugin_installed() {
  local id="$1"
  local installed="$CLAUDE_HOME/plugins/installed_plugins.json"
  [ -f "$installed" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  jq -e --arg id "$id" '.plugins | has($id)' "$installed" >/dev/null 2>&1
}

apply_plugins_manifest() {
  if ! command -v claude >/dev/null 2>&1; then
    warn "CLI 'claude' nao encontrada no PATH; pulando marketplaces/plugins"
    return
  fi

  local manifest="$MODULE_DIR/plugins.manifest"
  if [ ! -f "$manifest" ]; then
    warn "plugins.manifest nao encontrado em $MODULE_DIR"
    return
  fi

  while IFS=$'\t' read -r kind a b; do
    case "$kind" in
      "#"*|"") continue ;;
      marketplace)
        if marketplace_installed "$a"; then
          log "Marketplace ja presente: $a"
        else
          claude plugin marketplace add "$b" </dev/null || warn "Falhou adicionar marketplace $a ($b)"
        fi
        ;;
      plugin)
        if plugin_installed "$a"; then
          log "Plugin ja instalado: $a"
        else
          claude plugin install "$a" </dev/null || warn "Falhou instalar plugin $a"
        fi
        ;;
    esac
  done < "$manifest"
}

main() {
  log "Aplicando perfil Claude Code em $CLAUDE_HOME"
  link_windows_profile || warn "Falha ao compartilhar o perfil do Windows; seguindo com perfil local"
  apply_claude_md || warn "Falha ao copiar CLAUDE.md"
  apply_hooks || warn "Falha ao copiar hooks"
  apply_settings || warn "Falha ao aplicar settings.json"
  install_claude_cli || warn "Falha ao instalar/atualizar o Claude Code CLI"
  apply_plugins_manifest || warn "Falha ao aplicar plugins.manifest"
  check_shared_plugins
  log "Perfil Claude Code aplicado."
}

# So executa quando chamado como script; "source" (testes) carrega apenas as funcoes.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main
  exit 0
fi
