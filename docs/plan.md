# План Sova MVP

## 0. Каркас

- репозиторий `Sova`;
- OCaml 5-бэкенд и TypeScript-фронт;
- домен advisory-планирования;
- API `/api/v1/plan` и CLI `sova serve`;
- тесты правил приоритета и резерва.

## 1. Doska TaskSource

- чтение `GET /api/v1/tasks/mine`;
- нормализация `TaskProjection`;
- конфигурация через `DOSKA_URL` и `DOSKA_TOKEN`;
- обработка отказа API как значения, а не необработанного исключения.

## 2. Ресурсы

- Resource Ledger с JSON-файлом, atomic write и flock;
- ручные токенные окна `five_hour`, `weekly`, `manual`;
- фактические usage events;
- защищённый резерв P0/P1;
- policy через API;
- честное отображение неопределённости.

## 2.1 Интеграция Doska

- `GET /api/v1/doska/tasks`;
- `GET /api/v1/doska/plan`;
- конфигурация из `DOSKA_URL` и `DOSKA_TOKEN`;
- fake-server contract test в `dune runtest`.

## 3. Human attention

- opt-in окна внимания;
- очередь вопросов;
- пакетирование вместо потока уведомлений.

## 4. Execution

- capability-токены;
- advisory → semi-auto → autonomous;
- checkpoint и cancel;
- evidence выполненной работы возвращается во внешний трекер.

## 5. Внешние трекеры

- Jira, Linear или GitHub Projects;
- один общий контракт `TaskSource`;
- идемпотентные проекции;
- явная политика конфликтов.
