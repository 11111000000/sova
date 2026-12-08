# Sova

**Sova** — модульная коробка планирования AI-работы. Она смотрит за задачами, токенными бюджетами, агентными рантаймами и окнами внимания человека.

Название выбрано владельцем: **Sova**. Планировочный bounded context — **Sova Planner**.

## Почему Sova

Сова — наблюдатель: она видит состояние работы, но не превращается во второй трекер. Sova отвечает на вопрос:

> Что делать сейчас, каким агентом, с каким бюджетом и когда нужен человек?

## Стек

- **Бэкенд:** OCaml 5 + Dune. Домен планирования не знает про HTTP и БД.
- **Фронтенд:** TypeScript-ядро `@sova/core` и минимальный vanilla-фронтенд.
- **Практики:** те же границы и требования к доказательствам, что в Doska, плюс отдельный стандарт фронтенда `frontend/PRACTICES.md`.

## Принципы

- Источник правды о задачах — внешний трекер. Сначала Doska, затем Jira, Linear и GitHub Projects.
- План — версионируемая проекция с объяснением решения.
- Токены — ресурс с окнами и неопределённостью, а не фиктивно точное число.
- Человеческое внимание — тоже ресурс.
- Сначала advisory, потом guarded execution.
- Политики принадлежат человеку. Агент может предложить, но не переписать их.

## Первый срез

- `backend/sova_domain` — OCaml-домен: проекция задачи, приоритет, advisory-план.
- `backend/sova_ledger` — Resource Ledger: окна, usage events и policy.
- `backend/sova_doska` — TaskSource Doska.
- `backend/sova_api` — HTTP-адаптер `/api/v1/plan`, `/api/v1/doska/*` и `/api/v1/resources/*`.
- `backend/sova_cli` — CLI `sova serve` и `sova version`.
- `frontend/packages/core` — TypeScript-типы, клиент и форматирование.
- `frontend/apps/web` — advisory-UI: живой план Doska и окна ресурсов.

## Запуск

```sh
nix develop -c dune build --root backend
nix develop -c dune runtest --root backend
npm --prefix frontend install
npm --prefix frontend run typecheck
npm --prefix frontend run test
npm --prefix frontend run build
nix develop -c dune exec --root backend ./sova_cli/sova.exe -- serve --port 8610
sh scripts/check_web_wiring.sh
```

`sova serve` раздаёт и API, и веб-UI в одном origin: после сборки фронтенда
откройте `http://127.0.0.1:8610`. Каталог UI переопределяется переменной
`SOVA_WEB_ROOT`; без найденного UI сервер работает как чистый API.

### Resource Ledger

Состояние по умолчанию:

```sh
~/.local/state/sova/resource-ledger.json
```

Переопределение:

```sh
SOVA_LEDGER_PATH=/path/to/resource-ledger.json sova serve
```

Ledger — схема v2: `used_tokens` выводится из usage facts, окно числом не
владеет. Файлы v1 мигрируются автоматически при загрузке; файл новее
поддерживаемой версии — явная ошибка. Перед каждой перезаписью копия
уходит в `backups/` рядом с ledger (хранятся последние 10).

Основные endpoints:

- `GET /api/v1/system/diagnostics` — здоровье системы (без auth)
- `GET /api/v1/resources/ledger`
- `GET /api/v1/resources/usage-report` — burn rate, прогноз, свежие события
- `GET /api/v1/plans?limit=N` — история advisory-планов
- `POST /api/v1/resources/windows`
- `POST /api/v1/resources/usage`
- `POST /api/v1/resources/policy`
- `GET /api/v1/doska/tasks`
- `GET /api/v1/doska/plan`

Doska-конфигурация сервера — только `DOSKA_URL`. Данные Sova получает
от пользовательского bearer-токена: вход через Mattermost выполняет Doska,
после чего токен возвращается во Sova в URL-фрагменте и передается в
`Authorization`.

## Документы

- `docs/handoff.md` — входная точка для нового агента.
- `docs/philosophy.md` — принципы и философия продукта.
- `docs/architecture.md` — текущая архитектура и контракты.
- `docs/decision-log.md` — решения владельца и rejected alternatives.
- `docs/open-questions.md` — открытые вопросы.
- `docs/adr/0001-sova-planner.md` — базовое ADR.
- `docs/adr/0002-math-coding.md` — включение math-coding.
- `AGENTS.md` — правила разработки и math-coding.
- `frontend/PRACTICES.md` — стандарт фронтенда.

## Прод (sova.sibres.tech)

Sova развёрнута на https://sova.sibres.tech — вход через Mattermost
(токен выпускает Doska). Деплой: `~/Projects/AngaraConfig/bin/rebuild-sova.sh`
— собирает пакет из main, обновляет symlink и статику, рестартует
sova.service. Single-tenant по estate-доверию (ADR 0007); диагностика —
за auth, публично только /healthz.
