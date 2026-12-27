import { useCallback, useEffect, useEffectEvent, useState } from "react"
import { ApiError, apiGet } from "../../shared/api/client"

export type Site = { orgId: string; orgName: string; warehouseId: string; warehouseName: string }
export type Context = { base: `/${string}`; onExpired: () => void }
export type Choice = { id: string; code: string; name: string; baseUom?: string }
export type Options = {
  lots: { id: string; printedLotCode: string; expiryDate: string }[]
  packageProfiles: { id: string; versionCode: string; mode: string; unitsPerCarton: number | null }[]
}
export const statuses = { DRAFT: "Nháp", PROCESSING: "Đang xử lý", CLOSED: "Đã đóng", CANCELED: "Đã hủy" }
export type Receipt = {
  id: string; docNo: string; status: keyof typeof statuses; warehouseName: string; plannedDate: string | null
  sourceReference: string; supplierName: string; supplierCode: string; cartonCount: number
}
export type Detail = Receipt & {
  lines: {
    id: string; lineNo: number; skuCode: string; skuName: string; baseUom: string; expiryDate: string
    printedLotCode: string; versionCode: string; plannedQty: number
    cartons: { id: string; plannedQty: number; qrToken: string | null }[]
  }[]
}

export const formatDate = (date: string | null) => date?.split("-").reverse().join("/") || "Chưa có ngày"
export const field = "min-h-11 w-full min-w-0 rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 focus:border-teal-600 focus:outline-teal-600"
export const card = "rounded-2xl border border-slate-200 bg-white p-4 sm:p-6"
export function failure(error: unknown, onExpired: () => void) {
  if (error instanceof ApiError && error.problem.status === 401) onExpired()
  return error instanceof ApiError ? error.problem.detail : "Chưa thể kết nối. Hãy thử lại."
}

export function useReceivingData<T>(path: `/${string}` | null, onExpired: () => void) {
  const [result, setResult] = useState<{ path: string; data?: T; error?: string }>()
  const [revision, reload] = useState(0)
  const expired = useEffectEvent(onExpired)
  useEffect(() => {
    setResult(undefined)
    if (!path) return
    const controller = new AbortController()
    apiGet<T>(path, { signal: controller.signal })
      .then(({ data }) => { if (!controller.signal.aborted) setResult({ path, data }) })
      .catch(error => { if (!controller.signal.aborted) setResult({ path, error: failure(error, expired) }) })
    return () => controller.abort()
  }, [path, revision])
  const refresh = useCallback(() => reload(n => n + 1), [])
  return { ...(result?.path === path ? result : {}), refresh }
}
