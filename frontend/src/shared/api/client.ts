export type ApiProblem = {
  status: number
  code: string
  detail: string
  requestId?: string
  errors?: Record<string, string>
}

export type ApiResponse<T> = { data: T; requestId: string }

export type PageResponse<T> = {
  items: T[]
  page: number
  size: number
  totalItems: number
  totalPages: number
}

export class ApiError extends Error {
  readonly problem: ApiProblem

  constructor(problem: ApiProblem) {
    super(problem.detail)
    this.name = "ApiError"
    this.problem = problem
  }
}

async function request(path: `/${string}`, options: RequestInit) {
  let response: Response
  try {
    response = await fetch(`/api/v1${path}`, {
      ...options,
      headers: { Accept: "application/json, application/problem+json", ...options.headers },
      cache: "no-store",
      redirect: "error",
    })
  } catch (error) {
    if (options?.signal?.aborted) throw error
    throw new ApiError({ status: 0, code: "NETWORK_ERROR", detail: "Không thể kết nối máy chủ WareMap." })
  }

  const body: unknown = await response.json().catch((error: unknown) => {
    if (options?.signal?.aborted) throw error
    return null
  })
  if (!response.ok) {
    const problem = body as Partial<ApiProblem> | null
    throw new ApiError({
      status: response.status,
      code: problem?.code ?? "REQUEST_FAILED",
      detail: problem?.detail ?? "Không thể tải dữ liệu từ máy chủ.",
      requestId: problem?.requestId ?? response.headers.get("X-Request-Id") ?? undefined,
      errors: problem?.errors,
    })
  }
  return { response, body }
}

export async function apiGet<T>(path: `/${string}`, options?: { signal?: AbortSignal }): Promise<ApiResponse<T>> {
  const { response, body } = await request(path, { signal: options?.signal })
  return readEnvelope<T>(response, body)
}

function readEnvelope<T>(response: Response, body: unknown): ApiResponse<T> {
  if (!body || typeof body !== "object" || !("data" in body)
    || !("requestId" in body) || typeof body.requestId !== "string") {
    throw new ApiError({
      status: response.status,
      code: "BAD_RESPONSE",
      detail: "Máy chủ trả dữ liệu sai định dạng.",
      requestId: response.headers.get("X-Request-Id") ?? undefined,
    })
  }
  return body as ApiResponse<T>
}

async function write(path: `/${string}`, method: "POST" | "PUT" | "DELETE", payload?: unknown) {
  const { data: token } = await apiGet<string>("/auth/csrf")
  const form = payload instanceof URLSearchParams
  return request(path, {
    method,
    headers: {
      "X-CSRF-TOKEN": token,
      ...(!form && payload !== undefined ? { "Content-Type": "application/json" } : {}),
    },
    body: form ? payload : JSON.stringify(payload),
  })
}

export async function apiPost<T>(path: `/${string}`, payload: unknown) {
  const { response, body } = await write(path, "POST", payload)
  return readEnvelope<T>(response, body)
}

export async function apiNoContent(path: `/${string}`, method: "POST" | "PUT" | "DELETE", payload?: unknown) {
  const { response } = await write(path, method, payload)
  if (response.status !== 204) {
    throw new ApiError({ status: response.status, code: "BAD_RESPONSE", detail: "Máy chủ chưa xác nhận yêu cầu." })
  }
}

export function apiPostForm(path: "/auth/login" | "/auth/logout", fields?: Record<string, string>) {
  return apiNoContent(path, "POST", new URLSearchParams(fields))
}
