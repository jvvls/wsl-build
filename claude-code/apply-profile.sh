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

render_settings_template() {
  local node_bin
  node_bin="$(command -v node || true)"
  if [ -z "$node_bin" ]; then
    warn "node nao encontrado no PATH; {{NODE_BIN}} sera resolvido para 'node' (PATH)"
    node_bin="node"
  fi

  sed \
    -e "s#{{NODE_BIN}}#${node_bin}#g" \
    -e "s#{{CLAUDE_HOME}}#${CLAUDE_HOME}#g" \
    "$MODULE_DIR/settings.template.json"
}

apply_settings() {
  if ! command -v jq >/dev/null 2>&1; then
    warn "jq nao encontrado; pulando aplicacao de settings.json (instale jq e rode o applier de novo)"
    return
  fi

  local rendered
  rendered="$(mktemp)"
  render_settings_template > "$rendered"

  if ! jq empty "$rendered" >/dev/null 2>&1; then
    warn "settings.template.json renderizado nao e JSON valido; settings.json nao foi alterado"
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
  apply_claude_md || warn "Falha ao copiar CLAUDE.md"
  apply_hooks || warn "Falha ao copiar hooks"
  apply_settings || warn "Falha ao aplicar settings.json"
  install_claude_cli || warn "Falha ao instalar/atualizar o Claude Code CLI"
  apply_plugins_manifest || warn "Falha ao aplicar plugins.manifest"
  log "Perfil Claude Code aplicado."
}

main
exit 0
