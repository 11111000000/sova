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

# Fake Doska читает fixture при каждом запросе: один процесс покрывает фазы
# «обычный ответ», «пусто», «потолок limit» и «сервер умер».
cat > "$work/fake_doska.py" <<'PY'
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port = int(sys.argv[1])
fixture = sys.argv[2]

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if not self.path.startswith("/api/v1/tasks/mine"):
            self.send_error(404)
            return
        try:
            with open(fixture, "rb") as file:
                body = file.read()
        except OSError:
            self.send_error(500)
            return
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", port), Handler).serve_forever()
PY

cat > "$work/doska-default.json" <<'JSON'
{"items":[
  {"id":"dsk-p1","ref":"DSK-P1","title":"P1 task","status":"todo","priority":"p1","due_at":null},
  {"id":"dsk-p0","ref":"DSK-P0","title":"P0 task","status":"todo","priority":"p0","due_at":"2026-12-06T12:00:00Z"}
]}
JSON
printf '{"items":[]}' > "$work/doska-empty.json"
python3 - "$work/doska-many.json" <<'PY'
import json, sys
items = [
    {"id": f"dsk-{i}", "ref": f"DSK-{i}", "title": f"task {i}",
     "status": "todo", "priority": "p2", "due_at": None}
    for i in range(101)
]
with open(sys.argv[1], "w") as file:
    json.dump({"items": items}, file)
PY

fixture="$work/doska-default.json"
python3 "$work/fake_doska.py" "$doska_port" "$fixture" >"$work/fake.log" 2>&1 &
fake_pid=$!

fake_ready=false
for _ in $(seq 1 100); do
  if curl -fsS "http://127.0.0.1:$doska_port/api/v1/tasks/mine" >/dev/null 2>&1; then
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
DOSKA_TOKEN="test-token" \
SOVA_LEDGER_PATH="$ledger" \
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

# Публичная конфигурация входа: origin источника, ничего секретного
curl -fsS "http://127.0.0.1:$sova_port/api/v1/config" > "$work/config.json"
python3 - "$work/config.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert isinstance(body["doska_origin"], str) and body["doska_origin"] != ""
PY

# Диагностика на прод-домене за auth: без токена — 401, а не слив путей
set +e
curl -sS -o "$work/diag-anon.body" -w '%{http_code}' "http://127.0.0.1:$sova_port/api/v1/system/diagnostics" > "$work/diag-anon.status"
diag_anon=$(cat "$work/diag-anon.status")
set -e
if [[ "$diag_anon" != 401 ]]; then
  echo "diagnostics без auth: HTTP $diag_anon (ожидался 401)" >&2
  cat "$work/diag-anon.body" >&2
  exit 1
fi
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/system/diagnostics" > "$work/diag-auth.json"
python3 - "$work/diag-auth.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["doska"]["reachable"] is True
assert body["ledger"]["exists"] is False
PY

set +e
curl -sS -H 'Authorization: Bearer test-token' -o "$work/tasks.body" -w '%{http_code}' "http://127.0.0.1:$sova_port/api/v1/doska/tasks" > "$work/tasks.status"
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
assert body["truncated"] is False
assert [item["ref"] for item in body["items"]] == ["DSK-P1", "DSK-P0"]
assert body["items"][1]["due_at"] == 1796558400.0
PY

curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/resources/ledger" > "$work/ledger.json"
python3 - "$work/ledger.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["version"] == 2
assert body["windows"] == []
assert body["policy"]["protected_tokens"] == 20000
PY

cat > "$work/window-request.json" <<JSON
{"id":"w-week","provider":"openai","kind":"weekly","starts_at":$window_start,"ends_at":$window_end,"capacity_tokens":100000}
JSON
curl -fsS -H 'Authorization: Bearer test-token' -H 'content-type: application/json' -d @"$work/window-request.json" \
  "http://127.0.0.1:$sova_port/api/v1/resources/windows" > "$work/window.json"
python3 - "$work/window.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["id"] == "w-week"
assert body["remaining_tokens"] == 100000
assert body["used_tokens"] == 0
PY

cat > "$work/usage-request.json" <<JSON
{"id":"u-1","provider":"openai","source":"doska","external_id":"dsk-p0","window_id":"w-week","started_at":$usage_start,"ended_at":$usage_end,"input_tokens":300,"output_tokens":100,"result":"completed"}
JSON
curl -fsS -H 'Authorization: Bearer test-token' -H 'content-type: application/json' -d @"$work/usage-request.json" \
  "http://127.0.0.1:$sova_port/api/v1/resources/usage" > "$work/usage.json"
python3 - "$work/usage.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["total_tokens"] == 400
PY

curl -fsS -H 'Authorization: Bearer test-token' -H 'content-type: application/json' \
  -d '{"max_active_tasks":2,"protected_tokens":10000,"default_token_p50":5000,"default_token_p80":12000}' \
  "http://127.0.0.1:$sova_port/api/v1/resources/policy" > "$work/policy.json"
python3 - "$work/policy.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["max_active_tasks"] == 2
assert body["protected_tokens"] == 10000
PY

curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan.json"
python3 - "$work/plan.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["mode"] == "advisory"
assert [task["ref"] for task in body["selected_tasks"]] == ["DSK-P0", "DSK-P1"]
assert body["deferred_tasks"] == []
assert body["selected_tasks"][0]["reason_codes"][0] == "priority_p0"
assert body["bound_kind"] == "conservative_upper_bound"
assert body["tokens_bound"] == 24000.0
assert body["agent_hours_bound"] is None
assert body["protected_demand_p80"] == 24000.0
assert body["degraded"] == []
PY

# Append-only история: план сохранён и читается тем же id
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/plans?limit=5" > "$work/plans.json"
python3 - "$work/plans.json" "$work/plan.json" <<'PY'
import json, sys
plans, plan = sys.argv[1], sys.argv[2]
with open(plans) as fh:
    history = json.load(fh)
with open(plan) as fh:
    current = json.load(fh)
assert history["count"] >= 1
assert history["items"][0]["id"] == current["id"]
assert history["items"][0]["bound_kind"] == "conservative_upper_bound"
PY

# Принятие плана: append-only факт в отдельном файле
plan_id=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['id'])" "$work/plan.json")
curl -fsS -H 'Authorization: Bearer test-token' -H 'content-type: application/json' \
  -d "{\"plan_id\":\"$plan_id\"}" \
  "http://127.0.0.1:$sova_port/api/v1/plans/accept" > "$work/accept.json"
python3 - "$work/accept.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["type"] == "acceptance"
assert body["plan_id"] != ""
assert body["accepted_at"] > 0
PY
curl -fsS -H 'Authorization: Bearer test-token' \
  "http://127.0.0.1:$sova_port/api/v1/plans/acceptances?limit=5" > "$work/acceptances.json"
python3 - "$work/acceptances.json" "$plan_id" <<'PY'
import json, sys
list_file, plan_id = sys.argv[1], sys.argv[2]
with open(list_file) as fh:
    body = json.load(fh)
assert body["count"] == 1
assert body["items"][0]["plan_id"] == plan_id
PY

# WIP-лимит: политика человека обязана ограничивать advisory-план
curl -fsS -H 'Authorization: Bearer test-token' -H 'content-type: application/json' \
  -d '{"max_active_tasks":1,"protected_tokens":10000,"default_token_p50":5000,"default_token_p80":12000}' \
  "http://127.0.0.1:$sova_port/api/v1/resources/policy" > "$work/policy-wip.json"
python3 - "$work/policy-wip.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["max_active_tasks"] == 1
PY
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan-wip.json"
python3 - "$work/plan-wip.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert [task["ref"] for task in body["selected_tasks"]] == ["DSK-P0"]
assert [item["reason"] for item in body["deferred_tasks"]] == ["max_active_tasks_reached"]
PY

# Ledger v2: расход — вывод из фактов, окно числом не владеет
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/resources/ledger" > "$work/ledger-after.json"
python3 - "$work/ledger-after.json" "$ledger" <<'PY'
import json, sys
api, file = sys.argv[1], sys.argv[2]
with open(api) as fh:
    body = json.load(fh)
window = body["windows"][0]
assert window["used_tokens"] == 400.0
assert window["remaining_tokens"] == 99600.0
with open(file) as fh:
    stored = json.load(fh)
assert stored["version"] == 2
assert "used_tokens" not in stored["windows"][0]
assert stored["usage_events"][0]["id"] == "u-1"
PY

# Бэкапы: несколько перезаписей ledger оставили копии в backups/
backups_dir="$(dirname "$ledger")/backups"
backup_count=$(ls "$backups_dir" 2>/dev/null | grep -c '\.bak$' || true)
if [[ "$backup_count" -lt 1 ]]; then
  echo "backups: ожидалась хотя бы одна копия, найдено $backup_count" >&2
  exit 1
fi

# Диагностика с факты ledger: окна и события посчитаны из v2-хранилища;
# и повторно — без токена по-прежнему 401
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/system/diagnostics" > "$work/diag-auth2.json"
python3 - "$work/diag-auth2.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["ledger"]["windows"] == 1
assert body["ledger"]["usage_events"] == 1
assert body["doska"]["reachable"] is True
PY
set +e
curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$sova_port/api/v1/system/diagnostics" > "$work/diag-anon2.status"
diag_anon2=$(cat "$work/diag-anon2.status")
set -e
if [[ "$diag_anon2" != 401 ]]; then
  echo "diagnostics повторно без auth: HTTP $diag_anon2 (ожидался 401)" >&2
  exit 1
fi

# Анализ-3, фаза «пусто»: ноль задач — явное пустое состояние
cp "$work/doska-empty.json" "$fixture"
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan-empty.json"
python3 - "$work/plan-empty.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["selected_tasks"] == []
assert body["deferred_tasks"] == []
assert "Нет открытых задач" in body["explanation"]
PY

# Анализ-3, фаза «потолок limit»: усечение видно и в tasks, и в плане
cp "$work/doska-many.json" "$fixture"
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/tasks" > "$work/tasks-many.json"
python3 - "$work/tasks-many.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["count"] == 100
assert body["truncated"] is True
PY
curl -fsS -H 'Authorization: Bearer test-token' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan-many.json"
python3 - "$work/plan-many.json" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    body = json.load(file)
assert body["degraded"] == ["tasks_truncated"]
PY

# Журнал не блокирует совет: недоступный путь истории не роняет план
mkdir -p "$work/ro-history"
chmod 555 "$work/ro-history"
sova2_port=$((sova_port + 1))
DOSKA_URL="http://127.0.0.1:$doska_port" \
DOSKA_TOKEN="test-token" \
SOVA_LEDGER_PATH="$work/ledger2.json" \
SOVA_PLAN_HISTORY_PATH="$work/ro-history/plans.jsonl" \
"$exe" serve --port "$sova2_port" >"$work/sova2.log" 2>&1 &
sova2_pid=$!
ready2=false
for _ in $(seq 1 100); do
  if curl -fsS "http://127.0.0.1:$sova2_port/healthz" >/dev/null 2>&1; then ready2=true; break; fi
  sleep 0.1
done
if [[ "$ready2" != true ]]; then
  echo "Второй Sova не поднялся" >&2
  exit 1
fi
set +e
curl -sS -H 'Authorization: Bearer test-token' -o "$work/plan-resilient.body" -w '%{http_code}' \
  -X POST -H 'content-type: application/json' \
  -d '{"tasks":[{"source":"doska","external_id":"x","ref":"X-1","title":"X","status":"todo","priority":"p2","due_at":null,"token_p50":1000,"token_p80":2000,"assignee_id":null}],"windows":[{"id":"w","provider":"p","kind":"manual","starts_at":1,"ends_at":9999999999,"capacity_tokens":100000}],"policy":{"max_active_tasks":2,"protected_tokens":0,"default_token_p50":1000,"default_token_p80":2000}}' \
  "http://127.0.0.1:$sova2_port/api/v1/plan" > "$work/plan-resilient.status"
resilient_status=$(cat "$work/plan-resilient.status")
set -e
if [[ "$resilient_status" != 200 ]]; then
  echo "План с недоступным журналом: HTTP $resilient_status (ожидался 200)" >&2
  cat "$work/plan-resilient.body" >&2
  exit 1
fi
grep -q '"ref":"X-1"' "$work/plan-resilient.body"
kill "$sova2_pid" 2>/dev/null || true
wait "$sova2_pid" 2>/dev/null || true
chmod 755 "$work/ro-history"

# Анализ-3, фаза «Doska недоступен»: 502, а не тишина и не «войдите заново»
kill "$fake_pid" 2>/dev/null || true
wait "$fake_pid" 2>/dev/null || true
fake_pid=""
set +e
curl -sS -H 'Authorization: Bearer test-token' -o "$work/plan-down.body" -w '%{http_code}' "http://127.0.0.1:$sova_port/api/v1/doska/plan" > "$work/plan-down.status"
down_status=$(cat "$work/plan-down.status")
set -e
if [[ "$down_status" != 502 ]]; then
  echo "Doska down: HTTP $down_status" >&2
  cat "$work/plan-down.body" >&2
  exit 1
fi

printf 'contract ok\n'
