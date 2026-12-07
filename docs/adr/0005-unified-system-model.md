# ADR 0004 — Единая модель системы и целевая схема данных

- Дата: 2026-12-07
- Статус: принято владельцем по запросу этой сессии
- Решение: D-SOVA-011
- Заменяет: целевые рамки docs/plan.md (исторический MVP-план сохранён как срез 0)

## Контекст

Критико-диалектический анализ 2026-12-07 показал разрыв между заявленным и
построенным: система называется единой моделью трёх ритмов, но фактически
состоит из трёх несвязанных хранилищ (live-снимок Doska, глобальный JSON-ledger,
append-only JSONL-история) и одноразового планировщика без состояния. Внимание
человека не смоделировано вовсе; калибровка прогнозов разомкнута; аутентификация
не различает «токен невалиден» и «Doska недоступен».

## Диалектический переход (снятие)

- **Тезис:** одна коробка — задачи, токены и внимание в единой модели.
- **Антитезис:** истина о задачах принадлежит внешним трекерам; Sova не имеет
  права накапливать состояние и становиться вторым трекером.
- **Синтез:** Sova — **модель-наблюдатель с памятью наблюдений, но без владения
  истиной**. Противоречие снимается различением двух классов записей:

  1. **Истина задачи** — статус, приёмка, исполнитель. Всегда внешняя. Sova
     хранит только проекцию с `observed_at` и не претендует на каноничность.
  2. **Факт наблюдения и решения** — расход токенов, прогон планировщика,
     доставленный вопрос, человеческое решение о политике. Всегда локальный,
     append-only, с происхождением записи.

  Sova отвечает на вопрос «что делать сейчас», но не на вопрос «что сделано».
  Ответ на второй — всегда ссылка наружу. Такая память не превращает сову во
  второй трекер, потому что каждая её запись либо наблюдение (привязано к
  моменту), либо решение (привязано к прогону), но никогда — канонический
  статус задачи.

## Целевая модель

### Пять слоёв

1. **Identity** — кто действует: человек или агент.
2. **Projections** — снимки внешней истины с TTL и источником.
3. **Facts** — неизменяемые наблюдения: расход, прогон плана, доставка вопроса.
4. **State** — версия и выводы: политика, окна, оценки, калибровка.
5. **Decisions** — рекомендации и прогнозы с обязательным исходом.

### Сущности и схема данных

| Сущность | Ключ | Поля | Класс |
|---|---|---|---|
| Principal | `id` | kind: human/agent, external_ref | identity |
| TaskProjection | `(source, external_id, observed_at)` | ref, title, status, priority, due_at, snapshot_hash | projection |
| TaskEstimate | `(source, external_id)` | token_p50, token_p80, provenance, updated_at | state |
| AttentionWindow | `id` | principal_id, kind: focus/review/questions/off, starts_at, ends_at, origin | state (владелец — человек) |
| ResourceWindow | `id` | provider, kind, starts_at, ends_at, capacity_tokens | state |
| UsageFact | `id` | principal_id, source, external_id, window_id, started_at, ended_at, input_tokens, output_tokens, result | fact (append-only) |
| PolicySet | `version` | author, max_active_tasks, protected_tokens, defaults, decided_at | state (versioned) |
| PlanRun | `id` | created_at, trigger, policy_version, inputs_digest, selected, deferred, reason_codes | fact (append-only) |
| Forecast | `id` | plan_run_id, source, external_id, predicted_p50/p80, predicted_exhausts_at, resolved_at, resolution | decision |
| Question | `id` | raised_by, subject, urgency, blocked_refs, status, delivered_window_id, answered_at | state |
| AgentRun | `id` | capability, budget_claim, plan_run_id, status, checkpoints | future |
| AuditRecord | `id` | principal_id, action, subject, reason, at | fact (append-only) |

Хранилище-цель для solo-профиля: **SQLite** (транзакционность, инварианты,
один писатель). JSON-файлы остаются экспортом/совместимостью на переходный
период. PostgreSQL — профиль team/enterprise, не solo.

### Конституция инвариантов

1. Статус задачи читается только из внешнего трекера; проекция имеет TTL и
   `observed_at`. Изменить статус может только внешний трекер.
2. Каждая числовая величина несёт происхождение: `observation | estimate |
   default`. Немаркированный дефолт запрещён.
3. `PlanRun`, `UsageFact`, `AuditRecord` — append-only: не мутируются и не
   удаляются молча. Retention — явная политика владельца.
4. `used_tokens` окна всегда пересчитывается из `usage_facts`; окно не владеет
   числом, а выводит его.
5. Политику меняет только человек; каждое изменение — `AuditRecord`.
6. Вопрос доставляется только внутри `AttentionWindow`; вне окна — queued.
7. Прогноз без `resolution` — не метрика. Forecast error обязателен.
8. Автозапуск существует только как `AgentRun` с capability; до отдельного
   решения владельца — отсутствует.

### Целевой dataflow

```text
внешние трекеры ──(TTL-проекции)──► Planner ◄── resource windows (usage facts)
                                        ▲  ▲            policy (versioned)
                             attention windows ┘  └─ estimates (provenance)
Planner ──► PlanRun ─┬─► Веб-UI (объяснение)
                     ├─► Questions (пакет в окна внимания)
                     └─► Forecasts ──► resolution по usage facts ──► калибровка оценок
```

## План перехода

- **Ф0 (готово):** advisory MVP, ledger, append-only история, наблюдаемость,
  auth-каркас, WIP-лимит, ISO-даты.
- **Ф1 Формализация:** provenance оценок; проекции с TTL и snapshot_hash;
  инварианты 1–4 в тестах; SQLite-схема миграции.
- **Ф2 Внимание:** `attention_windows`, `questions`, пакетирование; Planner
  учитывает окна человека. Первый реальный «третий ритм».
- **Ф3 Калибровка:** `forecasts` + resolution, forecast error, hunger P0/P1;
  калиброванные оценки заменяют константные дефолты.
- **Ф4 Хранилище:** SQLite canonical solo-store, миграция из JSON, экспорт,
  retention plan-history.
- **Ф5 Auth-зрелость:** кэш валидации токена; 401 ≠ 502; scopes read /
  policy-write; публичная конфигурация с сервера.
- **Ф6 Второй TaskSource:** Jira/Linear через общий контракт — только после
  калибровки.
- **Ф7 Guarded execution:** `AgentRun`, capability, checkpoint/cancel —
  отдельное решение владельца.

## Последствия

Позитив: противоречие «коробка vs слой» снято различением истины и наблюдения;
модель становится проверяемой (инварианты в тестах); петля прогноз→факт
замыкается; внимание получает сущность.

Негатив: сущностей больше, чем в MVP; переход на SQLite — отдельная работа;
каждое новое ADR удлиняет цикл mathc review.

## Отклонённые альтернативы

- Остаться на JSON-файлах — нет транзакционности и инвариантов.
- Сразу PostgreSQL — преждевременно для solo-профиля.
- ML-модель «ритмов человека» — нет наблюдаемых данных; это путь к
  псевдо-биоритмам, от которых мы явно отказались.
- Полностью stateless Sova — теряет калибровку и историю наблюдений, то есть
  лишает систему обучаемости.
