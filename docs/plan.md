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

- ручные токенные окна;
- фактические usage events;
- защищённый резерв P0/P1;
- честное отображение неопределённости.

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
