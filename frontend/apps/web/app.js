const form = document.querySelector("#plan-form");
const input = document.querySelector("#input");
const errorBox = document.querySelector("#error");
const planBox = document.querySelector("#plan");

function show(message) {
  errorBox.textContent = message;
  errorBox.hidden = !message;
}

function line(parent, main, secondary) {
  const item = document.createElement("li");
  const title = document.createElement("strong");
  title.textContent = main;
  const meta = document.createElement("div");
  meta.className = "muted";
  meta.textContent = secondary;
  item.append(title, meta);
  parent.append(item);
}

function render(plan) {
  document.querySelector("#explanation").textContent = plan.explanation;
  const selected = document.querySelector("#selected");
  const deferred = document.querySelector("#deferred");
  selected.replaceChildren();
  deferred.replaceChildren();
  for (const task of plan.selected_tasks) {
    line(selected, `${task.ref} — ${task.title}`, `P ${task.priority}, p80 ${task.token_p80}`);
  }
  for (const item of plan.deferred_tasks) {
    line(deferred, `${item.task.ref} — ${item.task.title}`, item.reason);
  }
  planBox.hidden = false;
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  show("");
  try {
    const input_plan = JSON.parse(input.value);
    const response = await fetch("/api/v1/plan", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(input_plan),
    });
    const body = await response.json();
    if (!response.ok) {
      show(body.error ?? `HTTP ${response.status}`);
      return;
    }
    render(body);
  } catch (error) {
    show(String(error));
  }
});
