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
- `backend/sova_api` — HTTP-адаптер `/api/v1/plan`.
- `backend/sova_cli` — минимальный CLI `sova serve` и `sova version`.
- `frontend/packages/core` — TypeScript-типы, клиент и форматирование.
- `frontend/apps/web` — минимальный vanilla-фронтенд.

## Запуск

```sh
nix develop -c dune build --root backend
nix develop -c dune runtest --root backend
npm --prefix frontend install
npm --prefix frontend run typecheck
npm --prefix frontend run test
nix develop -c dune exec --root backend ./sova_cli/sova.exe -- serve --port 8610
```

## Документы

- `docs/adr/0001-sova-planner.md` — архитектурное решение.
- `AGENTS.md` — правила разработки.
- `frontend/PRACTICES.md` — стандарт фронтенда.
