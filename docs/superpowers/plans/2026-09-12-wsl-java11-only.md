# WSL Java 11 Only Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `install.sh` deixa de instalar Java 17, passa a instalar só Java 11 (o Java que o projeto DataViva exige), e chama o applier compartilhado do Claude Code como uma das últimas etapas do setup.

**Architecture:** Mudança cirúrgica em três arquivos existentes (`install.sh`, `tests/validate-wsl.sh`, `README.md`) mais uma extensão do arquivo de smoke test estático (`tests/smoke.sh`) que já faz grep de conteúdo contra os outros arquivos. Nenhum arquivo novo é criado. Cada tarefa segue o padrão TDD já estabelecido neste repo: `tests/smoke.sh` funciona como o "test file" — ele faz `assert_file_contains`/`assert_file_not_contains` contra o conteúdo literal de `install.sh`, `tests/validate-wsl.sh` e `README.md`, sem executar nada nem alterar o sistema. Por isso, em cada tarefa, o primeiro passo é sempre atualizar as asserções do `tests/smoke.sh` (vermelho), depois editar o arquivo alvo (verde).

**Tech Stack:** Bash (`set -euo pipefail`), grep/POSIX shell puro em `tests/smoke.sh`, sem dependências novas.

**Spec:** `docs/superpowers/specs/2026-09-11-windows-wsl-role-split-design.md` (Componente 2, seção "Testes" e seção "Riscos e decisões registradas" — item "Java 17 no WSL: removido").

## Global Constraints

- O WSL agora serve exclusivamente o projeto DataViva — não é mais um ambiente de uso geral (spec, Contexto).
- Só o Java 11 é instalado no WSL; o `JAVA_HOME`/default do terminal passa a apontar pro mesmo Java 11 (spec, Componente 2).
- O Spark já usa Java 11 fixo via `spark-env.sh` e **não muda** (spec, Componente 2) — a variável `JAVA_11_HOME` continua existindo porque `install_apache_spark()` depende dela.
- Resto da stack do WSL (Node, Python, Go, Docker, bancos locais) continua igual — não é escopo deste plano.
- Se o applier do Claude Code (`claude-code/apply-profile.sh`) falhar ou ainda não existir, o restante do setup não pode ser abortado — erro não fatal, com aviso claro no log (spec, "Fluxo de execução", item 3).
- Commits neste repo seguem Conventional Commits (`tipo(escopo): descrição`), com `--no-gpg-sign` e sem trailer `Co-Authored-By`, por instrução global do usuário.

---

## Task 1: Remover Java 17 de `install.sh`

**Files:**
- Modify: `install.sh:439-476` (`install_java_jdks`), `install.sh:570-571` (mensagens finais de `install_apache_spark`), `install.sh:889-891` (bloco `[Java]` de `create_dev_doctor`)
- Modify: `tests/smoke.sh` (novo helper `assert_file_not_contains` + asserções de Java atualizadas)

**Interfaces:**
- Consumes: `java_home_for_major(major)` (já existe, `install.sh:137-153`, não muda), `prepend_path_once(path)` (`install.sh:128-135`, não muda), `upsert_shell_block(file, marker, content)` (`install.sh:95-126`, não muda), `log`/`warn`/`error` (`install.sh:35-46`, não mudam).
- Produces: `install_java_jdks()` continua exportando `JAVA_11_HOME` e `JAVA_HOME` (agora iguais) para uso por `install_apache_spark()` (Task 4 do módulo Spark, já existente, não muda) e por `create_dev_doctor()`. `JAVA_17_HOME` deixa de existir em qualquer forma no arquivo.

- [ ] **Step 1: Atualizar as asserções de Java em `tests/smoke.sh` (teste primeiro, vai falhar)**

Adicione o helper `assert_file_not_contains` logo depois de `assert_file_matches` (depois da linha 52 atual, antes de `bash -n "$INSTALL_SH"`):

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

Substitua estas duas linhas existentes:

```bash
assert_file_contains "$INSTALL_SH" 'openjdk-11-jdk openjdk-17-jdk' "install.sh instala JDKs 11 e 17 via APT"
assert_file_contains "$INSTALL_SH" 'sudo update-alternatives --set java "$JAVA_17_HOME/bin/java"' "install.sh define Java 17 como default"
```

por estas quatro:

```bash
assert_file_contains "$INSTALL_SH" 'sudo apt-get install -y openjdk-11-jdk' "install.sh instala so o JDK 11 via APT"
assert_file_not_contains "$INSTALL_SH" 'openjdk-17-jdk' "install.sh nao instala mais JDK 17"
assert_file_contains "$INSTALL_SH" 'sudo update-alternatives --set java "$JAVA_11_HOME/bin/java"' "install.sh define Java 11 como default"
assert_file_not_contains "$INSTALL_SH" 'JAVA_17_HOME' "install.sh nao referencia mais JAVA_17_HOME"
```

A linha `assert_file_contains "$INSTALL_SH" 'export JAVA_11_HOME=' "install.sh exporta JAVA_11_HOME"` já existe e continua válida — não mude. A linha `assert_file_contains "$INSTALL_SH" 'export JAVA_17_HOME=' "install.sh exporta JAVA_17_HOME"` deve ser **removida** (o novo `assert_file_not_contains "$INSTALL_SH" 'JAVA_17_HOME' ...` acima já cobre essa garantia de forma mais forte).

- [ ] **Step 2: Rodar o smoke test e confirmar que falha nos pontos certos**

Run: `./tests/smoke.sh`
Expected: FAIL em `install.sh nao instala mais JDK 17` e `install.sh define Java 11 como default` e `install.sh nao referencia mais JAVA_17_HOME` (porque `install.sh` ainda não mudou). As outras asserções continuam passando.

- [ ] **Step 3: Reescrever `install_java_jdks()` em `install.sh:439-476`**

Substitua a função inteira por:

```bash
install_java_jdks() {
  log "Instalando OpenJDK 11 como Java padrao do WSL..."

  sudo apt-get install -y openjdk-11-jdk

  JAVA_11_HOME="$(java_home_for_major 11)"

  if [ -z "$JAVA_11_HOME" ] || [ ! -x "$JAVA_11_HOME/bin/java" ]; then
    error "Java 11 nao foi encontrado depois da instalacao."
  fi

  sudo update-alternatives --set java "$JAVA_11_HOME/bin/java"
  sudo update-alternatives --set javac "$JAVA_11_HOME/bin/javac"
  sudo update-alternatives --set jar "$JAVA_11_HOME/bin/jar" || true

  export JAVA_HOME="$JAVA_11_HOME"
  prepend_path_once "$JAVA_HOME/bin"

  local java_block
  java_block="export JAVA_11_HOME=\"$JAVA_11_HOME\"
export JAVA_HOME=\"\$JAVA_11_HOME\"
case \":\$PATH:\" in
  *\":\$JAVA_HOME/bin:\"*) ;;
  *) export PATH=\"\$JAVA_HOME/bin:\$PATH\" ;;
esac"

  upsert_shell_block "$HOME/.zshrc" "WSL DEV ENV - JAVA" "$java_block"
  upsert_shell_block "$HOME/.bashrc" "WSL DEV ENV - JAVA" "$java_block"

  log "Java 11 configurado como padrao do WSL (unico JDK instalado, tambem usado pelo Spark): $JAVA_11_HOME"
}
```

`JAVA_11_HOME` continua sendo exportado de propósito: `install_apache_spark()` (`install.sh:498-503` e `install.sh:543`) depende desse nome exato de variável para o fallback via `java_home_for_major 11` e para escrever `conf/spark-env.sh` — não renomeie.

- [ ] **Step 4: Atualizar as mensagens finais de `install_apache_spark()` em `install.sh:570-571`**

Troque:

```bash
  warn "Spark configurado para usar Java 11 em: $JAVA_11_HOME"
  warn "O Java padrao do terminal continua sendo o Java 17."
```

por:

```bash
  warn "Spark configurado para usar Java 11 em: $JAVA_11_HOME"
  log "O Java padrao do terminal tambem e o Java 11 (unico JDK instalado neste WSL)."
```

- [ ] **Step 5: Remover a linha de `JAVA_17_HOME` do diagnóstico `dev-doctor` em `install.sh:889-891`**

Dentro do heredoc de `create_dev_doctor()`, troque:

```bash
echo "JAVA_HOME=${JAVA_HOME:-}"
echo "JAVA_11_HOME=${JAVA_11_HOME:-}"
echo "JAVA_17_HOME=${JAVA_17_HOME:-}"
```

por:

```bash
echo "JAVA_HOME=${JAVA_HOME:-}"
echo "JAVA_11_HOME=${JAVA_11_HOME:-}"
```

- [ ] **Step 6: Checar sintaxe e rodar o smoke test de novo**

Run: `bash -n install.sh && ./tests/smoke.sh`
Expected: `install.sh tem sintaxe Bash valida` OK, e todas as asserções de Java em `tests/smoke.sh` passam (nenhum `[fail]`, script termina com "Smoke tests passaram").

- [ ] **Step 7: Commit**

```bash
git add install.sh tests/smoke.sh
git commit --no-gpg-sign -m "$(command cat <<'EOF'
refactor(wsl): remove java 17 e deixa so java 11 no install.sh

- install_java_jdks instala e configura so o openjdk-11-jdk como default
- install_apache_spark e create_dev_doctor param de referenciar JAVA_17_HOME
- tests/smoke.sh confere que JAVA_17_HOME nao aparece mais no script

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ
EOF
)"
```

---

## Task 2: Atualizar `tests/validate-wsl.sh` para Java 11 como default

**Files:**
- Modify: `tests/validate-wsl.sh:230-270` (seção `== Java ==`)
- Modify: `tests/smoke.sh` (asserção que confere o texto de `validate-wsl.sh`)

**Interfaces:**
- Consumes: `java_home_for_major()` local já duplicada em `tests/validate-wsl.sh:107-123` (idêntica à de `install.sh`, não muda), `check_command`, `check_not_windows_path`, `check_command_not_windows_path` (helpers já existentes no próprio arquivo, não mudam).
- Produces: nenhuma interface nova consumida por outro arquivo — `tests/validate-wsl.sh` é um script de validação standalone, rodado manualmente dentro do WSL depois do setup.

- [ ] **Step 1: Atualizar a asserção correspondente em `tests/smoke.sh` (teste primeiro, vai falhar)**

Troque a linha:

```bash
assert_file_contains "$VALIDATE_WSL_SH" 'Java default e 17' "validador WSL confere Java 17 default"
```

por:

```bash
assert_file_contains "$VALIDATE_WSL_SH" 'Java default e 11' "validador WSL confere Java 11 default"
```

- [ ] **Step 2: Rodar o smoke test e confirmar que falha**

Run: `./tests/smoke.sh`
Expected: FAIL em `validador WSL confere Java 11 default` (porque `tests/validate-wsl.sh` ainda diz "17").

- [ ] **Step 3: Reescrever a seção `== Java ==` em `tests/validate-wsl.sh:230-270`**

Substitua o bloco inteiro (da linha `printf '\n== Java ==\n'` até a linha que fecha o `if [ "${JAVA_HOME:-}" = "${JAVA_17_HOME:-}" ]; then ... fi` antes de `printf '\n== Spark ==\n'`) por:

```bash
printf '\n== Java ==\n'
JAVA_11_HOME="${JAVA_11_HOME:-$(java_home_for_major 11)}"
JAVA_HOME="${JAVA_HOME:-$JAVA_11_HOME}"

check_command java "Java"
check_command javac "javac"
check_command_not_windows_path java "Java"
check_command_not_windows_path javac "javac"

if java -version >/tmp/dev-setup-java.out 2>&1; then
  ok "java responde"
else
  bad "java nao respondeu"
  sed 's/^/  /' /tmp/dev-setup-java.out >&2
fi

if java -version 2>&1 | grep -q 'version "11\.'; then
  ok "Java default e 11"
else
  bad "Java default nao parece ser 11"
  java -version 2>&1 | sed 's/^/  /' >&2
fi

if [ -n "${JAVA_11_HOME:-}" ] && [ -x "$JAVA_11_HOME/bin/java" ]; then
  check_not_windows_path "JAVA_11_HOME" "$JAVA_11_HOME"
else
  bad "JAVA_11_HOME nao definido ou invalido"
fi

if [ "${JAVA_HOME:-}" = "${JAVA_11_HOME:-}" ]; then
  check_not_windows_path "JAVA_HOME" "$JAVA_HOME"
else
  bad "JAVA_HOME nao aponta para JAVA_11_HOME"
fi
```

Não mexa na seção `== Spark ==` logo em seguida (`tests/validate-wsl.sh:272-298`) — ela já usa `$JAVA_11_HOME`, que continua existindo sem mudança de nome.

- [ ] **Step 4: Checar sintaxe e rodar o smoke test de novo**

Run: `bash -n tests/validate-wsl.sh && ./tests/smoke.sh`
Expected: `validate-wsl.sh tem sintaxe Bash valida` OK, `validador WSL confere Java 11 default` OK, smoke test termina sem `[fail]`.

Nota: a validação funcional completa deste arquivo (rodar de verdade `./tests/validate-wsl.sh` contra um WSL já provisionado) só é possível depois que a Task 1 deste plano rodar num WSL real — isso fica para a fase de "Rollout / validação antes da formatação real" descrita na spec, fora do escopo deste plano.

- [ ] **Step 5: Commit**

```bash
git add tests/validate-wsl.sh tests/smoke.sh
git commit --no-gpg-sign -m "$(command cat <<'EOF'
test(wsl): atualiza validate-wsl.sh para java 11 como default

- secao Java do validador confere versao 11 em vez de 17
- remove checagem de JAVA_17_HOME, que nao existe mais

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ
EOF
)"
```

---

## Task 3: Atualizar `README.md` (Java 11 único + WSL dedicado ao DataViva)

**Files:**
- Modify: `README.md:66-82` (seção "O que este setup instala no WSL")
- Modify: `README.md:222-223` (seção "Spark para ETL")
- Modify: `README.md:678-729` (seção "Java e Spark")
- Modify: `tests/smoke.sh` (duas novas asserções de README)

**Interfaces:**
- Consumes: nada (documentação pura).
- Produces: nada consumido por código — `tests/smoke.sh` passa a exigir que o README contenha certas strings.

- [ ] **Step 1: Adicionar as novas asserções de README em `tests/smoke.sh` (teste primeiro, vai falhar)**

Depois da linha `assert_file_contains "$README" 'validate-windows.ps1' "README documenta validador Windows"`, adicione:

```bash
assert_file_contains "$README" 'dedicado ao projeto DataViva' "README documenta WSL dedicado ao DataViva"
assert_file_not_contains "$README" 'JAVA_17_HOME' "README nao referencia mais JAVA_17_HOME"
```

(depende do helper `assert_file_not_contains` adicionado na Task 1 deste plano — se você está executando as tarefas fora de ordem, adicione o helper primeiro, como no Step 1 da Task 1.)

- [ ] **Step 2: Rodar o smoke test e confirmar que falha**

Run: `./tests/smoke.sh`
Expected: FAIL em `README documenta WSL dedicado ao DataViva` e `README nao referencia mais JAVA_17_HOME`.

- [ ] **Step 3: Atualizar `README.md:66-82` — seção "O que este setup instala no WSL"**

Troque:

```markdown
## O que este setup instala no WSL

O script `install.sh` prepara:

- Git
- Zsh + Oh My Zsh
- Docker Engine + Docker Compose
- clientes Postgres e MySQL
- Node.js via NVM
- npm, pnpm e yarn
- TypeScript, ts-node, tsx, ESLint, Prettier, Vite, live-server, htmlhint e stylelint
- OpenJDK 11 e 17 via APT
- Apache Spark opcional via tarball Apache, usando Java 11 sem trocar o Java 17 padrao
- Python 3, pip, venv, pipx e Poetry
- Go
- infraestrutura local de bancos via Docker Compose
- aliases e helpers para uso diario
```

por:

```markdown
## O que este setup instala no WSL

Este WSL e um ambiente **isolado e dedicado ao projeto DataViva** — nao e um ambiente de uso geral. O script `install.sh` prepara:

- Git
- Zsh + Oh My Zsh
- Docker Engine + Docker Compose
- clientes Postgres e MySQL
- Node.js via NVM
- npm, pnpm e yarn
- TypeScript, ts-node, tsx, ESLint, Prettier, Vite, live-server, htmlhint e stylelint
- OpenJDK 11 via APT (unico Java deste WSL, exigido pelo DataViva)
- Apache Spark opcional via tarball Apache, usando o mesmo Java 11 que ja e o padrao do terminal
- Python 3, pip, venv, pipx e Poetry
- Go
- infraestrutura local de bancos via Docker Compose
- aliases e helpers para uso diario
- perfil compartilhado do Claude Code (`claude-code/apply-profile.sh`)
```

- [ ] **Step 4: Atualizar `README.md:222-223` — seção "Spark para ETL"**

Troque:

```markdown
- no WSL, fixa o Spark para usar OpenJDK 11 em `conf/spark-env.sh` sem trocar o Java padrao do terminal, que continua no Java 17
```

por:

```markdown
- no WSL, fixa o Spark para usar OpenJDK 11 em `conf/spark-env.sh`, o mesmo Java que ja e o padrao do terminal
```

- [ ] **Step 5: Reescrever `README.md:678-729` — seção "Java e Spark"**

Substitua a seção inteira, do heading `## Java e Spark` até a linha `O Spark fica configurado para usar Java 11 em \`conf/spark-env.sh\`, sem mudar o Java padrao do terminal.` (inclusive), por:

```markdown
## Java e Spark

Versao instalada:

- Java 11

Este WSL e dedicado ao projeto DataViva, que exige Java 11 — por isso e o unico JDK instalado neste ambiente, e ja e o padrao do terminal.

Ver a versao atual:

```bash
java -version
javac -version
```

Ver o caminho configurado:

```bash
echo "$JAVA_11_HOME"
echo "$JAVA_HOME"
```

Verificar o Java usado pelo Spark:

```bash
grep JAVA_HOME "$SPARK_HOME/conf/spark-env.sh"
```

Instalar Apache Spark opcionalmente:

```bash
INSTALL_SPARK_SELECTED=true ./install.sh
```

Se o download do Spark estiver lento ou caindo, force um mirror especifico:

```bash
SPARK_URL="https://apache.osuosl.org/spark/spark-3.5.1/spark-3.5.1-bin-hadoop3.tgz" ./install.sh
```

Para medir a velocidade de um mirror antes de reinstalar:

```bash
curl -L -o /dev/null -w "speed=%{speed_download} bytes/s time=%{time_total}s\n" \
  https://dlcdn.apache.org/spark/spark-3.5.1/spark-3.5.1-bin-hadoop3.tgz
```

O Spark fica configurado para usar Java 11 em `conf/spark-env.sh`, o mesmo Java que ja e o padrao do terminal.
```

- [ ] **Step 6: Rodar o smoke test de novo**

Run: `./tests/smoke.sh`
Expected: nenhuma asserção falha; script termina com "Smoke tests passaram".

- [ ] **Step 7: Commit**

```bash
git add README.md tests/smoke.sh
git commit --no-gpg-sign -m "$(command cat <<'EOF'
docs(wsl): atualiza readme para java 11 unico e wsl dedicado ao dataviva

- secoes de instalacao, Spark e Java refletem so o JDK 11
- deixa explicito que este WSL serve so o projeto DataViva

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ
EOF
)"
```

---

## Task 4: Chamar o applier do Claude Code ao final de `install.sh`

**Files:**
- Modify: `install.sh:958-959` (nova função `apply_claude_code_profile`, inserida entre `create_aliases` e `main`)
- Modify: `install.sh:1026-1049` (`main()`, nova chamada)
- Modify: `tests/smoke.sh` (duas novas asserções)

**Interfaces:**
- Consumes: contrato externo `claude-code/apply-profile.sh` (raiz do repo, definido por outro plano em paralelo — script bash executável, sem argumentos obrigatórios, idempotente, e que **nunca** deve terminar com exit code diferente de zero por conta própria; qualquer falha interna dele já é tratada e reportada como aviso pelo próprio script).
- Produces: função `apply_claude_code_profile()` (sem parâmetros, sem retorno usado) chamada uma vez em `main()`.

- [ ] **Step 1: Adicionar as novas asserções em `tests/smoke.sh` (teste primeiro, vai falhar)**

Depois da asserção `assert_file_contains "$INSTALL_SH" 'pulando upgrade de pip --user' "install.sh evita erro PEP 668 do pip --user"`, adicione:

```bash
assert_file_contains "$INSTALL_SH" 'apply_claude_code_profile()' "install.sh define apply_claude_code_profile"
assert_file_contains "$INSTALL_SH" 'claude-code/apply-profile.sh' "install.sh chama o applier do Claude Code"
```

- [ ] **Step 2: Rodar o smoke test e confirmar que falha**

Run: `./tests/smoke.sh`
Expected: FAIL nas duas novas asserções (a função ainda não existe em `install.sh`).

- [ ] **Step 3: Adicionar a função `apply_claude_code_profile()` em `install.sh`, logo depois de `create_aliases()` (depois da linha `}` que fecha `create_aliases`, antes de `final_message()`)**

```bash
apply_claude_code_profile() {
  log "Aplicando perfil compartilhado do Claude Code..."

  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

  if [ -x "$script_dir/claude-code/apply-profile.sh" ]; then
    "$script_dir/claude-code/apply-profile.sh" || warn "Perfil do Claude Code falhou ao aplicar - veja o log acima."
  else
    warn "claude-code/apply-profile.sh nao encontrado ou nao executavel - pulando perfil do Claude Code."
  fi
}
```

- [ ] **Step 4: Chamar a nova função em `main()` (`install.sh:1026-1049`), entre `create_aliases` e `final_message`**

Troque:

```bash
  create_aliases
  final_message
}
```

por:

```bash
  create_aliases
  apply_claude_code_profile
  final_message
}
```

- [ ] **Step 5: Checar sintaxe e rodar o smoke test de novo**

Run: `bash -n install.sh && ./tests/smoke.sh`
Expected: sintaxe válida, smoke test termina sem `[fail]`. Isso também confirma que o `set -euo pipefail` do topo do script não quebra quando `claude-code/apply-profile.sh` ainda não existe no repo — o `if [ -x ... ]` trata esse caso sem executar o comando ausente.

- [ ] **Step 6: Commit**

```bash
git add install.sh tests/smoke.sh
git commit --no-gpg-sign -m "$(command cat <<'EOF'
feat(wsl): chama applier do perfil claude code ao final do install.sh

- apply_claude_code_profile roda claude-code/apply-profile.sh se existir
- falha do applier ou arquivo ausente vira warn, nao aborta o setup

Claude-Session: https://claude.ai/code/session_016U8HnA64gWn1MowDH2i3vQ
EOF
)"
```

---

## Self-Review

**1. Cobertura da spec (Componente 2 + Testes + Riscos):**
- "O Java 17 deixa de ser instalado. O WSL passa a instalar só Java 11" → Task 1.
- "O `JAVA_HOME`/default do terminal passa a apontar pro mesmo Java 11" → Task 1, Step 3.
- "O Spark... não muda" → Task 1 preserva `JAVA_11_HOME` e a lógica de `install_apache_spark()` intacta.
- "A nota do README de 'Java 17 fica como padrão' é atualizada... referências a `JAVA_17_HOME` são removidas" → Task 3.
- "README e comentários do próprio script deixam explícito que esse WSL é dedicado ao DataViva" → Task 1 Step 3 (comentário/log), Task 3 (README).
- "Novo: aplicação do perfil Claude Code, chamando `claude-code/apply-profile.sh` como uma das últimas etapas" → Task 4.
- "`tests/validate-wsl.sh`: `java -version` (default do terminal) reporta 11... `claude` CLI presente e `CLAUDE.md`..." → Task 2 cobre a checagem de versão; a checagem de `claude` CLI/`CLAUDE.md` pertence ao módulo `claude-code/` (outro plano, que deve estender `tests/validate-wsl.sh` com essas checagens específicas quando `apply-profile.sh` existir — deixado como nota, não duplicado aqui para não conflitar com esse plano paralelo).
- "Se o applier do Claude Code falhar, o restante do setup não deve ser abortado" → Task 4, Step 3 (`|| warn`).
- Stack existente (Node, Python, Go, Docker, bancos) sem regressão → nenhuma task deste plano toca essas funções; Task 2 mantém as seções correspondentes de `tests/validate-wsl.sh` inalteradas.

**2. Scan de placeholders:** nenhum "TODO"/"TBD"/"implement later" nos steps; todo código é literal e completo.

**3. Consistência de tipos/nomes:** `JAVA_11_HOME` e `JAVA_HOME` usados de forma idêntica em `install.sh` (Task 1) e `tests/validate-wsl.sh` (Task 2); `apply_claude_code_profile` é o mesmo nome de função em todas as referências (Task 4); `claude-code/apply-profile.sh` é o caminho relativo consistente usado em `install.sh` e mencionado como contrato externo.

**Gap identificado fora de escopo deste plano:** a seção "Objetivo" do topo do `README.md` (linhas 57-64, "Windows: apps graficos... WSL/Ubuntu: codigo, Git, linguagens...") ainda descreve a filosofia antiga de WSL genérico — a atualização completa dessa framing depende também das mudanças do lado Windows (Componente 1 da spec, Java 21 e runtimes gerais), então fica para o plano do `windows/setp-windows.ps1` ou para uma tarefa de consolidação depois que os três planos rodarem.
