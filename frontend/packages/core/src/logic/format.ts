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

export function formatTokens(value: number): string {
  return new Intl.NumberFormat("ru-RU", { maximumFractionDigits: 0 }).format(value);
}

/** Часы в человекочитаемую длину: 1.5 → «1,5 ч», 0.4 → «24 мин». */
export function formatHours(hours: number): string {
  if (!Number.isFinite(hours) || hours < 0) return "—";
  if (hours >= 1) {
    const rounded = Math.round(hours * 10) / 10;
    return `${new Intl.NumberFormat("ru-RU", { maximumFractionDigits: 1 }).format(rounded)} ч`;
  }
  const minutes = Math.max(1, Math.round(hours * 60));
  return `${minutes} мин`;
}

/** Прогноз «когда кончится окно»: null — данных нет, не выдумываем. */
export function formatExhaustsAt(exhaustsAt: number | null): string {
  if (exhaustsAt === null) return "данных нет";
  const hoursLeft = (exhaustsAt - Date.now() / 1000) / 3600;
  if (hoursLeft <= 0) return "исчерпано";
  return `через ${formatHours(hoursLeft)}`;
}
