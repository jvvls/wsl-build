#!/usr/bin/env node
// pre-commit.js — PreToolUse hook (Bash): block signed/co-authored-by-Claude commits.
// Global rule (~/.claude/CLAUDE.md): commits must use --no-gpg-sign and must never
// carry a "Co-Authored-By: Claude ..." / "Claude-Session: ..." trailer.
const { execSync } = require('child_process');

let raw = '';
process.stdin.on('data', (c) => { raw += c; });
process.stdin.on('end', () => {
  let input;
  try { input = JSON.parse(raw); } catch { process.exit(0); }

  const cmd = input.tool_input && input.tool_input.command;
  if (!cmd || typeof cmd !== 'string') process.exit(0);

  if (!commandIsGitCommit(cmd)) process.exit(0);

  const hasNoGpgSignFlag = /(^|\s)--no-gpg-sign(\s|$)/.test(cmd);
  const hasSignFlag = /(^|\s)(-S|--gpg-sign)(\b|=)/.test(cmd);
  const gpgSignConfigured = getGpgSignConfig();

  if (hasSignFlag || (gpgSignConfigured && !hasNoGpgSignFlag)) {
    return block(
      'GPG_SIGN_DETECTED',
      'Commits assinados (GPG) são proibidos por instrução global do usuário (~/.claude/CLAUDE.md). ' +
      'Refaça o commit adicionando --no-gpg-sign no final do comando.'
    );
  }

  if (/co-authored-by\s*:\s*claude/i.test(cmd) || /claude-session\s*:/i.test(cmd)) {
    return block(
      'CLAUDE_ATTRIBUTION_DETECTED',
      'A mensagem de commit contém uma linha de atribuição ao Claude (Co-Authored-By / Claude-Session), ' +
      'o que é proibido por instrução global do usuário (~/.claude/CLAUDE.md). Remova essa linha e refaça o commit.'
    );
  }

  process.exit(0);
});

function block(code, reason) {
  console.log(JSON.stringify({ decision: 'block', code, reason }));
  process.exit(2);
}

function getGpgSignConfig() {
  try {
    const out = execSync('git config --bool commit.gpgsign', { stdio: ['ignore', 'pipe', 'ignore'] })
      .toString()
      .trim();
    return out === 'true';
  } catch {
    return false;
  }
}

function tokenize(str) {
  const tokens = [];
  let cur = '';
  let quote = null;
  for (let i = 0; i < str.length; i++) {
    const c = str[i];
    if (quote) {
      if (c === quote) quote = null;
      else cur += c;
      continue;
    }
    if (c === '"' || c === "'") { quote = c; continue; }
    if (/\s/.test(c)) {
      if (cur) { tokens.push(cur); cur = ''; }
      continue;
    }
    cur += c;
  }
  if (cur) tokens.push(cur);
  return tokens;
}

function splitTopLevel(str, seps) {
  const result = [];
  let cur = '';
  let quote = null;
  let i = 0;
  while (i < str.length) {
    const c = str[i];
    if (quote) {
      cur += c;
      if (c === quote && str[i - 1] !== '\\') quote = null;
      i++;
      continue;
    }
    if (c === '"' || c === "'") {
      quote = c;
      cur += c;
      i++;
      continue;
    }
    let matched = null;
    for (const sep of seps) {
      if (str.startsWith(sep, i)) { matched = sep; break; }
    }
    if (matched) {
      result.push(cur);
      cur = '';
      i += matched.length;
      continue;
    }
    cur += c;
    i++;
  }
  if (cur.trim()) result.push(cur);
  return result;
}

const WRAPPERS = new Set(['sudo', 'env', 'command', 'nohup', 'nice', 'time', 'exec']);
const FLAGS_WITH_ARG = new Set(['-C', '-c', '--work-tree', '--git-dir', '--namespace']);

function isGitToken(tok) {
  return /(^|\/)git(\.exe)?$/.test(tok);
}

function statementIsGitCommit(statement) {
  const tokens = tokenize(statement);
  let i = 0;

  while (i < tokens.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(tokens[i])) i++;

  while (i < tokens.length && WRAPPERS.has(tokens[i])) {
    i++;
    while (i < tokens.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(tokens[i])) i++;
  }

  if (i >= tokens.length || !isGitToken(tokens[i])) return false;
  i++;

  while (i < tokens.length && tokens[i].startsWith('-')) {
    if (FLAGS_WITH_ARG.has(tokens[i])) i += 2;
    else i += 1;
  }

  return tokens[i] === 'commit';
}

function commandIsGitCommit(cmd) {
  const statements = splitTopLevel(cmd, ['&&', '||', ';', '|', '\n']);
  return statements.some(statementIsGitCommit);
}
