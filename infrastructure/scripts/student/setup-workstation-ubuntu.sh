#!/usr/bin/env bash
# Prepare an Ubuntu workstation for the Zero-Day course.
set -uo pipefail

if [[ "$(uname -s)" != Linux || ! -r /etc/os-release ]]; then
    printf '%s\n' 'Ubuntu 터미널에서 실행하세요.' >&2
    exit 1
fi
source /etc/os-release
kernel_release=$(uname -r)
case "${kernel_release,,}" in
    *microsoft-standard*|*wsl2*)
        printf '[WSL2] %s\n' "${PRETTY_NAME:-Linux}"
        # Keep Windows executables from satisfying Linux dependency checks.
        export PATH="$HOME/.npm-global/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
        ;;
    *microsoft*)
        printf '%s\n' 'WSL1이 감지되었습니다. WSL2에서 실행하세요.' >&2
        exit 1
        ;;
esac
case "${ID:-}:${VERSION_ID:-}" in
    ubuntu:24.04|ubuntu:26.04) ;;
    *)
        printf '현재 환경은 %s입니다. Ubuntu 24.04 또는 26.04에서 실행하세요.\n' "${PRETTY_NAME:-Linux}" >&2
        exit 1
        ;;
esac
if (( EUID == 0 )); then
    printf '%s\n' '일반 사용자로 실행하세요. 시스템 패키지 설치 단계에서 sudo를 사용합니다.' >&2
    exit 1
fi
sudo -v || exit 1

apt_options=(-o Acquire::Retries=2 -o Acquire::https::Timeout=30 -o DPkg::Lock::Timeout=60)
apt_update() {
    sudo apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update
}
apt_install() {
    sudo apt-get "${apt_options[@]}" install -y "$@"
}

# Save each signing key before writing its APT source.
add_apt_source() (
    local name="$1" key_url="$2" repository="$3" suite="$4"
    local keyring="/etc/apt/keyrings/$name.gpg" temporary_dir
    temporary_dir=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$temporary_dir"' EXIT

    curl -fsSL --retry 2 --connect-timeout 10 --max-time 60 "$key_url" -o "$temporary_dir/key" &&
        gpg --batch --dearmor --output "$temporary_dir/key.gpg" "$temporary_dir/key" &&
        sudo install -d -m 0755 /etc/apt/keyrings &&
        sudo install -m 0644 "$temporary_dir/key.gpg" "$keyring" &&
        printf 'deb [arch=%s signed-by=%s] %s %s main\n' "$architecture" "$keyring" "$repository" "$suite" |
            sudo tee "/etc/apt/sources.list.d/$name.list" >/dev/null
)

setup_docker() {
    if ! docker --version || ! docker compose version; then
        apt_install docker.io docker-compose-v2 || return 1
        docker --version && docker compose version || return 1
    fi
    if docker info >/dev/null 2>&1; then
        return 0
    fi
    if ! sudo docker info >/dev/null 2>&1; then
        sudo systemctl enable --now docker || sudo service docker start || return 1
    fi
    sudo docker info >/dev/null || return 1
    sudo usermod -aG docker "$(id -un)" || return 1
    printf '%s\n' 'Docker 그룹 권한을 적용하려면 새 로그인 세션을 시작하거나 newgrp docker를 실행하세요.'
}

setup_gcloud() {
    if ! command -v gcloud >/dev/null; then
        add_apt_source zeroday-gcloud https://packages.cloud.google.com/apt/doc/apt-key.gpg \
            https://packages.cloud.google.com/apt cloud-sdk &&
            apt_update && apt_install google-cloud-cli || return 1
    fi
    gcloud --version
}

setup_terraform() {
    if ! command -v terraform >/dev/null; then
        add_apt_source zeroday-terraform https://apt.releases.hashicorp.com/gpg \
            https://apt.releases.hashicorp.com "$VERSION_CODENAME" &&
            apt_update && apt_install terraform || return 1
    fi
    terraform version || return 1

    local config_file="${TF_CLI_CONFIG_FILE:-$HOME/.terraformrc}"
    if [[ -n "${TF_PLUGIN_CACHE_DIR:-}" ]]; then
        mkdir -p "$TF_PLUGIN_CACHE_DIR"
    elif ! grep -Eq '^[[:space:]]*plugin_cache_dir[[:space:]]*=' "$config_file" 2>/dev/null; then
        mkdir -p "$HOME/.terraform.d/plugin-cache" &&
            printf '\nplugin_cache_dir = "$HOME/.terraform.d/plugin-cache"\n' >> "$config_file"
    fi
}

setup_node_and_codex() {
    if ! node --version || ! npm --version; then
        add_apt_source zeroday-nodejs https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
            https://deb.nodesource.com/node_22.x nodistro &&
            apt_update && apt_install nodejs || return 1
        node --version && npm --version || return 1
    fi

    local npm_prefix="$HOME/.npm-global"
    local path_line='export PATH="$HOME/.npm-global/bin:$PATH"'
    local profile
    for profile in "$HOME/.bashrc" "$HOME/.profile"; do
        if ! grep -Fxq "$path_line" "$profile" 2>/dev/null; then
            printf '\n%s\n' "$path_line" >> "$profile" || return 1
        fi
    done
    export PATH="$npm_prefix/bin:$PATH"

    if [[ ! -x "$npm_prefix/bin/codex" ]]; then
        npm install --global --prefix "$npm_prefix" --engine-strict @openai/codex || return 1
    fi
    "$npm_prefix/bin/codex" --version
}

run_step() {
    local label="$1"
    shift
    printf '\n[%s]\n' "$label"
    if "$@"; then
        printf '[완료] %s\n' "$label"
    else
        printf '[실패] %s\n' "$label" >&2
        failed_steps+=("$label")
    fi
}

architecture=$(dpkg --print-architecture) || exit 1
failed_steps=()
printf '%s\n' '[기본 패키지]'
apt_update && apt_install ca-certificates curl git gnupg jq unzip || exit 1

run_step 'Docker 및 Compose v2' setup_docker
run_step 'Google Cloud CLI' setup_gcloud
run_step 'Terraform 및 프로바이더 캐시' setup_terraform
run_step 'Node.js, npm 및 Codex CLI' setup_node_and_codex

if (( ${#failed_steps[@]} > 0 )); then
    printf '\n실패한 단계\n' >&2
    printf ' - %s\n' "${failed_steps[@]}" >&2
    exit 1
fi
printf '\n설치가 완료되었습니다. 새 터미널에서 gcloud --version과 codex --version을 확인하세요.\n'
