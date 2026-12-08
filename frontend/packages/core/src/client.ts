import type {
  DoskaTask,
  DoskaTasksResponse,
  PlanAcceptance,
  PlanAcceptancesList,
  PlanHistoryList,
  PlanVersion,
  ResourceLedger,
  ResourcePolicy,
  ResourceWindow,
  SovaConfig,
  SystemDiagnostics,
  UsageReport,
} from "./types.js";

export type Result<T> = { ok: true; value: T } | { ok: false; error: string; status?: number };

export interface SovaClientOptions {
  baseUrl: string;
  /** Токен Doska, выпущенный после входа через Mattermost. */
  token?: string;
  fetchImpl?: typeof fetch;
}

export class SovaClient {
  private readonly baseUrl: string;
  private readonly token: string;
  private readonly fetchImpl: typeof fetch;

  constructor(options: SovaClientOptions) {
    this.baseUrl = options.baseUrl.replace(/\/$/, "");
    this.token = options.token ?? "";
    // Глобальный fetch обязан вызываться с Window-контекстом: вызов через
    // поле класса теряет this и падает «Illegal invocation» в браузере.
    this.fetchImpl = options.fetchImpl ?? ((...args: Parameters<typeof fetch>) => fetch(...args));
  }

  async version(): Promise<Result<Record<string, unknown>>> {
    return this.requestJson("/api/v1/version");
  }

  async config(): Promise<Result<SovaConfig>> {
    return this.requestJson("/api/v1/config");
  }

  async acceptPlan(planId: string): Promise<Result<PlanAcceptance>> {
    return this.requestJson("/api/v1/plans/accept", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ plan_id: planId }),
    });
  }

  async acceptances(limit = 50): Promise<Result<PlanAcceptancesList>> {
    return this.requestJson(`/api/v1/plans/acceptances?limit=${limit}`);
  }

  async plan(input: unknown): Promise<Result<PlanVersion>> {
    return this.requestJson<PlanVersion>("/api/v1/plan", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(input),
    });
  }

  async doskaTasks(): Promise<Result<DoskaTasksResponse>> {
    return this.requestJson("/api/v1/doska/tasks");
  }

  async usageReport(): Promise<Result<UsageReport>> {
    return this.requestJson("/api/v1/resources/usage-report");
  }

  async plans(limit = 50): Promise<Result<PlanHistoryList>> {
    return this.requestJson(`/api/v1/plans?limit=${limit}`);
  }

  async diagnostics(): Promise<Result<SystemDiagnostics>> {
    return this.requestJson("/api/v1/system/diagnostics");
  }

  async doskaPlan(): Promise<Result<PlanVersion>> {
    return this.requestJson("/api/v1/doska/plan");
  }

  async ledger(): Promise<Result<ResourceLedger>> {
    return this.requestJson("/api/v1/resources/ledger");
  }

  async addWindow(window: Omit<ResourceWindow, "remaining_tokens" | "used_tokens">): Promise<Result<ResourceWindow>> {
    return this.requestJson<ResourceWindow>("/api/v1/resources/windows", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(window),
    });
  }

  async setPolicy(policy: ResourcePolicy): Promise<Result<ResourcePolicy>> {
    return this.requestJson<ResourcePolicy>("/api/v1/resources/policy", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(policy),
    });
  }

  private async requestJson<T>(
    path: string,
    init?: RequestInit,
  ): Promise<Result<T>> {
    const headers = new Headers(init?.headers);
    if (this.token) headers.set("authorization", `Bearer ${this.token}`);
    try {
      const response = await this.fetchImpl(`${this.baseUrl}${path}`, { ...init, headers });
      const body: unknown = await response.json();
      if (!response.ok) {
        const message =
          typeof body === "object" && body !== null && "error" in body
            ? String((body as { error: unknown }).error)
            : `HTTP ${response.status}`;
        return { ok: false, error: message, status: response.status };
      }
      return { ok: true, value: body as T };
    } catch (error) {
      return { ok: false, error: String(error) };
    }
  }
}
