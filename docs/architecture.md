# Архитектура Sova

Дата обновления: 2026-12-05  
Статус: действующая архитектура MVP  
Владелец: Peter

## Продукт и модуль

**Sova** — модульная коробка планирования AI-работы.

**Sova Planner** — bounded context, который строит advisory-план из внешних
задач, ресурсных окон, политик и фактов выполнения.

Sova не заменяет Doska. Doska остаётся трекером обязательств и первым
TaskSource. Later Sova может читать Jira, Linear и GitHub Projects через тот же
контракт.

## Текущая форма

MVP 0 — **advisory-only**. Sova читает задачи и предлагает план. Автозапуск
агентов выключен. Следующие режимы включаются только отдельным решением
владельца:

1. **Advisory** — предложить и объяснить.
2. **Semi-auto** — выполнять заранее разрешённые действия внутри guardrails.
3. **Autonomous** — планировать и запускать агентов по явной политике.

## Стек

| Слой | Технология | Правило |
|---|---|---|
| Backend | OCaml 5 + Dune | чистый домен; `-w +8 -warn-error +a`; `result` вместо исключений |
| API | Dream + Yojson | нормализация JSON только на границе |
| Frontend core | TypeScript strict | чистая логика без DOM |
| Frontend UI | vanilla Web/JS + `@sova/core` через vendor-сборку | фреймворк только при доказанной необходимости |
| Dev environment | Nix | проверки должны работать там, где их запускают |

## Bounded contexts

| Контекст | Владение | Не делает |
|---|---|---|
| TaskSource | чтение внешнего трекера | изменение внешней системы по умолчанию |
| TaskProjection | нормализованная проекция задачи | владение истиной задачи |
| Policy Engine | правила приоритета, резерва, WIP | автономную смену политики |
| Resource Ledger | окна, usage events, policy, неопределённость | фальшивую точность |
| Planner | PlanVersion, reason codes, stop conditions | автозапуск в MVP |
| Attention Broker | очередь вопросов человеку | поток уведомлений вне окна |
| Execution Bridge | запуск/чекпоинт/отмена агентов | человеческую приёмку |
| Feedback Loop | прогноз vs факт | переписывание фактов внешних систем |

## Контракты

### TaskSource

Минимальный контракт источника задач:

- `source`, `external_id`, `ref`;
- `title`, `status`, `priority`, `due_at`;
- идемпотентная проекция и обнаружение конфликтов;
- capabilities: read, comment, transition.

Первый адаптер: Doska `GET /api/v1/tasks/mine`.

Ответ Doska обрезается до `page_limit = 100`; достижение потолка возвращает
`truncated: true`, а план получает `degraded: ["tasks_truncated"]` — молчаливое
обрезание запрещено. Счётчики статусов агрегируются на сервере.

`due_at` внутри домена — Unix-секунды. Граница Doska разбирает ISO-8601
подмножество `YYYY-MM-DD[ T]HH:MM:SS[.frac][Z|±HH[:MM]]`; дата без времени и
время без зоны читаются как UTC, доли секунды отбрасываются. Неразборчивая
строка — ошибка границы, а не тихое «задача без срока».

### Статусы планирования

Планируем только работу, на которую можно тратить ресурсы сейчас: `Todo`,
`Backlog`, `In_progress`, `Needs_input`. `In_review` и `Blocked` ждут человека
или разблокировки — это территория Attention Broker, а не токенного окна.
`Done` и `Cancelled` терминальны.

### ResourceProvider

Окно имеет `provider`, `kind`, `starts_at`, `ends_at`, `capacity_tokens` и
`used_tokens`. Поддерживаются виды `five_hour`, `weekly` и `manual`. Пересечение
окон одного provider + kind запрещено; окна разных видов могут перекрываться.

### UsageEvent

Usage event фиксирует источник, задачу, окно, время и расход
`input_tokens + output_tokens`. Повторный `id` отклоняется. Запись увеличивает
`used_tokens` подходящего окна.

`used_tokens` не хранится в окне: расход выводится из usage facts при чтении
(инвариант 4 ADR 0005). Запись usage добавляет факт и не мутирует окно.

Явный `window_id` — доверенная ссылка только после проверки: провайдер события
и его временные границы обязаны совпадать с окном. Расход в чужое окно —
ошибка, а не молчаливое списание.

### PolicySet

Policy принадлежит человеку. В MVP хранится:

- `max_active_tasks`;
- `protected_tokens` — резерв для P0/P1;
- `default_token_p50`;
- `default_token_p80`.

`max_active_tasks` enforced: задачи сверх лимита не выбираются, а попадают в
`deferred_tasks` с reason code `max_active_tasks_reached`. `In_progress`-задачи
считаются активными и занимают слоты WIP.

### PlanVersion

План — версионируемая проекция с:

- `selected_tasks`;
- `deferred_tasks` и причиной отложения;
- `reason_codes`;
- explanation;
- `tokens_bound` и `agent_hours_bound` — две валюты (токены и часы агента),
  которые никогда не смешиваются; курс токен↔час появится только из
  калибровки Ф3, а не из константы;
- `bound_kind = conservative_upper_bound`: Σ p80 — честная верхняя граница,
  а не «p80 суммы» (квантили не складываются);
- `protected_demand_p80` — спрос P0/P1 видим планировщику; политику резерва
  меняет только человек;
- `degraded` — флаги деградации, например `tasks_truncated`;
- будущими stop conditions и policy hash.

`id` уникален внутри процесса: секунды плюс монотонный счётчик. Два плана,
построенные за одну секунду, не получают один идентификатор.

## Текущие API

| Метод и путь | Назначение |
|---|---|
| `GET /healthz` | живость |
| `GET /api/v1/version` | версия и режим |
| `POST /api/v1/plan` | synthetic advisory-план |
| `GET /api/v1/doska/tasks` | живая проекция задач Doska |
| `GET /api/v1/doska/plan` | план по живым задачам и ledger |
| `GET /api/v1/system/diagnostics` | здоровье системы (без auth-guard) |
| `GET /api/v1/resources/usage-report` | агрегат расхода: burn rate, прогноз, свежие события |
| `GET /api/v1/plans?limit=N` | последние сохранённые PlanVersion |
| `GET /api/v1/resources/ledger` | окна, usage events, policy |
| `POST /api/v1/resources/windows` | добавить окно |
| `POST /api/v1/resources/usage` | зафиксировать расход |
| `POST /api/v1/resources/policy` | обновить policy |

### System diagnostics

`GET /api/v1/system/diagnostics` — единственный маршрут без auth-guard:
сервер слушает только 127.0.0.1, а наблюдать за здоровьем нужно и тогда,
когда вход через Doska сломан. Персональных данных нет, токен не
возвращается. Живость Doska — HEAD-проба корня по кодам curl (0 — ответ, 6 —
DNS, 7 — соединение, 28 — таймаут); содержимое не разбирается.

### Usage report

`GET /api/v1/resources/usage-report` — чистая агрегация фактов ledger в
`sova_ledger.Report`: burn rate по прошедшему времени активного окна,
прогноз исчерпания только при положительном расходе; будущее окно честно
сообщает «данных нет». Свежие usage events — последние 20, новые первыми.

### Plan history

Каждый построенный `doska/plan` дописывается строкой JSONL в
`~/.local/state/sova/plan-history.jsonl` (`SOVA_PLAN_HISTORY_PATH`).
Хранилище append-only: переписывать прошлое запрещено; запись — best effort,
отказ виден в журнале сервера. `GET /api/v1/plans?limit=N` возвращает
последние версии первыми вместе со счётчиками `total`, `truncated`,
`skipped` (повреждённые строки не блокируют чтение).

Помимо API, Dream раздаёт веб-UI из `frontend/apps/web` в том же origin
(корень `/`, статика `/app.js`, `/styles.css`, `/vendor/**`). Фронтенд ходит
по относительным путям через `SovaClient` из `@sova/core`; HTTP-слой и
форматирование reason codes в DOM не дублируются. Экран живёт по
hash-роутингу `#now/#resources/#tasks/#system`; автообновление идёт с
backoff (30 с → 120 с после трёх неудач) и паузой на скрытой вкладке. Каталог UI ищется по
`SOVA_WEB_ROOT`, затем по обычным путям репозитория; Nix-пакет без фронтенда
продолжает работать как чистый API. CORS нужен только отдельному static-серверу
в разработке; разрешённые origin'ы (`localhost:8610`, `127.0.0.1:8610`) живут
в одном модуле и одинаковы для preflight и обычных ответов.

## Persistence

В MVP Resource Ledger хранится в JSON-файле:

```sh
~/.local/state/sova/resource-ledger.json
```

Переопределение:

```sh
SOVA_LEDGER_PATH=/path/to/resource-ledger.json
```

Запись атомарная: temporary file, rename, права `0600`. Обновление идёт под
`flock`. Для solo-профиля этого достаточно.

Ledger — версия 2: окна без `used_tokens`. Файлы v1 мигрируют автоматически
при загрузке (старое поле игнорируется, число выводится из фактов); файл
новее поддерживаемой версии — явная ошибка «обнови Sova», а не молчаливая
попытка разбора. Перед каждой перезаписью текущий файл копируется в
`<state>/backups/`, хранятся последние 10 копий — state живёт вне git и не
требует ручного бэкапа. Переход на SQLite или PostgreSQL
возможен без изменения домена, когда появится многопользовательский доступ.

## Интеграция Doska

Конфигурация только из окружения:

```sh
DOSKA_URL
```

Сервер не имеет служебного `DOSKA_TOKEN`: запрос идет от пользователя,
вошедшего в Doska через Mattermost. Токен передается curl через stdin-конфиг
и не попадает в argv. Sova читает Doska read-only. Она не меняет статусы
и не пересчитывает git-факты.

## Правила границ

1. Домен не знает про HTTP, БД и JSON.
2. API и адаптеры нормализуют внешние данные на границе.
3. Добавление статуса, приоритета или источника ломает все неполные `match`.
4. План не становится источником правды.
5. Execution не включается без capability и человеческого решения.

## Что будет дальше

1. Calibration: сравнение p50/p80 с фактом.
2. Human attention queue: opt-in окна и пакетные вопросы.
3. Guarded execution: capability-токены, checkpoint, cancel, audit.
4. Второй TaskSource: Jira, Linear или GitHub Projects.
5. Enterprise profile: tenancy, SSO, RBAC, audit, retention.

Подробности эксплуатации и стартовые команды — `docs/handoff.md`.
