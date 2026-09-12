# Módulo compartilhado claude-code/ Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Criar o módulo `claude-code/` (CLAUDE.md, settings template, hooks, plugins.manifest e dois appliers idempotentes) que os planos de Windows e WSL vão chamar como última etapa dos seus respectivos instaladores.

**Architecture:** Um diretório-fonte único (`claude-code/`) versionado no repo espelha o `~/.claude/` real desta máquina, com os dois paths hardcoded (binário do Node e `$HOME/.claude`) trocados por placeholders `{{NODE_BIN}}`/`{{CLAUDE_HOME}}`. Dois scripts irmãos (`apply-profile.sh` para bash/WSL, `apply-profile.ps1` para PowerShell/Windows) resolvem os placeholders e aplicam o módulo em `~/.claude/` (ou `%USERPROFILE%\.claude`) de forma idempotente: cópia de CLAUDE.md e hooks, merge não-destrutivo de settings.json (preservando `enabledPlugins`/`extraKnownMarketplaces` do destino), instalação/reforço do próprio Claude Code CLI via installer nativo oficial pinado no canal `stable` (`https://claude.ai/install.sh`/`install.ps1`, que por padrão instalariam `latest` — canal que às vezes vem quebrado), e instalação de marketplaces/plugins via `claude` CLI só do que ainda não está presente.

**Tech Stack:** Bash (`set -uo pipefail`, sem `-e` — o applier nunca pode abortar o script chamador), `jq` para merge de JSON no lado WSL, PowerShell 7 (`ConvertFrom-Json -AsHashtable`) no lado Windows, `pwsh -NoProfile` para parse-check de sintaxe em CI/dev Linux (já usado em `tests/smoke.sh`).

**Spec:** `docs/superpowers/specs/2026-09-11-windows-wsl-role-split-design.md` (Componente 3 — "claude-code/ (módulo novo, compartilhado)")

## Global Constraints

- Nenhum segredo (tokens, credenciais) nunca entra em `claude-code/` — o repositório é público e continua assim por decisão explícita do dono (spec, "Riscos e decisões registradas").
- Os dois appliers são idempotentes: rodar de novo não duplica blocos nem reinstala plugins já instalados (spec, Componente 3).
- Os dois appliers nunca tocam em `history.jsonl`, `sessions/`, `projects/`, `file-history/`, `.credentials.json` ou qualquer outro estado de sessão do usuário — só nos arquivos que o módulo possui (spec, Componente 3).
- Antes de sobrescrever um `settings.json` existente, os appliers fazem backup (spec, Componente 3, mesmo padrão de `~/.claude/backups/`).
- Se o applier falhar, o restante do setup (Windows ou WSL) não deve ser abortado — padrão `Invoke-Safely`/erro não fatal (spec, "Fluxo de execução", item 3).
- **Adicional (pedido explícito do dono do repo, fora da spec original):** os appliers instalam o Claude Code CLI se ausente e sempre pinam/reforçam o canal `stable` (nunca `latest`), inclusive em máquinas onde o CLI já está instalado — corrige o caso do CLI "não vir funcionando".

## Interface de saída deste plano (contrato para os planos de Windows e WSL)

- `claude-code/apply-profile.sh`: script bash executável, **sem argumentos obrigatórios**, roda a partir de qualquer diretório de trabalho (resolve o próprio path via `BASH_SOURCE`), idempotente, **nunca termina com exit code diferente de 0** — todo erro interno vira warning em stderr, não abort. O plano de `install.sh` vai chamá-lo como `"$SCRIPT_DIR/../claude-code/apply-profile.sh" || warn "..."`.
- `claude-code/apply-profile.ps1`: script PowerShell com o mesmo contrato — sem parâmetros obrigatórios, idempotente, **nunca lança um erro terminante** (cada etapa interna roda dentro de `Invoke-ProfileStep`, que captura exceções e emite warning). O plano de `windows/setp-windows.ps1` vai chamá-lo como `Invoke-Safely "Aplicar perfil Claude Code" { & (Join-Path $PSScriptRoot "..\claude-code\apply-profile.ps1") }`.

---

## Task 1: Conteúdo estático do módulo (CLAUDE.md, hooks/, plugins.manifest)

**Files:**
- Create: `claude-code/CLAUDE.md`
- Create: `claude-code/hooks/block-git-push.js`
- Create: `claude-code/hooks/claude-stop-notify.sh`
- Create: `claude-code/hooks/context-mode-cache-heal.mjs`
- Create: `claude-code/hooks/gsd-check-update.js`
- Create: `claude-code/hooks/gsd-check-update-worker.js`
- Create: `claude-code/hooks/gsd-context-monitor.js`
- Create: `claude-code/hooks/gsd-phase-boundary.sh`
- Create: `claude-code/hooks/gsd-prompt-guard.js`
- Create: `claude-code/hooks/gsd-read-guard.js`
- Create: `claude-code/hooks/gsd-read-injection-scanner.js`
- Create: `claude-code/hooks/gsd-session-state.sh`
- Create: `claude-code/hooks/gsd-statusline.js`
- Create: `claude-code/hooks/gsd-update-banner.js`
- Create: `claude-code/hooks/gsd-validate-commit.sh`
- Create: `claude-code/hooks/gsd-workflow-guard.js`
- Create: `claude-code/hooks/pre-commit.js`
- Create: `claude-code/plugins.manifest`
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: nada (arquivos estáticos, fonte é `~/.claude/CLAUDE.md` e `~/.claude/hooks/*` desta máquina).
- Produces: `claude-code/CLAUDE.md`, `claude-code/hooks/*` e `claude-code/plugins.manifest`, consumidos pelos Tasks 3 e 4 deste mesmo plano (os appliers).

- [ ] **Step 1: Copiar CLAUDE.md e hooks verbatim para o módulo**

```bash
mkdir -p claude-code/hooks
cp ~/.claude/CLAUDE.md claude-code/CLAUDE.md
cp ~/.claude/hooks/block-git-push.js \
   ~/.claude/hooks/claude-stop-notify.sh \
   ~/.claude/hooks/context-mode-cache-heal.mjs \
   ~/.claude/hooks/gsd-check-update.js \
   ~/.claude/hooks/gsd-check-update-worker.js \
   ~/.claude/hooks/gsd-context-monitor.js \
   ~/.claude/hooks/gsd-phase-boundary.sh \
   ~/.claude/hooks/gsd-prompt-guard.js \
   ~/.claude/hooks/gsd-read-guard.js \
   ~/.claude/hooks/gsd-read-injection-scanner.js \
   ~/.claude/hooks/gsd-session-state.sh \
   ~/.claude/hooks/gsd-statusline.js \
   ~/.claude/hooks/gsd-update-banner.js \
   ~/.claude/hooks/gsd-validate-commit.sh \
   ~/.claude/hooks/gsd-workflow-guard.js \
   ~/.claude/hooks/pre-commit.js \
   claude-code/hooks/
chmod +x claude-code/hooks/*.sh claude-code/hooks/*.js claude-code/hooks/*.mjs
```

- [ ] **Step 2: Verificar que os 16 hooks e o CLAUDE.md foram copiados**

Run: `diff -q ~/.claude/CLAUDE.md claude-code/CLAUDE.md && ls claude-code/hooks | wc -l`
Expected: `diff` não imprime nada (arquivos idênticos) e a contagem é `16`.

- [ ] **Step 3: Criar `claude-code/plugins.manifest`**

```
# marketplaces: id<TAB>github-url
marketplace	claude-plugins-official	https://github.com/anthropics/claude-plugins-official
marketplace	context-mode	https://github.com/mksglu/context-mode
marketplace	thedotmack	https://github.com/thedotmack/claude-mem
# plugins: plugin-id@marketplace-id (instalados com escopo user)
plugin	skill-creator@claude-plugins-official
plugin	superpowers@claude-plugins-official
plugin	context-mode@context-mode
plugin	claude-mem@thedotmack
```

Salvar exatamente esse conteúdo (com tabs reais entre as colunas, não espaços) em `claude-code/plugins.manifest`.

- [ ] **Step 4: Adicionar assertions de conteúdo estático em `tests/smoke.sh`**

Adicionar, antes da linha `printf '\nSmoke tests passaram...'` (fim do arquivo):

```bash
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
```

- [ ] **Step 5: Rodar o smoke test e confirmar que passa**

Run: `./tests/smoke.sh`
Expected: todas as novas linhas `[ok]` aparecem, sem `[fail]`, exit code 0.

- [ ] **Step 6: Commit**

```bash
git add claude-code/CLAUDE.md claude-code/hooks claude-code/plugins.manifest tests/smoke.sh
git commit --no-gpg-sign -m "feat(claude-code): adiciona conteudo estatico do modulo compartilhado

- copia CLAUDE.md e os 16 hooks de ~/.claude para claude-code/
- cria plugins.manifest com marketplaces e plugins desta maquina
- estende smoke.sh com checagens de presenca desses arquivos

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Task 2: `claude-code/settings.template.json`

**Files:**
- Create: `claude-code/settings.template.json`
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: nada (fonte é `~/.claude/settings.json` desta máquina).
- Produces: `claude-code/settings.template.json`, com placeholders `{{NODE_BIN}}` e `{{CLAUDE_HOME}}`, consumido pelos Tasks 3 e 4 (renderização nos appliers).

- [ ] **Step 1: Gerar o template a partir do settings.json real, substituindo os dois paths hardcoded**

```bash
sed \
  -e 's#/var/home/linuxbrew/.linuxbrew/Cellar/node/26.5.0/bin/node#{{NODE_BIN}}#g' \
  -e 's#/home/jal/.claude/hooks/#{{CLAUDE_HOME}}/hooks/#g' \
  ~/.claude/settings.json > claude-code/settings.template.json
```

- [ ] **Step 2: Remover `enabledPlugins` e `extraKnownMarketplaces` do template**

Essas duas chaves refletem instalação local desta máquina — não fazem parte do módulo compartilhado. O `plugins.manifest` (Task 1) é a fonte de verdade para marketplaces/plugins; os appliers (Tasks 3 e 4) preservam o que já existir no destino para essas duas chaves e nunca as sobrescrevem com o template. Editar `claude-code/settings.template.json` manualmente removendo os blocos:

```json
  "enabledPlugins": { ... },
  "extraKnownMarketplaces": { ... },
```

(mantendo o restante do JSON válido — vírgulas ajustadas).

- [ ] **Step 3: Verificar que nenhum path desta máquina restou no template**

Run: `grep -E '/var/home/linuxbrew|/home/jal/.claude/hooks|enabledPlugins|extraKnownMarketplaces' claude-code/settings.template.json; echo "exit=$?"`
Expected: `exit=1` (grep não encontra nenhuma ocorrência — nenhum path hardcoded nem as duas chaves locais restaram).

- [ ] **Step 4: Verificar que o template é JSON válido (ignorando os placeholders, que quebrariam paths reais mas não a sintaxe JSON)**

Run: `jq empty claude-code/settings.template.json && echo "JSON valido"`
Expected: `JSON valido` impresso, sem erro do `jq`.

- [ ] **Step 5: Adicionar assertions em `tests/smoke.sh`**

```bash
assert_file_contains "$CLAUDE_CODE_DIR/settings.template.json" '{{NODE_BIN}}' "settings.template.json usa placeholder NODE_BIN"
assert_file_contains "$CLAUDE_CODE_DIR/settings.template.json" '{{CLAUDE_HOME}}' "settings.template.json usa placeholder CLAUDE_HOME"

if grep -qE '/var/home/linuxbrew|/home/jal/.claude/hooks|"enabledPlugins"|"extraKnownMarketplaces"' "$CLAUDE_CODE_DIR/settings.template.json"; then
  fail "settings.template.json contem path hardcoded ou chave local desta maquina"
else
  ok "settings.template.json nao vaza paths/chaves locais desta maquina"
fi

if command -v jq >/dev/null 2>&1; then
  jq empty "$CLAUDE_CODE_DIR/settings.template.json" >/dev/null 2>&1 && ok "settings.template.json e JSON valido" || fail "settings.template.json nao e JSON valido"
else
  skip "jq nao encontrado; validacao JSON de settings.template.json pulada"
fi
```

- [ ] **Step 6: Rodar o smoke test e confirmar que passa**

Run: `./tests/smoke.sh`
Expected: novas linhas `[ok]`, sem `[fail]`.

- [ ] **Step 7: Commit**

```bash
git add claude-code/settings.template.json tests/smoke.sh
git commit --no-gpg-sign -m "feat(claude-code): adiciona settings.template.json com placeholders

- gera template a partir do settings.json real, sem paths desta maquina
- remove enabledPlugins/extraKnownMarketplaces (geridos por plugins.manifest)
- estende smoke.sh para validar placeholders e ausencia de vazamento

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Task 3: `claude-code/apply-profile.sh` (applier bash/WSL)

**Files:**
- Create: `claude-code/apply-profile.sh`
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: `claude-code/CLAUDE.md`, `claude-code/hooks/*`, `claude-code/settings.template.json`, `claude-code/plugins.manifest` (Tasks 1-2); instalador nativo oficial `https://claude.ai/install.sh` (aceita `stable`/`latest`/versão específica como argumento — usamos sempre `stable`, já que o canal `latest` é o que às vezes quebra) e o subcomando `claude install <target>` do próprio CLI, já instalado, para reforçar o canal estável em execuções seguintes.
- Produces: `claude-code/apply-profile.sh` — contrato público descrito no cabeçalho deste plano (sem args, idempotente, nunca sai com código != 0), consumido pelo plano de `install.sh`. Também garante, como efeito colateral, que o Claude Code CLI esteja instalado e no canal `stable`.

- [ ] **Step 1: Escrever o script**

```bash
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
  cp -p "$MODULE_DIR"/hooks/* "$CLAUDE_HOME/hooks/"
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

  [ -n "$rendered" ] && rm -f "$rendered"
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
          claude plugin marketplace add "$b" || warn "Falhou adicionar marketplace $a ($b)"
        fi
        ;;
      plugin)
        if plugin_installed "$a"; then
          log "Plugin ja instalado: $a"
        else
          claude plugin install "$a" || warn "Falhou instalar plugin $a"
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
```

Salvar em `claude-code/apply-profile.sh` e `chmod +x claude-code/apply-profile.sh`.

- [ ] **Step 2: Escrever teste funcional manual num HOME sandbox (verificar que falha antes de existir o script)**

Antes de criar o arquivo do Step 1 (ou usando uma cópia temporariamente renomeada), rodar:

Run:
```bash
FAKE_HOME="$(mktemp -d)"
HOME="$FAKE_HOME" bash claude-code/apply-profile.sh
echo "exit=$?"
```

Expected (antes do Step 1 existir/estar executável): `bash: claude-code/apply-profile.sh: No such file or directory` ou erro de permissão — falha, confirmando que ainda não há implementação.

- [ ] **Step 3: Depois de escrito o Step 1, rodar o teste funcional e verificar que passa**

Run:
```bash
FAKE_HOME="$(mktemp -d)"
HOME="$FAKE_HOME" bash claude-code/apply-profile.sh
echo "exit=$?"
diff -q claude-code/CLAUDE.md "$FAKE_HOME/.claude/CLAUDE.md"
ls "$FAKE_HOME/.claude/hooks" | wc -l
test -x "$FAKE_HOME/.claude/hooks/pre-commit.js" && echo "hook executavel: ok"
if command -v jq >/dev/null 2>&1; then
  jq -e '.hooks.Stop' "$FAKE_HOME/.claude/settings.json" >/dev/null && echo "settings.json aplicado: ok"
  jq -r '.hooks.SessionStart[0].hooks[0].command' "$FAKE_HOME/.claude/settings.json"
fi
rm -rf "$FAKE_HOME"
```

Expected: `exit=0`; `diff` silencioso; contagem de hooks `16`; `hook executavel: ok`; `settings.json aplicado: ok`; o comando do primeiro hook de `SessionStart` contém um path de `node` resolvido (não `{{NODE_BIN}}` literal) e termina em `.../.claude/hooks/gsd-check-update.js` com o `$FAKE_HOME` no lugar de `/home/jal`. O log também mostra `Claude Code CLI ja instalado (...)` (esta máquina já tem `claude` no `PATH` real, que não muda — só `$HOME` é trocado pelo sandbox) seguido de `Claude Code CLI disponivel: ...` com a versão atual.

- [ ] **Step 4: Testar idempotência e preservação de `enabledPlugins`/`extraKnownMarketplaces` do destino**

Run:
```bash
FAKE_HOME="$(mktemp -d)"
mkdir -p "$FAKE_HOME/.claude"
echo '{"enabledPlugins":{"meu-plugin@algo":true},"theme":"custom-antigo"}' > "$FAKE_HOME/.claude/settings.json"

HOME="$FAKE_HOME" bash claude-code/apply-profile.sh
HOME="$FAKE_HOME" bash claude-code/apply-profile.sh
echo "exit=$?"

jq -e '.enabledPlugins["meu-plugin@algo"] == true' "$FAKE_HOME/.claude/settings.json" && echo "enabledPlugins preservado: ok"
jq -r '.theme' "$FAKE_HOME/.claude/settings.json"
ls "$FAKE_HOME/.claude/backups" | wc -l

rm -rf "$FAKE_HOME"
```

Expected: segunda execução também termina com `exit=0`; `enabledPlugins preservado: ok`; `.theme` agora reflete o valor do template (`dark-ansi`, não mais `custom-antigo` — o template é autoritativo para chaves que ele define); a pasta `backups` contém pelo menos 1 arquivo (o `settings.json` original com `theme: custom-antigo` foi salvo antes de ser sobrescrito) — como as duas execuções rodam no mesmo segundo, pode haver só 1 arquivo de backup (nome baseado em `date +%s`); isso é aceitável, não é uma falha do teste.

Nota: como `claude` já está instalado nesta máquina, cada execução chama `claude install stable` de verdade (rede real, comando idempotente do próprio CLI) — é esperado e é exatamente o comportamento que se quer validar (o applier reforça o canal estável a cada aplicação, não só na primeira instalação).

- [ ] **Step 5: Adicionar syntax-check em `tests/smoke.sh`**

```bash
CLAUDE_CODE_APPLY_SH="$ROOT_DIR/claude-code/apply-profile.sh"

bash -n "$CLAUDE_CODE_APPLY_SH"
ok "claude-code/apply-profile.sh tem sintaxe Bash valida"

assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'set -uo pipefail' "apply-profile.sh nao usa set -e (nao pode abortar o chamador)"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'exit 0' "apply-profile.sh sempre termina com exit 0"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" '.[0] * .[1]' "apply-profile.sh mescla settings.json existente com o template"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'install_claude_cli()' "apply-profile.sh instala/atualiza o Claude Code CLI"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'install.sh | bash -s stable' "apply-profile.sh instala o Claude Code CLI pinado no canal stable"
assert_file_contains "$CLAUDE_CODE_APPLY_SH" 'claude install stable' "apply-profile.sh reforca o canal stable em instalacoes existentes"
```

(usar `VALIDATE_WINDOWS_PS1`/`VALIDATE_WSL_SH` já como referência de variável no topo do arquivo — seguir o mesmo padrão, declarando `CLAUDE_CODE_APPLY_SH` junto das outras variáveis de path no início de `tests/smoke.sh`.)

- [ ] **Step 6: Rodar o smoke test e confirmar que passa**

Run: `./tests/smoke.sh`
Expected: novas linhas `[ok]`, sem `[fail]`.

- [ ] **Step 7: Commit**

```bash
git add claude-code/apply-profile.sh tests/smoke.sh
git commit --no-gpg-sign -m "feat(claude-code): adiciona apply-profile.sh idempotente

- copia CLAUDE.md e hooks, renderiza e mescla settings.json sem sobrescrever
  enabledPlugins/extraKnownMarketplaces do destino
- instala o Claude Code CLI via installer oficial pinado no canal stable
  (ou reforca o canal stable se ja instalado, corrigindo drift do latest)
- instala marketplaces/plugins do plugins.manifest so quando ausentes
- nunca sai com erro: toda falha interna vira warning nao fatal

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Task 4: `claude-code/apply-profile.ps1` (applier PowerShell/Windows)

**Files:**
- Create: `claude-code/apply-profile.ps1`
- Modify: `tests/smoke.sh`

**Interfaces:**
- Consumes: `claude-code/CLAUDE.md`, `claude-code/hooks/*`, `claude-code/settings.template.json`, `claude-code/plugins.manifest` (Tasks 1-2); instalador nativo oficial `https://claude.ai/install.ps1` (script parametrizado, `-Target stable|latest|<versão>` — o default do próprio script é `latest`, por isso passamos `-Target stable` explicitamente) e o subcomando `claude install <target>` do CLI já instalado, para reforçar o canal estável em execuções seguintes.
- Produces: `claude-code/apply-profile.ps1` — contrato público descrito no cabeçalho deste plano (sem parâmetros, idempotente, nunca lança erro terminante), consumido pelo plano de `windows/setp-windows.ps1`. Também garante, como efeito colateral, que o Claude Code CLI esteja instalado e no canal `stable`.

- [ ] **Step 1: Escrever o script**

```powershell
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
    New-Item -ItemType Directory -Force -Path $ClaudeHome | Out-Null
    Copy-Item -Path (Join-Path $ModuleDir "CLAUDE.md") -Destination (Join-Path $ClaudeHome "CLAUDE.md") -Force
}

function Copy-Hooks {
    $targetHooks = Join-Path $ClaudeHome "hooks"
    New-Item -ItemType Directory -Force -Path $targetHooks | Out-Null
    Copy-Item -Path (Join-Path $ModuleDir "hooks\*") -Destination $targetHooks -Force
}

function Backup-Settings {
    $target = Join-Path $ClaudeHome "settings.json"
    if (Test-Path $target) {
        New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
        $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        Copy-Item -Path $target -Destination (Join-Path $BackupDir "settings.json.backup.$stamp") -Force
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

    foreach ($key in $templateData.Keys) {
        $existing[$key] = $templateData[$key]
    }

    New-Item -ItemType Directory -Force -Path $ClaudeHome | Out-Null
    ($existing | ConvertTo-Json -Depth 20) | Set-Content -Path $target -Encoding utf8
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
                Invoke-ProfileStep "Adicionar marketplace $id" { & claude plugin marketplace add $url }
            }
        } elseif ($kind -eq "plugin") {
            $id = $fields[1]
            if (Test-PluginInstalled $id) {
                Write-ProfileLog "Plugin ja instalado: $id"
            } else {
                Invoke-ProfileStep "Instalar plugin $id" { & claude plugin install $id }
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
```

Salvar em `claude-code/apply-profile.ps1`.

- [ ] **Step 2: Confirmar que `pwsh` está disponível para testar (senão, pular Steps 3-4 como `skip`, mesmo padrão de `tests/smoke.sh`)**

Run: `command -v pwsh`
Expected: um path é impresso. Se não houver `pwsh` instalado neste ambiente, marcar os Steps 3 e 4 como pulados e seguir para o Step 5 (o CI/dev-machine sem `pwsh` só valida sintaticamente via `tests/smoke.sh`, igual já acontece hoje para `setp-windows.ps1`).

- [ ] **Step 3: Testar aplicação básica num USERPROFILE sandbox**

Run:
```bash
FAKE_PROFILE="$(mktemp -d)"
pwsh -NoProfile -Command "
  \$env:USERPROFILE = '$FAKE_PROFILE'
  & '$(pwd)/claude-code/apply-profile.ps1'
  exit \$LASTEXITCODE
"
echo "exit=$?"
diff -q claude-code/CLAUDE.md "$FAKE_PROFILE/.claude/CLAUDE.md"
ls "$FAKE_PROFILE/.claude/hooks" | wc -l
pwsh -NoProfile -Command "(Get-Content '$FAKE_PROFILE/.claude/settings.json' -Raw | ConvertFrom-Json).hooks.Stop -ne \$null"
rm -rf "$FAKE_PROFILE"
```

Expected: `exit=0`; `diff` silencioso; contagem de hooks `16`; último comando imprime `True`. O log também mostra `Claude Code CLI ja instalado...` seguido de `Claude Code CLI disponivel em ...` (`Get-Command claude` enxerga o mesmo `claude` já instalado nesta máquina via `$env:PATH`, que não muda — só `$env:USERPROFILE` é trocado pelo sandbox).

- [ ] **Step 4: Testar idempotência e preservação de `enabledPlugins` do destino**

Run:
```bash
FAKE_PROFILE="$(mktemp -d)"
mkdir -p "$FAKE_PROFILE/.claude"
echo '{"enabledPlugins":{"meu-plugin@algo":true},"theme":"custom-antigo"}' > "$FAKE_PROFILE/.claude/settings.json"

pwsh -NoProfile -Command "
  \$env:USERPROFILE = '$FAKE_PROFILE'
  & '$(pwd)/claude-code/apply-profile.ps1'
  & '$(pwd)/claude-code/apply-profile.ps1'
  exit \$LASTEXITCODE
"
echo "exit=$?"

pwsh -NoProfile -Command "
  \$data = Get-Content '$FAKE_PROFILE/.claude/settings.json' -Raw | ConvertFrom-Json
  \$data.enabledPlugins.'meu-plugin@algo'
  \$data.theme
"
rm -rf "$FAKE_PROFILE"
```

Expected: `exit=0` na segunda execução também; `meu-plugin@algo` preservado como `True`; `theme` reflete o valor do template (`dark-ansi`).

Nota: como `claude` já está instalado nesta máquina, cada execução chama `claude install stable` de verdade (rede real, comando idempotente do próprio CLI) — esperado, mesmo comportamento validado no applier bash (Task 3).

- [ ] **Step 5: Adicionar syntax-check em `tests/smoke.sh`**

```bash
CLAUDE_CODE_APPLY_PS1="$ROOT_DIR/claude-code/apply-profile.ps1"

if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -Command "\$null = [System.Management.Automation.Language.Parser]::ParseFile('$CLAUDE_CODE_APPLY_PS1', [ref]\$null, [ref]\$errors); if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }"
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
```

(declarar `CLAUDE_CODE_APPLY_PS1` junto das outras variáveis de path no topo de `tests/smoke.sh`, ao lado de `WINDOWS_PS1`.)

- [ ] **Step 6: Rodar o smoke test e confirmar que passa**

Run: `./tests/smoke.sh`
Expected: novas linhas `[ok]` (ou `[skip]` se `pwsh` ausente), sem `[fail]`.

- [ ] **Step 7: Commit**

```bash
git add claude-code/apply-profile.ps1 tests/smoke.sh
git commit --no-gpg-sign -m "feat(claude-code): adiciona apply-profile.ps1 idempotente

- espelha apply-profile.sh em PowerShell, sem dependencia de jq
- mescla settings.json via ConvertFrom-Json -AsHashtable preservando
  enabledPlugins/extraKnownMarketplaces do destino
- instala o Claude Code CLI via installer oficial com -Target stable
  (o script upstream usa 'latest' por default; forcamos stable) ou
  reforca o canal stable se ja instalado
- nunca lanca erro terminante: toda falha interna vira warning

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Task 5: Validação de instalação do perfil Claude Code

**Files:**
- Modify: `tests/validate-wsl.sh`
- Modify: `tests/validate-windows.ps1`

**Interfaces:**
- Consumes: `claude-code/apply-profile.sh` e `claude-code/apply-profile.ps1` (Tasks 3-4), já aplicados numa máquina real.
- Produces: nada consumido por outro plano — este é o fim da cadeia de testes deste componente.

- [ ] **Step 1: Adicionar seção de validação em `tests/validate-wsl.sh`**

Adicionar depois da seção `== Helpers ==` (antes do `printf '\nResultado: ...'` final):

```bash
printf '\n== Claude Code ==\n'
check_command claude "Claude Code CLI"

if [ -f "$HOME/.claude/CLAUDE.md" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/../claude-code/CLAUDE.md" ]; then
  if diff -q "$(dirname "${BASH_SOURCE[0]}")/../claude-code/CLAUDE.md" "$HOME/.claude/CLAUDE.md" >/dev/null 2>&1; then
    ok "CLAUDE.md em ~/.claude identico ao do repositorio"
  else
    bad "CLAUDE.md em ~/.claude diverge do repositorio (rode claude-code/apply-profile.sh de novo)"
  fi
else
  bad "CLAUDE.md nao encontrado em ~/.claude ou no repositorio"
fi

if [ -d "$HOME/.claude/hooks" ]; then
  ok "diretorio de hooks existe em ~/.claude/hooks"
else
  bad "diretorio de hooks nao encontrado em ~/.claude/hooks"
fi
```

- [ ] **Step 2: Adicionar seção equivalente em `tests/validate-windows.ps1`**

Adicionar depois da seção `== Configs geradas ==` (antes de `== Spark / Hadoop Windows ==`):

```powershell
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
```

- [ ] **Step 3: Rodar `bash -n`/parse-check nos dois validadores**

Run: `bash -n tests/validate-wsl.sh && echo "bash ok"`
Expected: `bash ok`, sem erro de sintaxe.

Run: `command -v pwsh >/dev/null 2>&1 && pwsh -NoProfile -Command "\$null = [System.Management.Automation.Language.Parser]::ParseFile('tests/validate-windows.ps1', [ref]\$null, [ref]\$errors); if (\$errors.Count -gt 0) { \$errors | ForEach-Object { Write-Error \$_.Message }; exit 1 }; Write-Host 'pwsh ok'"`
Expected: `pwsh ok` (ou nenhuma saída se `pwsh` não estiver instalado neste ambiente — nesse caso, ok pular).

- [ ] **Step 4: Rodar o smoke test completo do repositório**

Run: `./tests/smoke.sh`
Expected: todas as linhas `[ok]` (as novas seções de `validate-wsl.sh`/`validate-windows.ps1` não são exercitadas pelo smoke test em si, só a sintaxe geral — a suíte inteira ainda deve passar).

- [ ] **Step 5: Commit**

```bash
git add tests/validate-wsl.sh tests/validate-windows.ps1
git commit --no-gpg-sign -m "test(claude-code): valida perfil Claude Code apos instalacao

- confere presenca do CLI claude e paridade do CLAUDE.md instalado vs repo
- confere existencia do diretorio de hooks em ambos os validadores de SO

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ"
```

---

## Self-Review

**1. Cobertura da spec (Componente 3):**
- Estrutura `claude-code/{CLAUDE.md, settings.template.json, hooks/, plugins.manifest, apply-profile.sh, apply-profile.ps1}` — coberta pelos Tasks 1-4.
- Placeholders `{{HOME}}`/`{{NODE_BIN}}` resolvidos em tempo de instalação — coberto pelo Task 2 (geração do template) e Tasks 3-4 (resolução via `command -v node`/`Get-Command node` e `$HOME`/`$env:USERPROFILE`). Nota: a spec cita `{{HOME}}` como exemplo genérico; a implementação usa `{{CLAUDE_HOME}}` (mais específico — resolve direto para `~/.claude`/`%USERPROFILE%\.claude`, evitando ambiguidade de onde o home entra no path).
- Hooks copiados como estão — Task 1.
- `plugins.manifest` com marketplaces/plugins reais desta máquina, applier roda `claude plugin marketplace add`/`claude plugin install` — Tasks 1 e 3-4.
- Idempotência (backup antes de sobrescrever, nunca duplica blocos, nunca reinstala) — Tasks 3-4, testado explicitamente nos Steps de idempotência.
- Nunca toca em `history.jsonl`/`sessions/`/`projects/`/`file-history/`/`.credentials.json` — os appliers só escrevem em `CLAUDE.md`, `hooks/`, `settings.json` e via `claude plugin ...` (que gerencia `plugins/` por conta própria); nenhum código do plano toca nos diretórios proibidos. Confirmado por inspeção do script.
- Testes estendidos em `tests/smoke.sh`, `tests/validate-windows.ps1`, `tests/validate-wsl.sh` — Tasks 1-5.
- **Adicional (fora da spec original, pedido explícito do dono do repo nesta conversa):** os dois appliers instalam o Claude Code CLI se ausente e reforçam o canal `stable` em toda execução (mesmo se já instalado), evitando o canal `latest`, que às vezes vem quebrado — `install_claude_cli`/`Install-ClaudeCli`, Tasks 3-4.

**2. Scan de placeholders:** nenhum "TBD"/"TODO"/"implementar depois" no plano; todo código é completo e executável como escrito.

**3. Consistência de tipos/nomes:** `apply_claude_md`/`apply_hooks`/`apply_settings`/`apply_plugins_manifest` (bash) e `Copy-ClaudeMd`/`Copy-Hooks`/`Apply-Settings`/`Apply-PluginsManifest` (PowerShell) nomeados de forma paralela nos dois appliers; `MODULE_DIR`/`$ModuleDir` e `CLAUDE_HOME`/`$ClaudeHome` usados consistentemente em todas as funções de cada script.

**Correção em relação à diretiva original:** a diretiva mencionava "3 comandos" apontando para o Node hardcoded em `settings.json`; a contagem real no arquivo (lido diretamente) é 7 ocorrências (`SessionStart` ×1, `PostToolUse` ×2, `PreToolUse` ×3, `statusLine` ×1). O Task 2 usa substituição global por string literal (`sed -e 's#.../node#{{NODE_BIN}}#g'`) em vez de editar ocorrência por ocorrência, então o plano é correto independente da contagem exata.

**Risco não coberto por este plano (fora de escopo, registrado para os outros dois planos ou para o dono do repo decidir depois):** o hook `Notification` do `settings.json` roda `notify-send 'Claude Code' 'Precisa do seu input'`, que não existe no Windows — depois de aplicado lá, essa notificação especificamente vai falhar silenciosamente (o hook em si não é fatal para o Claude Code, só não notifica). Nenhuma ação tomada neste plano; mencionar ao usuário.
