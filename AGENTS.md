# AGENTS.md — Sova

**Sova** — планировщик ритма работы с AI. Он соединяет обязательства из внешних источников, токенные бюджеты, агентные рантаймы и окна внимания человека.

## Главный принцип

Sova не владеет истиной о задачах. Источник задач — внешний: сначала Doska, потом Jira, Linear и GitHub Projects. `TaskProjection` — проекция для планирования, а не второй трекер.

## Границы

| Контекст | Отвечает за | Не делает |
|---|---|---|
| TaskSource | чтение и нормализацию внешних задач | изменение внешнего трекера по умолчанию |
| Policy Engine | приоритеты, резервы, WIP, эскалации | смену политики без права человека |
| Resource Ledger | токенные окна, расход и прогнозы | фальшивую точность при отсутствии данных |
| Planner | advisory-план, reason codes, stop conditions | автозапуск без явного права |
| Attention Broker | очередь вопросов человеку | уведомления вне выбранных окон |
| Execution Bridge | запуск, checkpoint и отмену агентов | человеческую приёмку |

## Стек и границы

**Бэкенд — OCaml 5.** Домен не знает про БД, HTTP и JSON. API — адаптер. Ошибки домена — значения (`result`), а не исключения. Предупреждения — ошибки: `-w +8 -warn-error +a`.

**Фронтенд — TypeScript-ядро и vanilla-представление.** Чистая логика в `packages/core`, DOM — в `apps/web`. Пока vanilla дешевле фреймворка, фреймворк не добавляется. Правила представления — `frontend/PRACTICES.md`.

## Правила разработки

1. Добавил статус, приоритет или источник — обнови все места, где они разбираются; компилятор обязан ловить неполный `match`.
2. Домен не знает про БД, HTTP и JSON; API и адаптеры делают нормализацию на границе.
3. Секреты только из окружения: `DOSKA_URL`, `DOSKA_TOKEN`. Не добавлять их в код, тесты и логи. Ledger может содержать только неперсональные ресурсные метрики; человеческие окна — opt-in.
4. Нетривиальное правило планирования — тест: сначала поведение, потом реализация.
5. Фронт не содержит бизнес-правил; данные приходят агрегированными, состояния пусто/загрузка/ошибка/усечение обязательны.
6. Комментарий объясняет «почему», а не «что».
7. Новое обязательство получает verifier, falsifier и control. Зелёный результат без control — не доказательство.

## Команды

```sh
nix develop -c dune build --root backend
nix develop -c dune runtest --root backend
npm --prefix frontend install
npm --prefix frontend run typecheck
npm --prefix frontend run test
```

## Текущая стадия

MVP 0 — advisory-only. Sova читает Doska и предлагает план. Автозапуск агентов не включается без отдельного решения владельца.

<!-- math-coding:begin -->
## math-coding in this project

Sova Planner даёт объяснимый advisory-план по внешним задачам с учётом токенных окон, политик и внимания человека

19 claim(s).

```sh
mathc run
```

Every verb: mathc help mathc init mathc goal mathc add mathc run mathc map mathc next mathc context mathc waive mathc record mathc install mathc doctor mathc compact mathc adopt mathc import-adr mathc import-junit mathc authorize mathc approve mathc re-evaluate mathc review-source mathc review-decision mathc migrate mathc mcp mathc archive mathc bundle mathc amend
<!-- math-coding:end -->
