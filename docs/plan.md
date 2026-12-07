# План Sova

## Целевой план (по ADR 0005 — единая модель системы)

Порядок фаз не произвольный: сначала формализация, потом внимание, потом
калибровка; второй TaskSource и execution — только после замыкания петли
прогноз→факт.

### Ф1. Формализация модели

Дизайн зафиксирован в ADR 0006 (`docs/adr/0006-phase-1-formalization-design.md`):
двухвалютная модель без фальшивого курса, честная бюджетная граница
(conservative upper bound), TTL-проекции с явным усечением, `used_tokens`
как вывод из фактов, SQLite DDL за флагом.

- provenance оценок: `observation | estimate | default`;
- проекции задач с TTL и `snapshot_hash`;
- инварианты 1–4 из ADR 0005 в тестах;
- SQLite-схема и план миграции из JSON.

### Ф2. Attention Broker — третий ритм

- `attention_windows`: ручные opt-in окна focus/review/questions;
- `questions`: очередь с пакетированием, статус queued→delivered→answered;
- Planner учитывает окна: задачи, требующие человека, планируются только
  в его окна.

### Ф3. Калибровка

- `forecasts` с resolution по usage facts;
- forecast error и hunger P0/P1;
- калиброванные оценки заменяют константные дефолты p50/p80.

### Ф4. Хранилище

- SQLite canonical solo-store, транзакционные инварианты;
- миграция из JSON-ledger и JSONL-истории, экспорт;
- retention plan-history и явные права удаления.

### Ф5. Auth-зрелость

- кэш валидации токена;
- различие 401 «токен невалиден» и 502 «Doska недоступен»;
- scopes: read vs policy-write;
- публичная конфигурация с сервера вместо зашитого origin в JS.

### Ф6. Второй TaskSource

- Jira или Linear через общий контракт `TaskSource`;
- идемпотентные проекции, политика конфликтов;
- только после работающей калибровки (Ф3).

### Ф7. Guarded execution

- `AgentRun`: capability, budget claim, checkpoint, cancel;
- включается отдельным решением владельца; до этого — отсутствует.

---

## Исторический план MVP (срез 0, реализован)

### 0. Каркас

- репозиторий `Sova`;
- OCaml 5-бэкенд и TypeScript-фронт;
- домен advisory-планирования;
- API `/api/v1/plan` и CLI `sova serve`;
- тесты правил приоритета и резерва.

### 1. Doska TaskSource

- чтение `GET /api/v1/tasks/mine`;
- нормализация `TaskProjection`;
- конфигурация через `DOSKA_URL` и `DOSKA_TOKEN`;
- обработка отказа API как значения, а не необработанного исключения.

### 2. Ресурсы

- Resource Ledger с JSON-файлом, atomic write и flock;
- ручные токенные окна `five_hour`, `weekly`, `manual`;
- фактические usage events;
- защищённый резерв P0/P1;
- policy через API;
- честное отображение неопределённости.

### 2.1. Интеграция Doska

- `GET /api/v1/doska/tasks`;
- `GET /api/v1/doska/plan`;
- конфигурация из `DOSKA_URL` и `DOSKA_TOKEN`;
- fake-server contract test в `dune runtest`.

### 3. Human attention

Перенесено в целевую фазу Ф2.

### 4. Execution

Перенесено в целевую фазу Ф7.

### 5. Внешние трекеры

Перенесено в целевую фазу Ф6.
