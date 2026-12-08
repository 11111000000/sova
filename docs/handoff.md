# Handoff — Sova для нового агента

Этот документ — входная точка. Читай его раньше кода.

## Один абзац

**Sova** — модульная коробка планирования AI-работы. **Sova Planner** читает
внешние задачи (первый источник — Doska), учитывает токенные окна, policy и
ресурсы, строит advisory-план с reason codes и откладывает работу, если бюджет
или окно не позволяют. Автозапуск агентов выключен. Sova не второй трекер:
источник правды о задаче остаётся во внешнем трекере.

## Порядок чтения

1. `AGENTS.md` — операционные правила и math-coding блок.
2. `docs/philosophy.md` — принципы и rejected ideas.
3. `docs/adr/0001-sova-planner.md` — базовое архитектурное решение.
4. `docs/adr/0003-same-origin-ui-and-rule-boundaries.md` — same-origin UI.
5. `docs/adr/0004-observability-dashboard.md` — панель наблюдения.
6. `docs/adr/0005-unified-system-model.md` — единая модель и целевая схема данных.
7. `docs/adr/0006-phase-1-formalization-design.md` — дизайн Ф1.
8. `docs/adr/0007-production-deployment-and-single-tenant.md` — прод-деплой
   на sova.sibres.tech и single-tenant доверие.
9. `docs/analysis/gap-analysis-round-2.md` — что упустила первая критика.
10. `docs/architecture.md` — текущая архитектура и контракты.
8. `docs/decision-log.md` — хронология решений владельца.
9. `docs/plan.md` — целевой план фаз и исторический MVP.
10. `docs/open-questions.md` — нерешённые вопросы.
11. `frontend/PRACTICES.md` — стандарт фронтенда.
12. `spec.json` — AIM, SCOPE и claims math-coding.

## Ключевые факты

- **Продукт:** Sova.
- **Планировщик:** Sova Planner.
- **Владелец:** Peter.
- **Дата основания:** 2026-12-03/04.
- **Стек:** OCaml 5 + Dune backend; TypeScript core + vanilla frontend.
- **Режим:** advisory-only.
- **Первый TaskSource:** Doska.
- **Ledger:** локальный JSON v1, atomic write, `flock`.
- **Хранилище по умолчанию:** `~/.local/state/sova/resource-ledger.json`.
- **Конфиг Doska:** `DOSKA_URL`, только окружение; bearer-токен —
  пользовательский и приходит с запросом после входа через Mattermost.
- **Paseo:** проект `Sova` (`prj_22bf540a72502e8b`), workspace «Каркас Sova
  Planner» (`wks_8cdcc3b0653dc2d7`).

## Границы, которые нельзя ломать

1. Sova не второй трекер. `TaskProjection` — проекция, не источник правды.
2. Домен не знает про HTTP, БД и JSON.
3. Execution не включается без отдельного решения владельца и capability-прав.
4. Агент не переписывает policy и не присваивает человеческую приёмку.
5. Зелёный результат без negative control не считается доказательством.
6. Секреты не попадают в код, тесты, argv и логи.
7. Human attention — opt-in; единую модель строим на наблюдаемых данных, псевдонаучные «биоритмы» не используются.

## Текущее состояние

Реализовано:

- OCaml-домен advisory-плана;
- HTTP API Dream;
- Doska adapter;
- Resource Ledger;
- live Doska endpoints;
- минимальный web UX → мобильный: нижняя навигация, safe-area, PWA
  (manifest + service worker), скелетоны, анализ-3 автоматизирован;
- OCaml/Alcotest тесты;
- frontend typecheck/tests/build;
- HTTP contract test с fake Doska;
- same-origin web UI: Dream раздаёт `apps/web`, app.js использует
  `@sova/core` через vendor-сборку, проводка проверяется скриптом;
- панель наблюдения: диагностика системы (без auth-guard), usage report
  (burn rate и прогноз на бэкенде), append-only история планов, доска задач
  со всеми статусами, hash-роутинг и автообновление с backoff;
- ISO-8601 `due_at` на границе Doska, WIP-лимит `max_active_tasks`,
  валидация `window_id` у usage event, уникальные id планов;
- math-coding v7 и стартовые claims.

Не реализовано:

- calibration оценок;
- human attention queue;
- guarded execution;
- capability-токены;
- Jira/Linear/GitHub Projects;
- multi-tenant/SSO/RBAC/audit;
- production installer.

## Команды

```sh
nix develop -c dune build --root backend
nix develop -c dune runtest --root backend
npm --prefix frontend install
npm --prefix frontend run typecheck
npm --prefix frontend run test
npm --prefix frontend run build
mathc doctor
mathc map
mathc next
mathc run
sh scripts/check_handoff.sh
sh scripts/check_web_wiring.sh
```

Evidence `.math/` не коммитится. Спецификация — `spec.json`; её не правят
руками. Изменяют через `mathc add`, `mathc amend`, `mathc archive`.

Прод: https://sova.sibres.tech — деплой командой
`~/Projects/AngaraConfig/bin/rebuild-sova.sh` (build + restart sova.service),
single-tenant по estate-доверию (ADR 0007). Diagnostics на проде за auth.

Запуск сервера:

```sh
nix develop -c dune exec --root backend ./sova_cli/sova.exe -- serve --port 8610
```

UI живёт в том же origin — отдельный static-сервер не нужен. Каталог UI
переопределяется через `SOVA_WEB_ROOT`; сборка vendor для `@sova/core`:

```sh
npm --prefix frontend run build
```

## Environment для Doska

```sh
export DOSKA_URL="..."
```

Не записывай токены в репозиторий и не печатай их. Live-проверку Doska через
UI не имитируй: она подтверждается только входом человека. Fake-server
contract test проверяет форму интеграции, но не живой доступ.

Локальный вход через Mattermost работает: origin `http://127.0.0.1:8610`
(и `localhost:8610`) уже в `DOSKA_AUTH_RETURN_ORIGINS` на стороне Doska
(`services/doska.nix`, estate-allowlist). Для нового окружения — сначала
добавь origin туда, потом проверь, что старт входа даёт 302 на согласие.

## Как работать по math-coding

Статус на 2026-12-07: `mathc run` — green по двадцати активным claims. uncovered
список сообщается вместе с green и остаётся advisory; он не превращается в
скрытый долг.

Активные claims:

1. `advisory-plan-protected-budget`
2. `resource-ledger-persistence`
3. `frontend-reason-format`
4. `live-doska-api-contract`
5. `doska-tasksource-normalization`
6. `planner-wip-and-statuses`
7. `usage-window-attribution`
8. `doska-iso-due-dates`
9. `web-ui-same-origin-core`
10. `system-diagnostics-honest`
11. `plan-history-append-only`
12. `ui-live-observability`
13. `usage-report-backend-aggregation`
14. `handoff-contract` (источник — стабильный ADR 0002; правки handoff больше не требуют review)
15. `planner-honest-budget-and-units`
16. `doska-truncation-explicit`
17. `ledger-derived-usage-migrations`
18. `ledger-backup-rotation`
19. `auth-401-502-split`
20. `system-diagnostics-gated` (прод-домен: за auth, /healthz публичный)
21. `plan-acceptance-signal` (принятие плана — измеряемый факт)

1. Изменил архитектуру или ADR — `mathc re-evaluate`.
2. Новое правило — новый claim с verifier и control.
3. Control обязан менять предмет и ломать verifier.
4. `mathc run` перед коммитом существенного правила.
5. Сообщай green вместе с `uncovered`, unknown и infrastructure failures.
6. `review-source`, `waive`, `authorize`, approval — только человек.

## Первые шаги нового агента

1. `git status --short --branch`.
2. Прочитай этот файл и `docs/decision-log.md`.
3. `mathc doctor`.
4. `mathc map` и `mathc next`.
5. Запусти гейты из раздела «Команды».
6. Работай в ветке; прямые коммиты в `main` не нужны без указания владельца.

## Приоритет следующего среза

Целевой порядок — фазы ADR 0005 (`docs/plan.md`):

1. Ф1 — формализация по дизайну ADR 0006: provenance, TTL-проекции,
   honest budget bound, `used_tokens` как вывод, SQLite DDL; перед стартом —
   Анализ-3 (живой прогон UI) и Анализ-4 (симуляция планировщика).
2. Ф2 — Attention Broker: окна внимания и пакетные вопросы.
3. Ф3 — калибровка: forecasts, forecast error, hunger P0/P1.
4. Ф4 — SQLite solo-store, миграция, retention.
5. Ф5 — auth-зрелость: 401 ≠ 502, scopes, конфиг с сервера.
6. Ф6 — второй TaskSource (только после калибровки).
7. Ф7 — guarded execution (отдельное решение владельца).
