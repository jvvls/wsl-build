#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# Dataviva Dev Environment Setup
# ============================================================
#
# Clona e configura localmente os repositorios do Dataviva:
# API, Core, Webapp (dataviva-views) e ETL.
#
# Pre-requisito: rode primeiro o install.sh deste repo (configura
# Python, Node, Docker, Spark etc). Este script so cuida do que e
# especifico do Dataviva.
#
# Uso:
#   ./dataviva-setup.sh
#
# Opcional:
#   DATAVIVA_DIR=$HOME/dev/dataviva ./dataviva-setup.sh
#   GIT_PROTOCOL=https ./dataviva-setup.sh
#
# ============================================================

DATAVIVA_DIR="${DATAVIVA_DIR:-$HOME/dev/dataviva}"
GIT_PROTOCOL="${GIT_PROTOCOL:-ssh}"
GITHUB_ORG="DataViva"

PENDING_ENV=()

log() {
  printf "\n\033[1;34m[dataviva-setup]\033[0m %s\n" "$1"
}

warn() {
  printf "\n\033[1;33m[warning]\033[0m %s\n" "$1"
}

error() {
  printf "\n\033[1;31m[error]\033[0m %s\n" "$1"
  exit 1
}

require_tools() {
  local tool
  for tool in git python3 npm; do
    command -v "$tool" >/dev/null 2>&1 || \
      error "'$tool' nao encontrado no PATH. Rode o install.sh deste repo primeiro."
  done
}

repo_url() {
  local name="$1"

  if [ "$GIT_PROTOCOL" = "ssh" ]; then
    printf "git@github.com:%s/%s.git" "$GITHUB_ORG" "$name"
  else
    printf "https://github.com/%s/%s.git" "$GITHUB_ORG" "$name"
  fi
}

clone_or_skip() {
  local name="$1"
  local dir="$DATAVIVA_DIR/$name"

  if [ -d "$dir/.git" ]; then
    log "$name ja clonado em $dir, pulando (de um git pull manual se quiser atualizar)."
  else
    log "Clonando $name..."
    git clone "$(repo_url "$name")" "$dir"
  fi
}

copy_env_if_missing() {
  local example="$1"
  local target="$2"

  if [ -f "$target" ]; then
    return
  fi

  if [ -f "$example" ]; then
    cp "$example" "$target"
  else
    warn "$example nao encontrado; crie $target manualmente."
  fi
}

setup_api_core() {
  clone_or_skip dataviva-plus-core
  clone_or_skip dataviva-plus-api

  local api_dir="$DATAVIVA_DIR/dataviva-plus-api"
  local core_dir="$DATAVIVA_DIR/dataviva-plus-core"

  if [ -f "$api_dir/.venv/bin/activate" ]; then
    log "venv da API ja existe, pulando criacao."
  else
    log "Criando venv da API (usado tambem para instalar o core em modo editavel)..."
    python3 -m venv "$api_dir/.venv"
  fi

  (
    # shellcheck disable=SC1091
    source "$api_dir/.venv/bin/activate"
    pip install --upgrade pip
    pip install -r "$core_dir/requirements.txt"
    pip install -r "$api_dir/requirements.txt"
    pip install -e "$core_dir"
    pip install -e "$api_dir"
  )

  mkdir -p "$api_dir/logs" "$core_dir/logs"

  copy_env_if_missing "$api_dir/.env.example" "$api_dir/.env"
  copy_env_if_missing "$core_dir/.env.example" "$core_dir/.env"

  PENDING_ENV+=("dataviva-plus-api/.env  -> REDIS_* (opcional, so se quiser cache)")
  PENDING_ENV+=("dataviva-plus-core/.env -> DOCDB_HOST/PORT/USER/PWD/CA_FILE, POSTGRES_HOST/PORT/USER/PWD/DB, SENDGRID_API_KEY (opcional)")
}

setup_webapp() {
  clone_or_skip dataviva-views

  local webapp_dir="$DATAVIVA_DIR/dataviva-views"

  log "Instalando dependencias do webapp (npm install)..."
  (cd "$webapp_dir" && npm install)

  copy_env_if_missing "$webapp_dir/.env.example" "$webapp_dir/.env"

  PENDING_ENV+=("dataviva-views/.env -> VITE_API_URL, VITE_S3_URL, VITE_GOOGLE_ANALYTICS_ID")
}

setup_etl() {
  clone_or_skip dataviva-plus-etl

  local etl_dir="$DATAVIVA_DIR/dataviva-plus-etl"

  if [ -f "$etl_dir/env/bin/activate" ]; then
    log "venv do ETL ja existe, pulando criacao."
  else
    log "Criando venv do ETL..."
    python3 -m venv "$etl_dir/env"
  fi

  (
    # shellcheck disable=SC1091
    source "$etl_dir/env/bin/activate"
    pip install --upgrade pip
    pip install -e "$etl_dir"
  )

  # A doc do ETL usa um arquivo chamado "env" (sem ponto), nao ".env".
  copy_env_if_missing "$etl_dir/env.example" "$etl_dir/env"

  PENDING_ENV+=("dataviva-plus-etl/env -> conexao com bancos, chaves de API, caminhos, buckets S3, config do Spark")
}

final_checklist() {
  log "Setup concluido. Falta so preencher segredos que nao dá pra automatizar:"

  local item
  for item in "${PENDING_ENV[@]}"; do
    printf "  - %s\n" "$item"
  done

  printf '\n'
  printf "DocumentDB (Mongo) em dev normalmente exige um tunel SSH ate o bastion\n"
  printf "e o certificado global-bundle.pem (AWS). Detalhes em:\n"
  printf "  dataviva-plus-docs/DB/mongoDB.md\n"
  printf "  dataviva-plus-docs/API/ambiente.md\n"
}

main() {
  require_tools
  mkdir -p "$DATAVIVA_DIR"

  setup_api_core
  setup_webapp
  setup_etl

  final_checklist
}

main "$@"
