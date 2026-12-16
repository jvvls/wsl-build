#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# WSL/Linux Dev Environment Installer
# Target: Ubuntu on WSL2
# ============================================================
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/SEU_USUARIO/SEU_REPO/main/install.sh | bash
#
# Optional:
#   curl -fsSL ... | RUN_APT_UPGRADE=true bash
#   curl -fsSL ... | CONFIGURE_WSL=false bash
#   curl -fsSL ... | FORCE_GO_INSTALL=true bash
#   curl -fsSL ... | INSTALL_SPARK_SELECTED=false bash
#   curl -fsSL ... | SPARK_URL=https://mirror/spark-3.5.1-bin-hadoop3.tgz bash
#   curl -fsSL ... | SPARK_EXTRA_URLS="https://mirror1/file.tgz https://mirror2/file.tgz" bash
#
# Philosophy:
#   - WSL: código, runtimes, Docker, bancos, terminal.
#   - Windows: VS Code, DBeaver, MongoDB Compass, navegador e apps gráficos.
#
# ============================================================

RUN_APT_UPGRADE="${RUN_APT_UPGRADE:-false}"
CONFIGURE_WSL="${CONFIGURE_WSL:-true}"
FORCE_GO_INSTALL="${FORCE_GO_INSTALL:-false}"
INSTALL_SPARK_SELECTED="${INSTALL_SPARK_SELECTED:-true}"

DEV_DIR="${DEV_DIR:-$HOME/dev}"
INFRA_DIR="$DEV_DIR/_infra"

log() {
  printf "\n\033[1;34m[dev-setup]\033[0m %s\n" "$1"
}

warn() {
  printf "\n\033[1;33m[warning]\033[0m %s\n" "$1"
}

error() {
  printf "\n\033[1;31m[error]\033[0m %s\n" "$1"
  exit 1
}

require_not_root() {
  if [ "${EUID}" -eq 0 ]; then
    error "Não rode este script como root. Rode como seu usuário normal do WSL."
  fi
}

require_ubuntu() {
  if [ ! -f /etc/os-release ]; then
    error "Não consegui identificar a distro."
  fi

  # shellcheck disable=SC1091
  . /etc/os-release

  if [ "${ID:-}" != "ubuntu" ]; then
    error "Este script foi feito para Ubuntu/WSL. Distro detectada: ${PRETTY_NAME:-desconhecida}"
  fi
}

sudo_keepalive() {
  log "Pedindo sudo uma vez no começo..."
  sudo -v

  while true; do
    sudo -n true
    sleep 60
    kill -0 "$$" || exit
  done 2>/dev/null &
}

append_shell_block() {
  local file="$1"
  local marker="$2"
  local content="$3"

  touch "$file"

  if ! grep -qF "$marker" "$file"; then
    {
      echo ""
      echo "# >>> $marker"
      printf "%s\n" "$content"
      echo "# <<< $marker"
    } >> "$file"
  fi
}

upsert_shell_block() {
  local file="$1"
  local marker="$2"
  local content="$3"
  local temp_file

  touch "$file"

  if grep -qF "# >>> $marker" "$file"; then
    temp_file="$(mktemp)"
    awk -v marker="$marker" -v content="$content" '
      $0 == "# >>> " marker {
        print
        print content
        in_block = 1
        next
      }
      $0 == "# <<< " marker {
        in_block = 0
        print
        next
      }
      !in_block {
        print
      }
    ' "$file" > "$temp_file"
    cat "$temp_file" > "$file"
    rm -f "$temp_file"
  else
    append_shell_block "$file" "$marker" "$content"
  fi
}

prepend_path_once() {
  local path_to_add="$1"

  case ":$PATH:" in
    *":$path_to_add:"*) ;;
    *) export PATH="$path_to_add:$PATH" ;;
  esac
}

java_home_for_major() {
  local major="$1"
  local arch
  local java_home

  arch="$(dpkg --print-architecture)"
  java_home="/usr/lib/jvm/java-${major}-openjdk-${arch}"

  if [ -d "$java_home" ]; then
    printf "%s\n" "$java_home"
    return
  fi

  find /usr/lib/jvm -mindepth 1 -maxdepth 1 -type d -name "java-${major}-openjdk-*" |
    sort |
    tail -n 1
}

remove_windows_path_entries() {
  local old_ifs="$IFS"
  local path_entry
  local clean_path=""

  IFS=:
  for path_entry in $PATH; do
    case "$path_entry" in
      /mnt/*)
        continue
        ;;
    esac

    if [ -z "$clean_path" ]; then
      clean_path="$path_entry"
    else
      clean_path="$clean_path:$path_entry"
    fi
  done
  IFS="$old_ifs"

  export PATH="$clean_path"
}

download_with_retries() {
  local output_file="$1"
  shift

  local url
  local attempt

  for url in "$@"; do
    for attempt in 1 2 3 4 5; do
      log "Baixando $(basename "$output_file") (tentativa $attempt): $url"

      if curl -fL --retry 5 --retry-delay 5 --connect-timeout 30 -C - "$url" -o "$output_file"; then
        return
      fi

      warn "Download falhou. Vou tentar novamente em alguns segundos."
      sleep 5
    done
  done

  error "Nao consegui baixar $(basename "$output_file") depois de varias tentativas."
}

python_externally_managed() {
  python3 - <<'PY'
import os
import sys
import sysconfig

marker = os.path.join(sysconfig.get_path("stdlib"), "EXTERNALLY-MANAGED")
sys.exit(0 if os.path.exists(marker) else 1)
PY
}

is_wsl() {
  grep -qiE "microsoft|wsl" /proc/version 2>/dev/null
}

configure_wsl() {
  local wsl_default_user=""

  if [ "$CONFIGURE_WSL" != "true" ]; then
    warn "Pulando configuração do /etc/wsl.conf porque CONFIGURE_WSL=false."
    return
  fi

  if ! is_wsl; then
    warn "Não parece ser WSL. Pulando configuração específica de WSL."
    return
  fi

  log "Configurando WSL com systemd e isolamento do PATH do Windows..."

  if [ -f /etc/wsl.conf ]; then
    sudo cp /etc/wsl.conf "/etc/wsl.conf.bak.$(date +%Y%m%d%H%M%S)"
    wsl_default_user="$(
      awk '
        /^\[/ {
          in_user = ($0 == "[user]")
          next
        }
        in_user && /^[[:space:]]*default[[:space:]]*=/ {
          sub(/^[^=]*=[[:space:]]*/, "")
          gsub(/[[:space:]]+$/, "")
          print
          exit
        }
      ' /etc/wsl.conf
    )"
  fi

  {
    cat <<'EOF'
[boot]
systemd=true

[interop]
enabled=true
appendWindowsPath=false
EOF

    if [ -n "$wsl_default_user" ]; then
      printf "\n[user]\ndefault=%s\n" "$wsl_default_user"
    fi
  } | sudo tee /etc/wsl.conf >/dev/null

  warn "O systemd e o isolamento do PATH só entram 100% em vigor depois de rodar 'wsl --shutdown' no Windows."
}

install_base_packages() {
  log "Atualizando APT e instalando pacotes base..."

  sudo apt-get update

  if [ "$RUN_APT_UPGRADE" = "true" ]; then
    sudo apt-get upgrade -y
  fi

  sudo apt-get install -y \
    apt-transport-https \
    ca-certificates \
    curl \
    wget \
    git \
    unzip \
    zip \
    tar \
    gzip \
    gnupg \
    lsb-release \
    software-properties-common \
    build-essential \
    make \
    pkg-config \
    jq \
    vim \
    nano \
    tree \
    htop \
    zsh \
    fonts-powerline \
    python3 \
    python3-pip \
    python3-venv \
    pipx \
    postgresql-client \
    mysql-client
}

configure_git() {
  log "Configurando Git básico para ambiente Linux..."

  git config --global init.defaultBranch main
  git config --global pull.rebase false
  git config --global core.autocrlf input
  git config --global core.eol lf

  warn "Não configurei user.name nem user.email para não hardcodar seus dados num script público."
  warn "Depois rode: git config --global user.name \"Seu Nome\" && git config --global user.email \"seu@email.com\""
}

install_oh_my_zsh() {
  log "Instalando Oh My Zsh..."

  if [ ! -d "$HOME/.oh-my-zsh" ]; then
    RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c \
      "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
  else
    log "Oh My Zsh já está instalado."
  fi

  local zsh_custom="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

  if [ ! -d "$zsh_custom/plugins/zsh-autosuggestions" ]; then
    git clone https://github.com/zsh-users/zsh-autosuggestions \
      "$zsh_custom/plugins/zsh-autosuggestions"
  fi

  if [ ! -d "$zsh_custom/plugins/zsh-syntax-highlighting" ]; then
    git clone https://github.com/zsh-users/zsh-syntax-highlighting.git \
      "$zsh_custom/plugins/zsh-syntax-highlighting"
  fi

  if [ -f "$HOME/.zshrc" ]; then
    if grep -q '^plugins=' "$HOME/.zshrc"; then
      sed -i 's/^plugins=.*/plugins=(git docker docker-compose npm node python pip golang zsh-autosuggestions zsh-syntax-highlighting)/' "$HOME/.zshrc"
    else
      echo 'plugins=(git docker docker-compose npm node python pip golang zsh-autosuggestions zsh-syntax-highlighting)' >> "$HOME/.zshrc"
    fi
  fi

  if command -v zsh >/dev/null 2>&1; then
    sudo chsh -s "$(command -v zsh)" "$USER" || true
  fi
}

install_docker() {
  log "Instalando Docker Engine dentro do Ubuntu/WSL..."

  # shellcheck disable=SC1091
  . /etc/os-release

  sudo install -m 0755 -d /etc/apt/keyrings
  sudo rm -f /etc/apt/keyrings/docker.gpg

  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
    sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg

  sudo chmod a+r /etc/apt/keyrings/docker.gpg

  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" | \
    sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

  sudo apt-get update

  sudo apt-get install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin

  sudo usermod -aG docker "$USER"

  if [ -d /run/systemd/system ]; then
    sudo systemctl enable --now docker || true
  else
    sudo service docker start || true
  fi

  warn "Seu usuário foi adicionado ao grupo docker. Isso só vale em novas sessões do WSL."
}

install_nvm_node() {
  log "Instalando NVM, Node.js LTS e ferramentas JS/TS..."

  if [ ! -d "$HOME/.nvm/.git" ]; then
    git clone https://github.com/nvm-sh/nvm.git "$HOME/.nvm"
  fi

  (
    cd "$HOME/.nvm"
    git fetch --tags --quiet
    latest_tag="$(git describe --abbrev=0 --tags)"
    git checkout "$latest_tag" --quiet
  )

  export NVM_DIR="$HOME/.nvm"

  # shellcheck disable=SC1091
  [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"

  nvm install --lts
  nvm alias default 'lts/*'
  nvm use default

  npm install -g \
    typescript \
    ts-node \
    tsx \
    pnpm \
    yarn \
    bun \
    eslint \
    prettier \
    vite \
    serve \
    live-server \
    htmlhint \
    stylelint

  local nvm_block
  nvm_block='export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"'

  append_shell_block "$HOME/.zshrc" "WSL DEV ENV - NVM" "$nvm_block"
  append_shell_block "$HOME/.bashrc" "WSL DEV ENV - NVM" "$nvm_block"
}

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

install_apache_spark() {
  if [ "$INSTALL_SPARK_SELECTED" != "true" ]; then
    log "Pulando instalacao opcional do Apache Spark."
    return
  fi

  local spark_version="${SPARK_VERSION:-3.5.1}"
  local spark_archive_name="spark-${spark_version}-bin-hadoop3"
  local spark_archive_file="${spark_archive_name}.tgz"
  local spark_url="${SPARK_URL:-}"
  local spark_extra_urls="${SPARK_EXTRA_URLS:-}"
  local apps_dir="${APPS_DIR:-$HOME/apps}"
  local spark_install_dir="${SPARK_INSTALL_DIR:-$apps_dir/spark}"
  local download_dir="${DOWNLOAD_DIR:-$HOME/.cache/dev-setup}"
  local spark_archive_path="$download_dir/$spark_archive_file"
  local tmp_dir
  local spark_block
  local extra_url
  local spark_urls=()

  if [ -z "${JAVA_11_HOME:-}" ]; then
    JAVA_11_HOME="$(java_home_for_major 11)"
  fi

  if [ -z "$JAVA_11_HOME" ] || [ ! -x "$JAVA_11_HOME/bin/java" ]; then
    error "Java 11 nao encontrado. A funcao install_java_jdks precisa rodar antes do Spark."
  fi

  log "Instalando Apache Spark ${spark_version} em $spark_install_dir..."

  mkdir -p "$apps_dir" "$download_dir"

  if [ ! -x "$spark_install_dir/bin/spark-shell" ]; then
    if [ -n "$spark_url" ]; then
      spark_urls+=("$spark_url")
    fi

    if [ -n "$spark_extra_urls" ]; then
      for extra_url in $spark_extra_urls; do
        spark_urls+=("$extra_url")
      done
    fi

    spark_urls+=(
      "https://dlcdn.apache.org/spark/spark-${spark_version}/${spark_archive_file}"
      "https://apache.osuosl.org/spark/spark-${spark_version}/${spark_archive_file}"
      "https://mirror.its.dal.ca/apache/spark/spark-${spark_version}/${spark_archive_file}"
      "https://downloads.apache.org/spark/spark-${spark_version}/${spark_archive_file}"
      "https://archive.apache.org/dist/spark/spark-${spark_version}/${spark_archive_file}"
    )

    download_with_retries "$spark_archive_path" "${spark_urls[@]}"

    tmp_dir="$(mktemp -d)"
    tar -xzf "$spark_archive_path" -C "$tmp_dir"
    rm -rf "$spark_install_dir"
    mv "$tmp_dir/$spark_archive_name" "$spark_install_dir"
    rm -rf "$tmp_dir"
  else
    log "Spark ja instalado em $spark_install_dir."
  fi

  mkdir -p "$spark_install_dir/conf"

  cat > "$spark_install_dir/conf/spark-env.sh" <<EOF
export JAVA_HOME="$JAVA_11_HOME"
export SPARK_LOCAL_IP=127.0.0.1
export SPARK_LOCAL_HOSTNAME=localhost
EOF

  chmod +x "$spark_install_dir/conf/spark-env.sh"

  spark_block="export SPARK_HOME=\"$spark_install_dir\"
if [ -d \"\$SPARK_HOME/bin\" ]; then
  case \":\$PATH:\" in
    *\":\$SPARK_HOME/bin:\"*) ;;
    *) export PATH=\"\$PATH:\$SPARK_HOME/bin\" ;;
  esac
fi
export SPARK_LOCAL_IP=127.0.0.1
export SPARK_LOCAL_HOSTNAME=localhost
export PYSPARK_PYTHON=python3"

  upsert_shell_block "$HOME/.zshrc" "WSL DEV ENV - SPARK" "$spark_block"
  upsert_shell_block "$HOME/.bashrc" "WSL DEV ENV - SPARK" "$spark_block"

  export SPARK_HOME="$spark_install_dir"
  case ":$PATH:" in
    *":$SPARK_HOME/bin:"*) ;;
    *) export PATH="$PATH:$SPARK_HOME/bin" ;;
  esac

  warn "Spark configurado para usar Java 11 em: $JAVA_11_HOME"
  log "O Java padrao do terminal tambem e o Java 11 (unico JDK instalado neste WSL)."
}

install_python_tools() {
  log "Configurando Python 3, venv, pip e pipx..."

  export PATH="$HOME/.local/bin:$PATH"

  if python_externally_managed; then
    warn "Python do sistema usa PEP 668; pulando upgrade de pip --user e seguindo com pipx."
  else
    python3 -m pip install --user --upgrade pip setuptools wheel || \
      warn "Nao consegui atualizar pip/setuptools/wheel via pip --user; seguindo com pipx."
  fi

  pipx ensurepath || true

  if command -v pipx >/dev/null 2>&1; then
    pipx install poetry || pipx upgrade poetry || true
  fi

  local python_block
  python_block='export PATH="$HOME/.local/bin:$PATH"
alias py="python3"
alias mkvenv="python3 -m venv .venv"
alias activate="source .venv/bin/activate"'

  append_shell_block "$HOME/.zshrc" "WSL DEV ENV - PYTHON" "$python_block"
  append_shell_block "$HOME/.bashrc" "WSL DEV ENV - PYTHON" "$python_block"
}

install_go() {
  log "Instalando Go pela distribuição oficial..."

  if [ -x /usr/local/go/bin/go ] && [ "$FORCE_GO_INSTALL" != "true" ]; then
    log "Go já está instalado em /usr/local/go. Use FORCE_GO_INSTALL=true para reinstalar."
  else
    local go_arch

    case "$(uname -m)" in
      x86_64)
        go_arch="amd64"
        ;;
      aarch64|arm64)
        go_arch="arm64"
        ;;
      *)
        error "Arquitetura não suportada automaticamente para Go: $(uname -m)"
        ;;
    esac

    local go_file

    go_file="$(
      GO_ARCH="$go_arch" python3 - <<'PY'
import json
import os
import sys
import urllib.request

arch = os.environ["GO_ARCH"]
url = "https://go.dev/dl/?mode=json"

with urllib.request.urlopen(url) as response:
    data = json.load(response)

stable = next(item for item in data if item.get("stable"))

for file in stable["files"]:
    if file.get("os") == "linux" and file.get("arch") == arch and file.get("kind") == "archive":
        print(file["filename"])
        sys.exit(0)

sys.exit("No matching Go archive found")
PY
    )"

    log "Baixando $go_file..."

    curl -fsSLo "/tmp/$go_file" "https://go.dev/dl/$go_file"

    sudo rm -rf /usr/local/go
    sudo tar -C /usr/local -xzf "/tmp/$go_file"
    rm -f "/tmp/$go_file"
  fi

  mkdir -p "$HOME/go/bin"
  export GOPATH="$HOME/go"
  prepend_path_once "$GOPATH/bin"
  prepend_path_once "/usr/local/go/bin"

  local go_block
  go_block='export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
export GOPATH="$HOME/go"'

  append_shell_block "$HOME/.zshrc" "WSL DEV ENV - GO" "$go_block"
  append_shell_block "$HOME/.bashrc" "WSL DEV ENV - GO" "$go_block"
}

create_dev_infra() {
  log "Criando infra local de bancos em Docker Compose..."

  mkdir -p "$INFRA_DIR"

  cat > "$INFRA_DIR/docker-compose.yml" <<'EOF'
name: local-dev-databases

services:
  postgres:
    image: postgres:17
    container_name: dev-postgres
    restart: unless-stopped
    environment:
      POSTGRES_USER: ${POSTGRES_USER:-dev}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:-dev}
      POSTGRES_DB: ${POSTGRES_DB:-dev}
    ports:
      - "127.0.0.1:5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data

  mysql:
    image: mysql:8.4
    container_name: dev-mysql
    restart: unless-stopped
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:-root}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-dev}
      MYSQL_USER: ${MYSQL_USER:-dev}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:-dev}
    ports:
      - "127.0.0.1:3306:3306"
    volumes:
      - mysql_data:/var/lib/mysql

  mongo:
    image: mongo:8
    container_name: dev-mongo
    restart: unless-stopped
    environment:
      MONGO_INITDB_ROOT_USERNAME: ${MONGO_ROOT_USER:-root}
      MONGO_INITDB_ROOT_PASSWORD: ${MONGO_ROOT_PASSWORD:-root}
      MONGO_INITDB_DATABASE: ${MONGO_INITDB_DATABASE:-dev}
    ports:
      - "127.0.0.1:27017:27017"
    volumes:
      - mongo_data:/data/db

volumes:
  postgres_data:
  mysql_data:
  mongo_data:
EOF

  cat > "$INFRA_DIR/.env.example" <<'EOF'
POSTGRES_USER=dev
POSTGRES_PASSWORD=dev
POSTGRES_DB=dev

MYSQL_ROOT_PASSWORD=root
MYSQL_DATABASE=dev
MYSQL_USER=dev
MYSQL_PASSWORD=dev

MONGO_ROOT_USER=root
MONGO_ROOT_PASSWORD=root
MONGO_INITDB_DATABASE=dev
EOF

  if [ ! -f "$INFRA_DIR/.env" ]; then
    cp "$INFRA_DIR/.env.example" "$INFRA_DIR/.env"
  fi

  cat > "$INFRA_DIR/.gitignore" <<'EOF'
.env
EOF

  cat > "$INFRA_DIR/start-dbs.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
docker compose up -d
docker compose ps
EOF

  cat > "$INFRA_DIR/stop-dbs.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
docker compose down
EOF

  cat > "$INFRA_DIR/logs-dbs.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
docker compose logs -f
EOF

  cat > "$INFRA_DIR/reset-dbs.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
echo "Isso vai apagar os volumes locais dos bancos."
read -rp "Digite RESET para confirmar: " confirm
if [ "$confirm" != "RESET" ]; then
  echo "Cancelado."
  exit 0
fi
docker compose down -v
docker compose up -d
docker compose ps
EOF

  chmod +x "$INFRA_DIR/"*.sh
}

create_windows_helpers() {
  log "Criando helpers para interação Windows <-> WSL..."

  local windows_block
  windows_block='codew() {
  local candidates=(
    "/mnt/c/Users/$USER/AppData/Local/Programs/Microsoft VS Code/bin/code"
    "/mnt/c/Program Files/Microsoft VS Code/bin/code"
    "/mnt/c/Program Files (x86)/Microsoft VS Code/bin/code"
  )

  local c
  for c in "${candidates[@]}"; do
    if [ -f "$c" ]; then
      "$c" "$@"
      return $?
    fi
  done

  local found
  found="$(find /mnt/c/Users -maxdepth 5 -type f -path "*/AppData/Local/Programs/Microsoft VS Code/bin/code" 2>/dev/null | head -n 1)"

  if [ -n "$found" ]; then
    "$found" "$@"
    return $?
  fi

  echo "VS Code do Windows não encontrado."
  echo "Instale o VS Code no Windows ou rode pelo Windows Terminal."
  return 1
}

explorerw() {
  /mnt/c/Windows/explorer.exe "$(wslpath -w "${1:-.}")"
}

openw() {
  /mnt/c/Windows/System32/cmd.exe /c start "" "$(wslpath -w "${1:-.}")" >/dev/null 2>&1
}'

  append_shell_block "$HOME/.zshrc" "WSL DEV ENV - WINDOWS HELPERS" "$windows_block"
  append_shell_block "$HOME/.bashrc" "WSL DEV ENV - WINDOWS HELPERS" "$windows_block"
}

create_dev_doctor() {
  log "Criando script de diagnóstico do ambiente..."

  mkdir -p "$HOME/.local/bin"

  cat > "$HOME/.local/bin/dev-doctor" <<'EOF'
#!/usr/bin/env bash

set +e

echo
echo "=============================="
echo " Dev Environment Doctor"
echo "=============================="
echo

echo "[System]"
uname -a
echo

echo "[WSL]"
if grep -qiE "microsoft|wsl" /proc/version 2>/dev/null; then
  echo "Running inside WSL"
else
  echo "Not detected as WSL"
fi
echo

echo "[Shell]"
echo "SHELL=$SHELL"
zsh --version 2>/dev/null
echo

echo "[Git]"
git --version
echo "user.name=$(git config --global --get user.name)"
echo "user.email=$(git config --global --get user.email)"
echo

echo "[Docker]"
docker --version
docker compose version
docker ps
echo

echo "[Node]"
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
node -v
npm -v
pnpm -v
bun -v
tsc -v
echo

echo "[Java]"
java -version
javac -version
echo "JAVA_HOME=${JAVA_HOME:-}"
echo "JAVA_11_HOME=${JAVA_11_HOME:-}"
echo

echo "[Spark]"
if command -v spark-shell >/dev/null 2>&1; then
  spark-shell --version
  echo "SPARK_HOME=${SPARK_HOME:-$HOME/apps/spark}"
else
  echo "Spark nao instalado. Rode com INSTALL_SPARK_SELECTED=true para instalar pelo tarball Apache."
fi
echo

echo "[Python]"
python3 --version
pip3 --version
pipx --version
poetry --version
echo

echo "[Go]"
export PATH="/usr/local/go/bin:$HOME/go/bin:$PATH"
go version
echo

echo "[DB Clients]"
psql --version
mysql --version
echo

echo "[Local DB Compose]"
if [ -f "$HOME/dev/_infra/docker-compose.yml" ]; then
  cd "$HOME/dev/_infra" && docker compose ps
else
  echo "Infra local não encontrada em ~/dev/_infra."
fi
echo

echo "[Windows helpers]"
type codew >/dev/null 2>&1 && echo "codew disponível" || echo "codew não carregado nesta sessão"
type explorerw >/dev/null 2>&1 && echo "explorerw disponível" || echo "explorerw não carregado nesta sessão"
echo
EOF

  chmod +x "$HOME/.local/bin/dev-doctor"
}

create_aliases() {
  log "Criando aliases úteis..."

  local aliases_block
  aliases_block='alias ll="ls -lah"
alias dev="cd ~/dev"
alias infra="cd ~/dev/_infra"
alias dbs-up="cd ~/dev/_infra && ./start-dbs.sh"
alias dbs-down="cd ~/dev/_infra && ./stop-dbs.sh"
alias dbs-logs="cd ~/dev/_infra && ./logs-dbs.sh"
alias dbs-reset="cd ~/dev/_infra && ./reset-dbs.sh"
alias dc="docker compose"
alias dps="docker ps"
alias dcu="docker compose up -d"
alias dcd="docker compose down"
alias psql-dev="psql postgresql://dev:dev@localhost:5432/dev"
alias mysql-dev="mysql -h 127.0.0.1 -P 3306 -u dev -pdev dev"
alias mongosh-dev="docker exec -it dev-mongo mongosh -u root -p root --authenticationDatabase admin"'

  append_shell_block "$HOME/.zshrc" "WSL DEV ENV - ALIASES" "$aliases_block"
  append_shell_block "$HOME/.bashrc" "WSL DEV ENV - ALIASES" "$aliases_block"
}

apply_claude_code_profile() {
  log "Aplicando perfil compartilhado do Claude Code..."

  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

  if [ ! -x "$script_dir/claude-code/apply-profile.sh" ]; then
    local tmp_repo
    tmp_repo="$(mktemp -d)"
    if command -v git >/dev/null 2>&1 && git clone --depth 1 "https://github.com/jvvls/wsl-build.git" "$tmp_repo/repo" >/dev/null 2>&1; then
      script_dir="$tmp_repo/repo"
    fi
  fi

  if [ -x "$script_dir/claude-code/apply-profile.sh" ]; then
    "$script_dir/claude-code/apply-profile.sh" || warn "Perfil do Claude Code falhou ao aplicar - veja o log acima."
  else
    warn "claude-code/apply-profile.sh nao encontrado (nem localmente, nem via clone) - pulando perfil do Claude Code."
  fi
}

final_message() {
  log "Setup finalizado."

  cat <<EOF

Próximos passos:

1. Feche o terminal do WSL.

2. No PowerShell do Windows, rode:

   wsl --shutdown

3. Abra o Ubuntu/WSL de novo.

4. Entre no Zsh:

   zsh

5. Suba os bancos locais:

   dbs-up

6. Rode o diagnóstico:

   dev-doctor

Conexões dos bancos para apps no Windows:

Postgres no DBeaver:
  Host: localhost
  Port: 5432
  Database: dev
  User: dev
  Password: dev

MySQL no DBeaver:
  Host: localhost
  Port: 3306
  Database: dev
  User: dev
  Password: dev
  Root password: root

MongoDB no MongoDB Compass:
  mongodb://root:root@localhost:27017/?authSource=admin

Helpers úteis:

  codew .
    Abre o VS Code do Windows no diretório atual do WSL.

  explorerw .
    Abre o diretório atual no Explorer do Windows.

  openw .
    Abre o caminho atual com o app padrão do Windows.

Git ainda precisa dos seus dados:

  git config --global user.name "Seu Nome"
  git config --global user.email "seu@email.com"

EOF
}

main() {
  require_not_root
  require_ubuntu
  sudo_keepalive

  mkdir -p "$DEV_DIR"

  configure_wsl
  remove_windows_path_entries
  install_base_packages
  configure_git
  install_oh_my_zsh
  install_docker
  install_nvm_node
  install_java_jdks
  install_apache_spark
  install_python_tools
  install_go
  create_dev_infra
  create_windows_helpers
  create_dev_doctor
  create_aliases
  apply_claude_code_profile
  final_message
}

main "$@"
