#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose up -d
docker compose run --rm migrate
bash tests/checks_lab4.sh
bash tests/concurrency_lab4.sh
echo "ЛР 4: все проверки выполнены. evidence/lab4/"
