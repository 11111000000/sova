#!/usr/bin/env bash
set -euo pipefail

exe=$1
work=${TMPDIR:-/tmp}/sova-contract-$$
mkdir -p "$work"
sova_port=$((18000 + RANDOM % 1000))
doska_port=$((19000 + RANDOM % 1000))
ledger="$work/resource-ledger.json"
now=$(date +%s)
window_start=$((now - 1000))
window_end=$((now + 1000))
usage_start=$((now - 600))
usage_end=$((now - 300))
sova_pid=""
fake_pid=""

cleanup() {
  if [[ "${SOVA_KEEP:-}" == 1 ]]; then
    echo "keep=$work sova=$sova_port doska=$doska_port" >&2
    return
  fi
  [[ -n "$sova_pid" ]] && kill "$sova_pid" 2>/dev/null || true
  [[ -n "$fake_pid" ]] && kill "$fake_pid" 2>/dev/null || true
  [[ -n "$sova_pid" ]] && wait "$sova_pid" 2>/dev/null || true
  [[ -n "$fake_pid" ]] && wait "$fake_pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

cat > "$work/fake_doska.py" <<'PY'
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port = int(sys.argv[1])

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if not self.path.startswith("/api/v1/tasks/mine"):
            self.send_error(404)
            return
        body = json.dumps({
            "items": [
                {
                    "id": "dsk-p1", "ref": "DSK-P1", "title": "P1 task",
                    "status": "todo", "priority": "p1", "due_at": None
                },
                {
                    "id": "dsk-p0", "ref": "DSK-P0", "title": "P0 task",
                    "status": "todo", "priority": "p0", "due_at": "2026-12-06T12:00:00Z"
                }
            ]
        }).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", port), Handler).serve_forever()
PY

python3 "$work/fake_doska.py" "$doska_port" >"$work/fake.log" 2>&1 &
fake_pid=$!

fake_ready=false
for _ in $(seq 1 100); do
  if curl -fsS "http://127.0.0.1:$doska_port/api/v1/tasks/mine?limit=1" >/dev/null 2>&1; then
    fake_ready=true
    break
  fi
  sleep 0.1
done
if [[ "$fake_ready" != true ]]; then
  echo "Fake Doska API не поднялся" >&2
  cat "$work/fake.log" >&2
  exit 1
fi

DOSKA_URL="http://127.0.0.1:$doska_port" \
SOVA_LEDGER_PATH="$ledger" \
SOVA_PLAN_HISTORY_PATH="$work/plan-history.jsonl" \
"$exe" serve --port "$sova_port" >"$work/sova.log" 2>&1 &
sova_pid=$!

ready=false
for _ in $(seq 1 100); do
  if curl -fsS "http://127.0.0.1:$sova_port/healthz" >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 0.1
done
if [[ "$ready" != true ]]; then
  echo "Sova API не поднялся" >&2
  cat "$work/sova.log" >&2
  exit 1
fi

curl -fsS "http://127.0.0.1:$sova_port/healthz" > "$work/health.json"
python3 - "$work/health.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["status"] == "ok"
assert body["service"] == "Sova"
PY

set +e
unauth_status=$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$sova_port/api/v1/doska/tasks")
set -e
if [[ "$unauth_status" != 401 ]]; then
  echo "Sova без токена отвечает $unauth_status, а не 401" >&2
  exit 1
fi

set +e
curl -sS -o "$work/tasks.body" -w '%{http_code}' -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/tasks" > "$work/tasks.status"
tasks_status=$(cat "$work/tasks.status")
set -e
if [[ "$tasks_status" != 200 ]]; then
  echo "Doska tasks HTTP $tasks_status" >&2
  cat "$work/tasks.body" >&2
  exit 1
fi
mv "$work/tasks.body" "$work/tasks.json"
python3 - "$work/tasks.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["source"] == "doska"
assert body["count"] == 2
assert [item["ref"] for item in body["items"]] == ["DSK-P1", "DSK-P0"]
assert body["items"][1]["due_at"] == 1796558400.0
PY

curl -fsS -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/resources/ledger" > "$work/ledger.json"
python3 - "$work/ledger.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["version"] == 1
assert body["windows"] == []
assert body["policy"]["protected_tokens"] == 20000
PY

cat > "$work/window-request.json" <<JSON
{"id":"w-week","provider":"openai","kind":"weekly","starts_at":$window_start,"ends_at":$window_end,"capacity_tokens":100000}
JSON
curl -fsS -H 'authorization: Bearer test-token' -H 'content-type: application/json' -d @"$work/window-request.json" \
  "http://127.0.0.1:$sova_port/api/v1/resources/windows" > "$work/window.json"
python3 - "$work/window.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["id"] == "w-week"
assert body["remaining_tokens"] == 100000
PY

cat > "$work/usage-request.json" <<JSON
{"id":"u-1","provider":"openai","source":"doska","external_id":"dsk-p0","window_id":"w-week","started_at":$usage_start,"ended_at":$usage_end,"input_tokens":300,"output_tokens":100,"result":"completed"}
JSON
curl -fsS -H 'authorization: Bearer test-token' -H 'content-type: application/json' -d @"$work/usage-request.json" \
  "http://127.0.0.1:$sova_port/api/v1/resources/usage" > "$work/usage.json"
python3 - "$work/usage.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["total_tokens"] == 400
PY

curl -fsS -H 'authorization: Bearer test-token' -H 'content-type: application/json' \
  -d '{"max_active_tasks":2,"protected_tokens":10000,"default_token_p50":5000,"default_token_p80":12000}' \
  "http://127.0.0.1:$sova_port/api/v1/resources/policy" > "$work/policy.json"
python3 - "$work/policy.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["max_active_tasks"] == 2
assert body["protected_tokens"] == 10000
PY

curl -fsS -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan.json"
python3 - "$work/plan.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["mode"] == "advisory"
assert [task["ref"] for task in body["selected_tasks"]] == ["DSK-P0", "DSK-P1"]
assert body["deferred_tasks"] == []
assert body["selected_tasks"][0]["reason_codes"][0] == "priority_p0"
PY

# WIP-лимит: политика человека обязана ограничивать advisory-план
curl -fsS -H 'authorization: Bearer test-token' -H 'content-type: application/json' \
  -d '{"max_active_tasks":1,"protected_tokens":10000,"default_token_p50":5000,"default_token_p80":12000}' \
  "http://127.0.0.1:$sova_port/api/v1/resources/policy" > "$work/policy-wip.json"
python3 - "$work/policy-wip.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["max_active_tasks"] == 1
PY
curl -fsS -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan-wip.json"
python3 - "$work/plan-wip.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert [task["ref"] for task in body["selected_tasks"]] == ["DSK-P0"]
assert [item["reason"] for item in body["deferred_tasks"]] == ["max_active_tasks_reached"]
PY

# Диагностика без auth: сервер слушает только localhost, а наблюдать за
# здоровьем нужно и когда вход сломан
curl -fsS "http://127.0.0.1:$sova_port/api/v1/system/diagnostics" > "$work/diagnostics.json"
python3 - "$work/diagnostics.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["service"] == "Sova"
assert body["mode"] == "advisory"
assert body["uptime_seconds"] >= 0
assert body["doska"]["configured"] is True
assert body["doska"]["reachable"] is True
assert body["ledger"]["exists"] is True
assert body["ledger"]["windows"] == 1
assert body["ledger"]["usage_events"] == 1
PY

# Отчёт по расходу: агрегат считает бэкенд
curl -fsS -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/resources/usage-report" > "$work/usage-report.json"
python3 - "$work/usage-report.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert len(body["windows"]) == 1
window = body["windows"][0]
assert window["capacity_tokens"] == 100000
assert window["used_tokens"] == 400
assert window["remaining_tokens"] == 99600
assert window["usage_events"] == 1
assert window["burn_tokens_per_hour"] > 0
assert window["exhausts_at"] is not None
assert len(body["recent_events"]) == 1
assert body["recent_events"][0]["total_tokens"] == 400
PY

# История планов: append-only, последние версии первыми
curl -fsS -H 'authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/plans?limit=10" > "$work/plans.json"
python3 - "$work/plans.json" "$work/plan-wip.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
with open(sys.argv[2]) as file:
    latest = json.load(file)
assert body["total"] == 2
assert body["truncated"] is False
assert body["count"] == 2
assert body["items"][0]["id"] == latest["id"]
assert body["items"][0]["explanation"] == latest["explanation"]
PY

if [[ ! -f "$ledger" ]]; then
  echo "ledger не сохранён" >&2
  exit 1
fi
python3 - "$ledger" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["usage_events"][0]["id"] == "u-1"
assert body["windows"][0]["used_tokens"] == 400
PY
