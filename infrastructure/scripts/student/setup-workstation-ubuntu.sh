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
        export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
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

setup_codex() {
    local bin_dir="${CODEX_INSTALL_DIR:-$HOME/.local/bin}"
    if [[ ! -x "$bin_dir/codex" ]]; then
        curl -fsSL https://chatgpt.com/codex/install.sh | sh || return 1
    fi
    "$bin_dir/codex" --version
}

steps=('기본 패키지' 'Docker 및 Compose v2' 'Google Cloud CLI' 'Terraform 및 프로바이더 캐시' 'Codex CLI')
results=()
failed=0

show_version() {
    local output
    if output=$("$@" 2>/dev/null); then
        printf '  %s\n' "${output%%$'\n'*}"
    else
        printf '  %s 버전 확인 불가\n' "${1##*/}"
    fi
}

report() {
    local status=$? i
    printf '\n=== 설치 결과 | %s ===\n' "${PRETTY_NAME:-Ubuntu}"
    for i in "${!steps[@]}"; do
        printf '[%s] %s\n' "${results[i]:-미실행}" "${steps[i]}"
        [[ ${results[i]:-} == 완료 ]] || continue
        case "$i" in
            1) show_version docker --version
               show_version docker compose version ;;
            2) show_version gcloud --version ;;
            3) show_version terraform version ;;
            4) show_version "${CODEX_INSTALL_DIR:-$HOME/.local/bin}/codex" --version ;;
        esac
    done
    printf '완료 %d개 | 실패 %d개 | 미실행 %d개\n' \
        "$((${#results[@]} - failed))" "$failed" "$((${#steps[@]} - ${#results[@]}))"
    if (( status == 0 )); then
        printf '%s\n' '설치가 완료되었습니다.'
    else
        printf '%s\n' '설치가 완료되지 않았습니다. 위 단계별 오류를 확인하세요.' >&2
    fi
}

run_step() {
    local label="${steps[${#results[@]}]}"
    printf '\n[%s]\n' "$label"
    if "$@"; then
        results+=(완료)
    else
        results+=(실패)
        ((failed += 1))
        printf '[실패] %s\n' "$label" >&2
        return 1
    fi
}

setup_base() {
    apt_update && apt_install ca-certificates curl git gnupg jq unzip
}

trap report EXIT
sudo -v || exit 1
architecture=$(dpkg --print-architecture) || exit 1
run_step setup_base || exit 1
run_step setup_docker
run_step setup_gcloud
run_step setup_terraform
run_step setup_codex
(( failed == 0 ))
