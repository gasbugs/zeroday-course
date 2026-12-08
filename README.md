# Zero-Day 강의

Ubuntu 24.04에서 실습 환경을 준비합니다. Windows 수강생은 WSL2의 Ubuntu 24.04 터미널에서 아래 명령을 실행하세요. 시스템 패키지 설치에 `sudo` 권한이 필요합니다.

## 워크스테이션 초기화

```bash
curl -fLO https://raw.githubusercontent.com/gasbugs/zeroday-course/main/infrastructure/scripts/student/setup-workstation-ubuntu.sh
bash setup-workstation-ubuntu.sh
```

[초기화 스크립트](infrastructure/scripts/student/setup-workstation-ubuntu.sh)는 Docker 및 Compose v2, Terraform, Git, Node.js/npm, [Google Cloud CLI](https://docs.cloud.google.com/sdk/docs/install-sdk), [Codex CLI](https://developers.openai.com/cookbook/examples/codex/using_goals_in_codex)를 준비합니다. Codex는 사용자 홈에 설치됩니다. 설치 단계가 실패하면 오류 메시지를 확인한 뒤 같은 스크립트를 다시 실행할 수 있습니다.

설치 후 새 터미널에서 확인하세요. 스크립트가 Docker 그룹에 사용자를 추가했다면 다시 로그인하거나 `newgrp docker`를 실행한 뒤 확인하세요.

```bash
docker compose version
terraform version
gcloud --version
codex --version
```

로그인은 강의 안내에 따라 `gcloud init`과 `codex login`을 각각 실행하세요.
