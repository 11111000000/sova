import {
  SovaClient,
  formatEpochSeconds,
  formatExhaustsAt,
  formatHours,
  formatReasons,
  formatTokens,
  reasonLabel,
} from "./vendor/index.js";

const TOKEN_KEY = "sova_doska_token";
// Origin источника входа приходит с сервера (/api/v1/config). До ответа —
// локальное умолчание для разработки; зашивать прод-домен в код больше не нужно.
let loginOrigin =
  window.location.hostname === "localhost" || window.location.hostname === "127.0.0.1"
    ? "http://127.0.0.1:8500"
    : "https://doska.sibres.tech";

// Наблюдение — цикл: загрузка → рендер → пауза. После трёх неудач подряд
// замедляемся (backoff), успех возвращает базовый интервал; скрытая вкладка
// не тратит ни токены, ни окна внимания.
const ROUTES = ["now", "resources", "tasks", "system"];
const REFRESH_BASE_MS = 30000;
const REFRESH_MAX_MS = 120000;

let client = new SovaClient({ baseUrl: window.location.origin, token: storedToken() });
let refreshTimer = null;
let consecutiveFailures = 0;
let activeRoute = "now";

const elements = {
  auth: document.querySelector("#auth"),
  authStatus: document.querySelector("#auth-status"),
  login: document.querySelector("#login"),
  nav: document.querySelector("#main-nav"),
  refresh: document.querySelector("#refresh"),
  planStatus: document.querySelector("#plan-status"),
  planError: document.querySelector("#plan-error"),
  accept: document.querySelector("#accept"),
  planAccepted: document.querySelector("#plan-accepted"),
  planDegraded: document.querySelector("#plan-degraded"),
  plan: document.querySelector("#plan"),
  explanation: document.querySelector("#explanation"),
  selectedCount: document.querySelector("#selected-count"),
  deferredCount: document.querySelector("#deferred-count"),
  selected: document.querySelector("#selected"),
  deferred: document.querySelector("#deferred"),
  historyNote: document.querySelector("#history-note"),
  historyList: document.querySelector("#history-list"),
  historyDiff: document.querySelector("#history-diff"),
  resourcesStatus: document.querySelector("#resources-status"),
  resourcesError: document.querySelector("#resources-error"),
  timeline: document.querySelector("#timeline"),
  usageBody: document.querySelector("#usage-body"),
  windowForm: document.querySelector("#window-form"),
  provider: document.querySelector("#provider"),
  kind: document.querySelector("#kind"),
  starts: document.querySelector("#starts"),
  ends: document.querySelector("#ends"),
  capacity: document.querySelector("#capacity"),
  tasksStatus: document.querySelector("#tasks-status"),
  tasksError: document.querySelector("#tasks-error"),
  tasksTruncated: document.querySelector("#tasks-truncated"),
  statusCounters: document.querySelector("#status-counters"),
  taskGroups: document.querySelector("#task-groups"),
  systemStatus: document.querySelector("#system-status"),
  systemError: document.querySelector("#system-error"),
  diagnostics: document.querySelector("#diagnostics"),
};

/* Скелетоны: список ждёт данных visibly, а не текстом в строке статуса. */
function skeletons(parent, count = 3, height = 44) {
  parent.replaceChildren();
  for (let index = 0; index < count; index += 1) {
    const box = document.createElement("div");
    box.className = "skeleton";
    box.style.height = `${height}px`;
    parent.append(box);
  }
}

const statusLabels = {
  backlog: "бэклог",
  todo: "к работе",
  in_progress: "в работе",
  blocked: "заблокировано",
  needs_input: "ждёт ответа",
  in_review: "на проверке",
  done: "готово",
  cancelled: "отменено",
};

const kindLabels = {
  five_hour: "5 часов",
  weekly: "неделя",
  manual: "ручное",
};

function storedToken() {
  return localStorage.getItem(TOKEN_KEY) ?? "";
}

function setToken(value) {
  if (value) localStorage.setItem(TOKEN_KEY, value);
  else localStorage.removeItem(TOKEN_KEY);
  client = new SovaClient({ baseUrl: window.location.origin, token: value });
}

function tokenFromFragment() {
  const match = /^#token=(.+)$/.exec(window.location.hash ?? "");
  return match === null ? "" : decodeURIComponent(match[1]);
}

function clearTokenFragment() {
  if (tokenFromFragment() === "") return;
  history.replaceState(null, "", window.location.pathname + window.location.search);
}

function showAuth(message = "") {
  elements.auth.hidden = false;
  elements.authStatus.textContent = message || "Sova использует учётку Doska. Вход выполняет Mattermost.";
  document.querySelectorAll("[data-app]").forEach((element) => { element.hidden = true; });
}

function showApp() {
  elements.auth.hidden = true;
  document.querySelectorAll("[data-app]").forEach((element) => { element.hidden = false; });
}

function logout(message = "") {
  setToken("");
  showAuth(message === "" ? "Вход завершён." : message);
}

function setStatus(section, message) {
  const node = document.querySelector(`#${section}-status`);
  if (node !== null) node.textContent = message;
}

function showError(section, message) {
  const node = document.querySelector(`#${section}-error`);
  if (node !== null) {
    node.textContent = message;
    node.hidden = !message;
  }
}

function unwrap(section, result) {
  if (!result.ok) {
    if (result.status === 401) logout("Токен Doska не принят. Войдите через Mattermost заново.");
    throw new Error(result.error);
  }
  return result.value;
}

function item(parent, primary, secondary, tertiary) {
  const li = document.createElement("li");
  const title = document.createElement("strong");
  title.textContent = primary;
  const meta = document.createElement("div");
  meta.className = "muted";
  meta.textContent = secondary;
  li.append(title, meta);
  if (tertiary !== undefined && tertiary !== "") {
    const note = document.createElement("div");
    note.className = "muted";
    note.textContent = tertiary;
    li.append(note);
  }
  parent.append(li);
}

function badge(parent, text, tone) {
  const span = document.createElement("span");
  span.className = `badge ${tone}`;
  span.textContent = text;
  parent.append(span);
}

/* ---------- Сейчас: план и история ---------- */

function renderPlan(plan) {
  currentPlanId = plan.id;
  elements.accept.hidden = false;
  elements.planAccepted.hidden = true;
  const degradedNote =
    plan.degraded.includes("tasks_truncated")
      ? "Doska отдала не все задачи: план построен по неполной картине."
      : "";
  elements.planDegraded.textContent = degradedNote;
  elements.planDegraded.hidden = degradedNote === "";
  elements.explanation.textContent = plan.explanation;
  elements.selectedCount.textContent = String(plan.selected_tasks.length);
  elements.deferredCount.textContent = String(plan.deferred_tasks.length);
  elements.selected.replaceChildren();
  elements.deferred.replaceChildren();
  const hoursBound =
    plan.agent_hours_bound === null ? "" : ` · часы агента ≤ ${formatHours(plan.agent_hours_bound)}`;
  const boundNote = `Бюджет плана — верхняя граница: токены ≤ ${formatTokens(plan.tokens_bound)}${hoursBound} (Σ p80, не p80 суммы)`;
  for (const task of plan.selected_tasks) {
    const reasons = formatReasons(task.reason_codes);
    const due = task.due_at === null ? "" : ` · до ${formatEpochSeconds(task.due_at)}`;
    const hours = task.agent_hours_p80 === null ? "" : ` · часы ≤ ${formatHours(task.agent_hours_p80)}`;
    item(
      elements.selected,
      `${task.ref} — ${task.title}`,
      `${task.priority.toUpperCase()} · p80 ${formatTokens(task.token_p80)}${hours}${due} · ${reasons}`,
      boundNote,
    );
  }
  for (const deferred of plan.deferred_tasks) {
    item(elements.deferred, `${deferred.task.ref} — ${deferred.task.title}`, reasonLabel(deferred.reason));
  }
  elements.plan.hidden = false;
}

function selectedRefs(plan) {
  return new Set(plan.selected_tasks.map((task) => task.ref));
}

function renderHistory(history) {
  elements.historyList.replaceChildren();
  elements.historyDiff.replaceChildren();
  const notes = [];
  if (history.truncated) notes.push(`показаны последние ${history.count} из ${history.total}`);
  if (history.skipped > 0) notes.push(`пропущено повреждённых строк: ${history.skipped}`);
  elements.historyNote.textContent = notes.join(" · ");
  elements.historyNote.hidden = notes.length === 0;

  if (history.items.length === 0) {
    item(elements.historyList, "История пуста", "Постройте план — версия сохранится автоматически.");
    elements.historyDiff.hidden = true;
    return;
  }
  for (const plan of history.items) {
    item(
      elements.historyList,
      `План ${plan.id}`,
      `${formatEpochSeconds(plan.created_at)} · выбрано ${plan.selected_tasks.length} · отложено ${plan.deferred_tasks.length}`,
    );
  }
  if (history.items.length >= 2) {
    const [latest, previous] = history.items;
    const latestRefs = selectedRefs(latest);
    const previousRefs = selectedRefs(previous);
    const added = [...latestRefs].filter((ref) => !previousRefs.has(ref));
    const removed = [...previousRefs].filter((ref) => !latestRefs.has(ref));
    const parts = [];
    if (added.length > 0) parts.push(`появились: ${added.join(", ")}`);
    if (removed.length > 0) parts.push(`исчезли: ${removed.join(", ")}`);
    elements.historyDiff.textContent =
      parts.length === 0 ? "Две последние версии совпадают по составу." : parts.join(" · ");
    elements.historyDiff.hidden = false;
  } else {
    elements.historyDiff.hidden = true;
  }
}

let currentPlanId = null;

function renderAcceptance(acceptances) {
  const record = acceptances.items.find((item) => item.plan_id === currentPlanId);
  if (record) {
    elements.accept.hidden = true;
    elements.planAccepted.hidden = false;
    elements.planAccepted.textContent = `Принято: ${formatEpochSeconds(record.accepted_at)}`;
  } else {
    elements.accept.hidden = currentPlanId === null;
    elements.planAccepted.hidden = true;
  }
  if (acceptances.total > 0) {
    elements.historyNote.hidden = false;
    const base = elements.historyNote.textContent;
    const acceptanceNote = `принято планов: ${acceptances.total}`;
    elements.historyNote.textContent = base === "" ? acceptanceNote : `${base} · ${acceptanceNote}`;
  }
}

async function loadNow() {
  setStatus("now", "Sova читает Doska и строит план...");
  showError("now", "");
  skeletons(elements.historyList, 2, 40);
  try {
    const plan = unwrap("now", await client.doskaPlan());
    renderPlan(plan);
    const blockedByWindows =
      plan.selected_tasks.length === 0 &&
      plan.deferred_tasks.every((deferred) => deferred.reason === "no_resource_window");
    setStatus("now", blockedByWindows ? "План пуст: добавьте токенное окно во вкладке «Ресурсы»." : `План ${plan.id} построен.`);
    const history = unwrap("now", await client.plans(20));
    renderHistory(history);
    const acceptances = unwrap("now", await client.acceptances(50));
    renderAcceptance(acceptances);
  } catch (error) {
    currentPlanId = null;
    setStatus("now", "Не удалось построить план.");
    showError("now", String(error));
    throw error;
  }
}

/* ---------- Ресурсы: окна и расход ---------- */

function renderUsageReport(report) {
  elements.timeline.replaceChildren();
  elements.usageBody.replaceChildren();
  if (report.windows.length === 0) {
    item(elements.timeline, "Окон нет", "Добавьте 5-часовое или недельное окно ниже.");
    return;
  }
  for (const window of report.windows) {
    const row = document.createElement("div");
    row.className = "timeline-row";
    const label = document.createElement("div");
    label.className = "timeline-label";
    const title = document.createElement("strong");
    title.textContent = `${window.provider} · ${kindLabels[window.kind] ?? window.kind}`;
    const meta = document.createElement("div");
    meta.className = "muted";
    const burn =
      window.burn_tokens_per_hour === null ? "расхода нет" : `${formatTokens(window.burn_tokens_per_hour)} токенов/ч`;
    meta.textContent = `${formatEpochSeconds(window.starts_at)} — ${formatEpochSeconds(window.ends_at)} · ${burn}`;
    label.append(title, meta);
    const track = document.createElement("div");
    track.className = "timeline-track";
    const fill = document.createElement("div");
    fill.className = "timeline-fill";
    const share = window.capacity_tokens > 0 ? (window.used_tokens / window.capacity_tokens) * 100 : 0;
    fill.style.width = `${Math.min(100, Math.max(0, share))}%`;
    if (share >= 80) fill.classList.add("warn");
    track.append(fill);
    const summary = document.createElement("div");
    summary.className = "muted";
    summary.textContent =
      `использовано ${formatTokens(window.used_tokens)} из ${formatTokens(window.capacity_tokens)}` +
      ` · исчерпание: ${formatExhaustsAt(window.exhausts_at)}`;
    row.append(label, track, summary);
    elements.timeline.append(row);
  }
  for (const event of report.recent_events) {
  const tr = document.createElement("tr");
  const cells = [
    formatEpochSeconds(event.started_at),
    `${event.source}/${event.external_id}`,
    event.provider,
    `${formatTokens(event.total_tokens)} (вход ${formatTokens(event.input_tokens)} + выход ${formatTokens(event.output_tokens)})`,
  ];
  const labels = ["начало", "задача", "провайдер", "токены"];
  cells.forEach((text, index) => {
    const td = document.createElement("td");
    td.textContent = text;
    td.dataset.label = labels[index];
    tr.append(td);
  });
    elements.usageBody.append(tr);
  }
}

async function loadResources() {
  setStatus("resources", "Читаю окна и расход...");
  showError("resources", "");
  try {
    const report = unwrap("resources", await client.usageReport());
    renderUsageReport(report);
    setStatus("resources", `Обновлено в ${formatEpochSeconds(report.generated_at)}.`);
  } catch (error) {
    setStatus("resources", "Не удалось загрузить ресурсы.");
    showError("resources", String(error));
    throw error;
  }
}

/* ---------- Задачи: все статусы Doska ---------- */

function renderTasks(tasks) {
  elements.statusCounters.replaceChildren();
  elements.taskGroups.replaceChildren();
  const truncated = tasks.truncated === true;
  elements.tasksTruncated.textContent = truncated
    ? "Doska отдала потолок выборки: показаны не все задачи — статус-счётчики неполные."
    : "";
  elements.tasksTruncated.hidden = !truncated;
  for (const status of Object.keys(statusLabels)) {
    const counter = document.createElement("div");
    const value = document.createElement("span");
    value.textContent = String(tasks.counts[status] ?? 0);
    if ((tasks.counts[status] ?? 0) === 0) value.classList.add("muted");
    const small = document.createElement("small");
    small.textContent = statusLabels[status];
    counter.append(value, small);
    elements.statusCounters.append(counter);
  }
  const byStatus = new Map();
  for (const task of tasks.items) {
    if (!byStatus.has(task.status)) byStatus.set(task.status, []);
    byStatus.get(task.status).push(task);
  }
  for (const [status, label] of Object.entries(statusLabels)) {
    const group = byStatus.get(status);
    if (group === undefined || group.length === 0) continue;
    const heading = document.createElement("h3");
    heading.textContent = label;
    const list = document.createElement("ul");
    for (const task of group) {
      const due = task.due_at === null ? "" : ` · до ${formatEpochSeconds(task.due_at)}`;
      item(list, `${task.ref} — ${task.title}`, `${task.priority.toUpperCase()}${due}`);
    }
    elements.taskGroups.append(heading, list);
  }
  if (elements.taskGroups.childElementCount === 0) {
    item(elements.taskGroups, "Задач нет", "Doska вернула пустой список.");
  }
}

async function loadTasks() {
  setStatus("tasks", "Читаю задачи Doska...");
  showError("tasks", "");
  skeletons(elements.taskGroups, 3, 64);
  skeletons(elements.statusCounters, 5, 40);
  try {
    const tasks = unwrap("tasks", await client.doskaTasks());
    renderTasks(tasks);
    setStatus("tasks", `Обновлено в ${formatEpochSeconds(Date.now() / 1000)}.`);
  } catch (error) {
    setStatus("tasks", "Не удалось загрузить задачи.");
    showError("tasks", String(error));
    throw error;
  }
}

/* ---------- Система: диагностика ---------- */

function diagnosticRow(parent, name, value, tone) {
  const term = document.createElement("dt");
  term.textContent = name;
  const detail = document.createElement("dd");
  if (tone !== undefined) {
    badge(detail, tone === "good" ? "ок" : "проблема", tone);
    const text = document.createElement("span");
    text.className = "muted";
    text.textContent = ` ${value}`;
    detail.append(text);
  } else {
    detail.textContent = value;
  }
  parent.append(term, detail);
}

function renderDiagnostics(diagnostics) {
  elements.diagnostics.replaceChildren();
  diagnosticRow(elements.diagnostics, "Сервис", `${diagnostics.service} ${diagnostics.version} · ${diagnostics.mode}`);
  diagnosticRow(
    elements.diagnostics,
    "Аптайм",
    formatHours(diagnostics.uptime_seconds / 3600),
  );
  diagnosticRow(
    elements.diagnostics,
    "Doska",
    `${diagnostics.doska.base_url} · ${diagnostics.doska.detail}`,
    diagnostics.doska.reachable ? "good" : "bad",
  );
  diagnosticRow(
    elements.diagnostics,
    "Ledger",
    diagnostics.ledger.exists
      ? `${diagnostics.ledger.path} · окон ${diagnostics.ledger.windows} · событий ${diagnostics.ledger.usage_events}`
      : `${diagnostics.ledger.path} · файла нет${diagnostics.ledger.error === null ? "" : `: ${diagnostics.ledger.error}`}`,
    diagnostics.ledger.exists ? "good" : "bad",
  );
}

async function loadSystem() {
  setStatus("system", "Собираю диагностику...");
  showError("system", "");
  try {
    const diagnostics = unwrap("system", await client.diagnostics());
    renderDiagnostics(diagnostics);
    setStatus("system", `Обновлено в ${formatEpochSeconds(diagnostics.now)}.`);
  } catch (error) {
    setStatus("system", "Не удалось собрать диагностику.");
    showError("system", String(error));
    throw error;
  }
}

/* ---------- Маршруты и живой цикл ---------- */

const loaders = {
  now: loadNow,
  resources: loadResources,
  tasks: loadTasks,
  system: loadSystem,
};

function routeFromHash() {
  const route = (window.location.hash ?? "").replace(/^#/, "");
  return ROUTES.includes(route) ? route : "now";
}

function showRoute(route) {
  activeRoute = route;
  for (const link of elements.nav.querySelectorAll("[data-route]")) {
    if (link.dataset.route === route) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  }
  document.querySelectorAll("[data-route]").forEach((section) => {
    if (section.matches("section")) section.hidden = section.dataset.route !== route;
  });
  void refreshTick();
}

function scheduleRefresh() {
  if (refreshTimer !== null) clearTimeout(refreshTimer);
  const delay = consecutiveFailures >= 3 ? REFRESH_MAX_MS : REFRESH_BASE_MS;
  refreshTimer = setTimeout(() => {
    void refreshTick();
  }, delay);
}

async function refreshTick() {
  if (document.hidden) {
    scheduleRefresh();
    return;
  }
  try {
    await loaders[activeRoute]();
    consecutiveFailures = 0;
  } catch {
    consecutiveFailures += 1;
  }
  scheduleRefresh();
}

document.addEventListener("visibilitychange", () => {
  if (!document.hidden) {
    if (refreshTimer !== null) clearTimeout(refreshTimer);
    void refreshTick();
  }
});

window.addEventListener("hashchange", () => showRoute(routeFromHash()));

/* ---------- События ---------- */

elements.accept.addEventListener("click", async () => {
  if (currentPlanId === null) return;
  elements.accept.disabled = true;
  try {
    const record = unwrap("now", await client.acceptPlan(currentPlanId));
    elements.accept.hidden = true;
    elements.planAccepted.hidden = false;
    elements.planAccepted.textContent = `Принято: ${formatEpochSeconds(record.accepted_at)}`;
    setStatus("now", "Работа по плану зафиксирована — это факт, а не мнение.");
  } catch (error) {
    showError("now", String(error));
  } finally {
    elements.accept.disabled = false;
  }
});

elements.refresh.addEventListener("click", () => {
  if (refreshTimer !== null) clearTimeout(refreshTimer);
  void refreshTick();
});

elements.nav.addEventListener("click", () => {
  // Переход по hash обрабатывает hashchange; клик не отменяем.
});

elements.windowForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  setStatus("resources", "Сохраняю окно...");
  showError("resources", "");
  try {
    const window = {
      id: `w_${Date.now()}`,
      provider: elements.provider.value.trim(),
      kind: elements.kind.value,
      starts_at: localTimeToSeconds(elements.starts.value),
      ends_at: localTimeToSeconds(elements.ends.value),
      capacity_tokens: Number(elements.capacity.value),
    };
    unwrap("resources", await client.addWindow(window));
    setStatus("resources", "Окно сохранено.");
    if (refreshTimer !== null) clearTimeout(refreshTimer);
    await refreshTick();
  } catch (error) {
    setStatus("resources", "Окно не сохранено.");
    showError("resources", String(error));
  }
});

elements.login.addEventListener("click", () => {
  const returnTo = encodeURIComponent(window.location.origin);
  window.location.href = `${loginOrigin}/auth/mattermost?return_to=${returnTo}`;
});

function localTimeToSeconds(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) throw new Error("Некорректное время окна");
  return Math.round(date.getTime() / 1000);
}

/* ---------- Запуск ---------- */

void (async () => {
  try {
    const cfg = unwrap(null, await client.config());
    loginOrigin = cfg.doska_origin;
  } catch {
    // Сервер без конфигурации — остаётся локальное умолчание.
  }
})();

if ("serviceWorker" in navigator && window.isSecureContext) {
  navigator.serviceWorker.register("./sw.js").catch(() => {});
}

const incomingToken = tokenFromFragment();
clearTokenFragment();
if (incomingToken !== "") setToken(incomingToken);
if (storedToken() === "") {
  showAuth();
} else {
  showApp();
  showRoute(routeFromHash());
}
/* Прелоадер отпускает экран, как только приложение собралось. CSS-анимация
   страхует случай, когда module не выполнился вовсе. */
const splash = document.getElementById("splash");
if (splash !== null) splash.remove();
