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

export async function apiGet<T>(path: `/${string}`, options?: { signal?: AbortSignal }): Promise<ApiResponse<T>> {
  let response: Response
  try {
    response = await fetch(`/api/v1${path}`, {
      headers: { Accept: "application/json, application/problem+json" },
      signal: options?.signal,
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
