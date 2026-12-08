#!/usr/bin/env bash
# Проверяет, что веб-UI реально подключён к API и @sova/core:
# Dream раздаёт apps/web, app.js импортирует vendor-сборку core,
# а preflight отражает разрешённый origin. Живёт вне dune-песочницы,
# потому что читает исходники фронтенда и поднимает loopback-сервер.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

exe="$repo/backend/_build/default/sova_cli/sova.exe"
nix develop -c dune build --root backend >/dev/null

if [[ ! -x "$exe" ]]; then
  echo "sova.exe не собрался: $exe" >&2
  exit 1
fi

if [[ ! -d frontend/node_modules ]]; then
  npm --prefix frontend ci --no-audit --no-fund >/dev/null
fi
npm --prefix frontend run build >/dev/null

work="${TMPDIR:-/tmp}/sova-web-wiring-$$"
mkdir -p "$work"
port=$((18000 + RANDOM % 1000))
sova_pid=""

cleanup() {
  [[ -n "$sova_pid" ]] && kill "$sova_pid" 2>/dev/null || true
  [[ -n "$sova_pid" ]] && wait "$sova_pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

SOVA_WEB_ROOT="$repo/frontend/apps/web" \
"$exe" serve --port "$port" >"$work/sova.log" 2>&1 &
sova_pid=$!

ready=false
for _ in $(seq 1 100); do
  if curl -fsS "http://127.0.0.1:$port/healthz" >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 0.1
done
if [[ "$ready" != true ]]; then
  echo "Sova не поднялся" >&2
  cat "$work/sova.log" >&2
  exit 1
fi

# Корень отдаёт реальный index.html — UI живёт в том же origin, что API
curl -fsS "http://127.0.0.1:$port/" >"$work/index.html"
grep -q '<title>Sova' "$work/index.html"

# app.js синтаксически валиден и использует core-клиент, а не свой HTTP-слой:
# дубликат декларации здесь валит весь ES-модуль — и кнопки «умирают» молча.
curl -fsS "http://127.0.0.1:$port/app.js" >"$work/app.js"
node --check "$work/app.js"
grep -q './vendor/index.js' "$work/app.js"
grep -q 'SovaClient' "$work/app.js"
if grep -q 'requestJson' "$work/app.js"; then
  echo "app.js снова дублирует HTTP-слой вместо @sova/core" >&2
  exit 1
fi

# Живой цикл: backoff и пауза на скрытой вкладке обязательны
grep -q 'REFRESH_MAX_MS' "$work/app.js"
grep -q 'visibilitychange' "$work/app.js"
grep -q 'REFRESH_BASE_MS' "$work/app.js"

# Маршруты наблюдения присутствуют в разметке
curl -fsS "http://127.0.0.1:$port/index.html" >"$work/index-page.html"
grep -q 'data-route="now"' "$work/index-page.html"
grep -q 'data-route="system"' "$work/index-page.html"

# vendor-сборка @sova/core доступна браузеру
curl -fsS "http://127.0.0.1:$port/vendor/index.js" >"$work/vendor.js"
grep -q 'client.js' "$work/vendor.js"
curl -fsS "http://127.0.0.1:$port/vendor/client.js" >"$work/vendor-client.js"
grep -q 'SovaClient' "$work/vendor-client.js"
curl -fsS "http://127.0.0.1:$port/styles.css" >/dev/null

# PWA: манифест, service worker и иконка отдаются статикой
curl -fsS "http://127.0.0.1:$port/manifest.json" >"$work/manifest.json"
grep -q '"display": "standalone"' "$work/manifest.json"
curl -fsS "http://127.0.0.1:$port/sw.js" >"$work/sw.js"
grep -q 'sova-static' "$work/sw.js"
curl -fsS "http://127.0.0.1:$port/icon-owl.svg" | grep -q '<svg'

# Preflight отражает разрешённый origin, а не зашитый localhost
curl -fsS -X OPTIONS -H 'Origin: http://127.0.0.1:8610' \
  -D "$work/preflight.headers" -o /dev/null \
  "http://127.0.0.1:$port/api/v1/doska/tasks"
tr -d '\r' <"$work/preflight.headers" >"$work/preflight.clean"
grep -qi '^access-control-allow-origin: http://127.0.0.1:8610$' "$work/preflight.clean"

# Анализ-3 (автоматизированная часть): реальный Chromium выполняет страницу.
# Падение ES-модуля (дубль декларации, битый импорт) не ловится curl'ом.
CHROMIUM=${CHROMIUM:-/run/current-system/sw/bin/chromium}
"$CHROMIUM" --headless=new --disable-gpu --no-sandbox --enable-logging=stderr \
  --virtual-time-budget=10000 --dump-dom "http://127.0.0.1:$port/#token=probe" \
  >"$work/dom.html" 2>"$work/console.log"
if ! grep -q '<div id="app" data-app' "$work/dom.html"; then
  echo "модуль app.js не выполнился: showApp не сработал" >&2
  grep -iE 'CONSOLE' "$work/console.log" | head -5 >&2
  exit 1
fi
if grep -qiE 'CONSOLE.*(SyntaxError|uncaught|already been declared)' "$work/console.log"; then
  echo "ошибки JS на странице — см. console.log" >&2
  exit 1
fi

printf 'web wiring ok\n'
