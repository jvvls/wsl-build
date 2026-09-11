# Windows/WSL: separação de papéis + perfil Claude Code compartilhado

Data: 2026-09-11
Status: aprovado para planejamento

## Contexto

O `wsl-build` hoje segue a filosofia "tudo de dev vai pro WSL, Windows só tem
apps gráficos". O `install.sh` instala Node, Java 11+17, Python, Go, Docker e
bancos dentro do Ubuntu/WSL; o `windows/setp-windows.ps1` instala só
ferramentas gráficas (VS Code, DBeaver, browsers, etc.) e faz debloat/keybinds
do Windows.

O dono do repositório vai reformatar sua máquina e quer usar essa
reformatação como ponto de virada para um novo modelo de uso: o WSL deixa de
ser o ambiente de dev geral e passa a ser um ambiente **isolado e dedicado
somente ao projeto DataViva**, que exige Java 11. O Windows passa a ser o
ambiente de dev **geral** (faculdade, projetos pessoais), com Java 21. O
objetivo é abrir a IDE conectada ao WSL só quando for trabalhar no DataViva, e
usar o Windows sem se preocupar com conflito de versão de Java (ou de outras
ferramentas) entre os dois contextos.

Paralelamente, surgiu a necessidade de versionar a configuração do Claude
Code (CLAUDE.md global, settings, hooks, plugins/marketplaces) para que uma
formatação não signifique perder esse setup, e de revisar dois pontos do
script Windows que já incomodavam antes desta conversa: falta de um prompt
melhor no PowerShell (Oh My Posh) e sobreposição/desatualização no bloco de
debloat do Windows 11.

## Objetivo

1. Windows vira o ambiente geral de dev (Java 21, Node, Python, Go), mantendo
   tudo que já faz hoje (apps gráficos, keybinds, GlazeWM, restore point).
2. O WSL (`install.sh`) continua replicando quase toda a stack atual (Node,
   Python, Go, Docker, bancos), mas com Java 11 como padrão e propósito
   explícito de ser o ambiente isolado do DataViva — nada de uso geral ali.
3. A configuração do Claude Code (CLAUDE.md, settings, hooks, plugins) passa
   a viver no repositório público `wsl-build` como módulo compartilhado,
   aplicada de forma idêntica nos dois lados.
4. Oh My Posh é adicionado ao PowerShell do Windows.
5. O bloco de debloat do Windows 11 é revisado: remove duplicidade entre o
   bloco manual e o Win11Debloat, e fixa a versão do script externo
   (`debloat.raphi.re`) em vez de sempre puxar o `latest`.
6. Testes (`tests/smoke.sh`, `validate-windows.ps1`, `validate-wsl.sh`) são
   estendidos para cobrir tudo isso, para dar confiança antes da formatação
   real da máquina.

## Fora de escopo (não-goals)

- Não criar uma segunda distro WSL "geral" — o único WSL do setup é o do
  DataViva.
- Não migrar Docker/bancos locais para o Windows — continuam só no WSL,
  como hoje.
- Não reescrever `install.sh`/`setp-windows.ps1` como um script universal
  único com detecção de SO (rejeitado na fase de brainstorming — foge do
  padrão atual de um script nativo por SO).
- Não mover a config do Claude Code para um repositório privado separado —
  decisão explícita do dono do repo: fica tudo público no `wsl-build`.
- Não copiar a pasta `~/.claude/skills/` crua — skills de plugin são
  reproduzidas reinstalando os plugins via manifest, não copiando arquivos
  gerados.

## Arquitetura

Dois instaladores por SO, cada um com um papel único, mais um módulo
compartilhado de configuração:

```
windows/setp-windows.ps1   -> ambiente geral (faculdade/pessoal), Java 21
install.sh (raiz)          -> ambiente isolado, só DataViva, Java 11
claude-code/                -> fonte única da config do Claude Code
```

Os dois instaladores, no fim da execução, chamam o applier do módulo
`claude-code/` correspondente ao seu SO.

## Componentes

### 1. `windows/setp-windows.ps1`

Mudanças aditivas sobre o script atual (nada do que já existe é removido,
exceto a duplicidade de debloat descrita abaixo):

- **Novo bloco de dev runtimes**, atrás de um parâmetro
  `-InstallDevRuntimes` (default `$true`):
  - Java 21 via winget (Eclipse Temurin ou equivalente)
  - Node.js LTS via winget/nvm-windows
  - Python via winget
  - Go via winget
  - Cada instalação usa o padrão `Invoke-Safely` já existente no script, para
    não interromper o setup inteiro se uma falhar.

- **Novo: Oh My Posh**, atrás de `-InstallOhMyPosh` (default `$true`):
  - Instala via winget
  - Adiciona inicialização ao `$PROFILE` do PowerShell (bloco delimitado por
    marcador, no mesmo estilo `append_shell_block`/`upsert_shell_block` já
    usado em `install.sh`, para ser idempotente)
  - Tema default definido por um parâmetro `-OhMyPoshTheme` (string, com um
    valor padrão razoável), para trocar sem editar o script

- **Debloat revisado**:
  - `Apply-ManualSafeDebloat` e `Apply-Win11DebloatSafeFlags` são auditados
    lado a lado; cada tweak (Bing, Copilot, telemetria, mouse acceleration,
    etc.) passa a existir em exatamente um dos dois blocos, não nos dois.
  - A chamada a `Invoke-RestMethod "https://debloat.raphi.re/"` é trocada por
    uma URL pinada a uma tag/commit específico do Win11Debloat, para que uma
    atualização do script de terceiros não mude o comportamento do setup sem
    aviso.
  - A lista de flags e tweaks é reavaliada durante a implementação: o que
    estiver obsoleto ou não fizer mais sentido é removido; o que fizer
    sentido adicionar (dentro do espírito "conservador" já estabelecido) pode
    ser incluído.

- **Novo: aplicação do perfil Claude Code**, chamando
  `claude-code/apply-profile.ps1` como última etapa do script (depois dos
  logs de conclusão existentes, ou integrado ao fluxo de "arquivos gerados"
  já documentado no README).

### 2. `install.sh` (raiz, WSL)

Mudança mínima sobre o que já existe:

- O Java padrão do terminal passa de 17 para 11 (`JAVA_DEFAULT` ou variável
  equivalente no script). O Spark, que já usa Java 11 fixo via
  `spark-env.sh`, não muda — mas a nota do README de "Java 17 fica como
  padrão" precisa ser atualizada para "Java 11".
  - Decisão a confirmar na implementação: manter Java 17 instalado lado a
    lado (só não como default) ou remover a instalação do 17. Como o WSL
    agora é dedicado ao DataViva, a spec assume que só Java 11 é necessário
    como padrão, mas o 17 pode continuar disponível side-by-side sem custo
    relevante — a decisão final fica para quem implementa, guiada por
    simplicidade (menos pacotes = menos superfície para validar).
- Resto da stack (Node, Python, Go, Docker, bancos locais) continua igual —
  réplica quase completa do ambiente atual, como decidido no brainstorming.
- README e comentários do próprio script deixam explícito que esse WSL é
  dedicado ao DataViva, não um ambiente de uso geral.
- **Novo: aplicação do perfil Claude Code**, chamando
  `claude-code/apply-profile.sh` como uma das últimas etapas do script.

### 3. `claude-code/` (módulo novo, compartilhado)

Estrutura proposta:

```
claude-code/
  CLAUDE.md                  # conteúdo global, copiado verbatim
  settings.template.json     # settings.json com placeholders
  hooks/
    claude-stop-notify.sh
    gsd-check-update.js
    gsd-session-state.sh
    context-mode-cache-heal.mjs
    ...                      # demais hooks hoje em ~/.claude/hooks
  plugins.manifest           # marketplaces + plugins a instalar
  apply-profile.sh           # applier para Linux/WSL
  apply-profile.ps1          # applier para Windows
```

Pontos de design:

- `settings.template.json` usa placeholders (ex.: `{{HOME}}`,
  `{{NODE_BIN}}`) no lugar de paths absolutos. Hoje o `settings.json` real
  tem paths hardcoded específicos desta máquina (ex.: um binário de Node via
  Homebrew Cellar com número de versão fixo), que não fariam sentido em
  outra máquina ou SO. O applier resolve os placeholders em tempo de
  instalação (`$HOME` / `$env:USERPROFILE`, e o Node resolvido via
  `command -v node` / `Get-Command node`).
- Os hooks (`hooks/*.sh`, `hooks/*.mjs`) são copiados como estão — o
  conteúdo já é portável; só os caminhos referenciados em
  `settings.template.json` precisam de resolução.
- `plugins.manifest` lista marketplaces (`claude plugin marketplace add
  <url>`) e plugins (`claude plugin install <id>`) a instalar. O applier
  roda esses comandos via Claude Code CLI em vez de copiar
  `~/.claude/skills/`, já que esse diretório é materializado pelo próprio
  sistema de plugins (ex.: os skills `gsd-*` vêm do plugin GSD).
- Ambos os appliers são **idempotentes**:
  - Antes de sobrescrever um `settings.json` existente, fazem backup (mesmo
    padrão que já existe em `~/.claude/backups/` nesta máquina).
  - Nunca tocam em `history.jsonl`, `sessions/`, `projects/`,
    `file-history/`, `.credentials.json` ou qualquer outro estado de sessão
    do usuário — só gerenciam os arquivos que o módulo possui
    (`CLAUDE.md`, as chaves relevantes de `settings.json`, `hooks/`, e a
    lista de plugins/marketplaces).
  - Rodar o applier de novo não deve duplicar blocos em `$PROFILE`/`.zshrc`
    nem reinstalar plugins já instalados.

## Fluxo de execução

1. Windows: `setp-windows.ps1` roda como hoje (restore point, winget, apps
   gráficos) → **novo bloco de dev runtimes** → debloat revisado → Oh My Posh
   → keybinds/GlazeWM (como hoje) → **`claude-code/apply-profile.ps1`** →
   pergunta/configura WSL (como hoje).
2. WSL: `install.sh` roda como hoje, com Java 11 como default, até o fim →
   **`claude-code/apply-profile.sh`** como uma das últimas etapas.
3. Em qualquer um dos dois, se o applier do Claude Code falhar, o restante do
   setup não deve ser abortado — segue o padrão `Invoke-Safely`/erro não fatal
   já usado no resto dos scripts, com aviso claro no log.

## Testes

Estende o padrão já existente em `tests/`:

- **`tests/smoke.sh`**: syntax-check dos novos blocos (dev runtimes, Oh My
  Posh, debloat revisado, chamada ao applier) sem instalar nada nem alterar
  o sistema — mesmo espírito do teste atual.
- **`tests/validate-windows.ps1`**: novas verificações —
  - `java -version` reporta 21
  - Oh My Posh instalado e presente no `$PROFILE`
  - debloat sem duplicidade (checagem básica de que os tweaks esperados
    foram aplicados uma vez)
  - `claude` CLI presente e `CLAUDE.md` em `%USERPROFILE%\.claude\` igual ao
    do repositório
- **`tests/validate-wsl.sh`**: novas verificações —
  - `java -version` (default do terminal) reporta 11
  - stack existente (Node, Python, Go, Docker, bancos) continua validada
    como hoje
  - `claude` CLI presente e `CLAUDE.md` em `~/.claude/` igual ao do
    repositório

## Rollout / validação antes da formatação real

Como o objetivo final é formatar a máquina de produção, a spec recomenda
validar o fluxo completo num ambiente descartável antes disso:

- WSL: usar o fluxo de "distro nova" já documentado no README (`wsl --export`
  / `wsl --unregister` / `wsl --install`) para testar `install.sh` do zero.
- Windows: testar `setp-windows.ps1` numa VM ou Windows Sandbox antes de
  rodar na máquina real, dado que o script mexe em registry, debloat e
  restore points.

Só depois dessa validação em ambiente descartável a formatação real da
máquina deve acontecer.

## Riscos e decisões registradas

- **Repositório público**: o dono do repo decidiu explicitamente manter
  `CLAUDE.md`/hooks/settings no `wsl-build` público, sem repo privado
  separado. Nada do conteúdo atual é considerado sensível para esse fim, mas
  qualquer segredo (tokens, credenciais) nunca deve entrar nesse módulo —
  isso continua fora do escopo do que é versionado.
- **Script de terceiros (Win11Debloat)**: pinar a versão reduz o risco de
  quebra silenciosa, mas significa que atualizações de segurança/compat do
  script upstream não chegam automaticamente — trade-off aceito em troca de
  previsibilidade.
- **Java 17 no WSL**: decisão de manter ou remover o Java 17 lado a lado no
  WSL fica para a implementação (ver nota no componente 2).
