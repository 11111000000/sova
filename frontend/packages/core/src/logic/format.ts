const reasonLabels: Record<string, string> = {
  overdue: "просрочено",
  deadline_within_24h: "срок в сутки",
  deadline_within_week: "срок в неделю",
  no_deadline: "без срока",
  priority_p0: "приоритет P0",
  priority_p1: "приоритет P1",
  no_resource_window: "нет ресурсного окна",
  protected_budget_guard: "защищён резерв P0/P1",
  not_enough_tokens_in_window: "не хватает токенов в окне",
};

export function reasonLabel(code: string): string {
  return reasonLabels[code] ?? code;
}

export function formatReasons(codes: string[]): string {
  return codes.map(reasonLabel).join(" · ");
}

export function formatEpochSeconds(value: number | null): string {
  if (value === null) return "—";
  return new Intl.DateTimeFormat("ru-RU", {
    dateStyle: "short",
    timeStyle: "short",
  }).format(new Date(value * 1000));
}
