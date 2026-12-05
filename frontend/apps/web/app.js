import { SovaClient, formatEpochSeconds, formatReasons, reasonLabel } from "./vendor/index.js";

const client = new SovaClient({ baseUrl: window.location.origin });

const elements = {
  refresh: document.querySelector("#refresh"),
  status: document.querySelector("#status"),
  error: document.querySelector("#error"),
  plan: document.querySelector("#plan"),
  explanation: document.querySelector("#explanation"),
  selectedCount: document.querySelector("#selected-count"),
  deferredCount: document.querySelector("#deferred-count"),
  selected: document.querySelector("#selected"),
  deferred: document.querySelector("#deferred"),
  windowForm: document.querySelector("#window-form"),
  provider: document.querySelector("#provider"),
  kind: document.querySelector("#kind"),
  starts: document.querySelector("#starts"),
  ends: document.querySelector("#ends"),
  capacity: document.querySelector("#capacity"),
  windows: document.querySelector("#windows"),
};

const kindLabels = {
  five_hour: "5 часов",
  weekly: "неделя",
  manual: "ручное",
};

function setStatus(message) {
  elements.status.textContent = message;
}

function showError(message) {
  elements.error.textContent = message;
  elements.error.hidden = !message;
}

function unwrap(result) {
  if (!result.ok) throw new Error(result.error);
  return result.value;
}

function item(parent, primary, secondary) {
  const li = document.createElement("li");
  const title = document.createElement("strong");
  title.textContent = primary;
  const meta = document.createElement("div");
  meta.className = "muted";
  meta.textContent = secondary;
  li.append(title, meta);
  parent.append(li);
}

function renderPlan(plan) {
  elements.explanation.textContent = plan.explanation;
  elements.selectedCount.textContent = String(plan.selected_tasks.length);
  elements.deferredCount.textContent = String(plan.deferred_tasks.length);
  elements.selected.replaceChildren();
  elements.deferred.replaceChildren();
  for (const task of plan.selected_tasks) {
    const reasons = formatReasons(task.reason_codes);
    const due = task.due_at === null ? "" : ` · до ${formatEpochSeconds(task.due_at)}`;
    item(
      elements.selected,
      `${task.ref} — ${task.title}`,
      `${task.priority.toUpperCase()} · p80 ${task.token_p80}${due} · ${reasons}`,
    );
  }
  for (const deferred of plan.deferred_tasks) {
    item(elements.deferred, `${deferred.task.ref} — ${deferred.task.title}`, reasonLabel(deferred.reason));
  }
  elements.plan.hidden = false;
}

function renderLedger(ledger) {
  elements.windows.replaceChildren();
  if (ledger.windows.length === 0) {
    item(elements.windows, "Окон нет", "Добавьте 5-часовое или недельное окно.");
    return;
  }
  for (const window of ledger.windows) {
    const remaining = Number.isFinite(window.remaining_tokens)
      ? window.remaining_tokens
      : window.capacity_tokens - (window.used_tokens ?? 0);
    item(
      elements.windows,
      `${window.provider} · ${kindLabels[window.kind] ?? window.kind}`,
      `остаток ${remaining} из ${window.capacity_tokens}`,
    );
  }
}

async function refreshPlan() {
  showError("");
  setStatus("Sova читает Doska и строит план...");
  try {
    const plan = unwrap(await client.doskaPlan());
    renderPlan(plan);
    const blockedByWindows =
      plan.selected_tasks.length === 0 &&
      plan.deferred_tasks.every((deferred) => deferred.reason === "no_resource_window");
    setStatus(blockedByWindows ? "План пуст: добавьте токенное окно ниже." : `План ${plan.id} построен.`);
  } catch (error) {
    setStatus("Не удалось построить план.");
    showError(String(error));
  }
}

async function refreshLedger() {
  try {
    const ledger = unwrap(await client.ledger());
    renderLedger(ledger);
  } catch (error) {
    showError(String(error));
  }
}

function localTimeToSeconds(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) throw new Error("Некорректное время окна");
  return Math.round(date.getTime() / 1000);
}

elements.refresh.addEventListener("click", () => void refreshPlan());

elements.windowForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  showError("");
  setStatus("Сохраняю окно...");
  try {
    const window = {
      id: `w_${Date.now()}`,
      provider: elements.provider.value.trim(),
      kind: elements.kind.value,
      starts_at: localTimeToSeconds(elements.starts.value),
      ends_at: localTimeToSeconds(elements.ends.value),
      capacity_tokens: Number(elements.capacity.value),
    };
    unwrap(await client.addWindow(window));
    setStatus("Окно сохранено.");
    await refreshLedger();
  } catch (error) {
    setStatus("Окно не сохранено.");
    showError(String(error));
  }
});

setStatus("Подключаюсь к Resource Ledger...");
void refreshLedger();
