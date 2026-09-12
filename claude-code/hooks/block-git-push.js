#!/usr/bin/env node
// block-git-push.js — PreToolUse hook (Bash): block any `git push` invocation.
// Global rule (~/.claude/CLAUDE.md): Claude must never push to a remote.

let raw = '';
process.stdin.on('data', (c) => { raw += c; });
process.stdin.on('end', () => {
  let input;
  try { input = JSON.parse(raw); } catch { process.exit(0); }

  const cmd = input.tool_input && input.tool_input.command;
  if (!cmd || typeof cmd !== 'string') process.exit(0);

  if (commandPushesToGit(cmd)) {
    console.log(JSON.stringify({
      decision: 'block',
      code: 'GIT_PUSH_BLOCKED',
      reason: 'git push está proibido por instrução global do usuário (~/.claude/CLAUDE.md). Nenhum commit pode ser enviado para um remoto (GitHub ou qualquer outro) sem pedido explícito do usuário nesta conversa.',
    }));
    process.exit(2);
  }

  process.exit(0);
});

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

const WRAPPERS = new Set(['sudo', 'env', 'command', 'nohup', 'nice', 'time', 'exec']);
const FLAGS_WITH_ARG = new Set(['-C', '-c', '--work-tree', '--git-dir', '--namespace']);

function isGitToken(tok) {
  return /(^|\/)git(\.exe)?$/.test(tok);
}

function statementPushesToGit(statement) {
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

  return tokens[i] === 'push';
}

function commandPushesToGit(cmd) {
  const statements = splitTopLevel(cmd, ['&&', '||', ';', '|', '\n']);
  return statements.some(statementPushesToGit);
}
