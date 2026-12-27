import { useEffect, useEffectEvent, useState } from "react"
import { RefreshCw } from "lucide-react"
import { Button } from "../../app/ui"
import { ApiError, apiGet, type PageResponse } from "../../shared/api/client"
import { INDUSTRIES, type Industry } from "../../shared/config/industries"
import { staffRoleNames } from "./StaffDirectory"

const actions: Record<string, string> = {
  SUBMIT_REQUEST: "Gửi yêu cầu đăng ký",
  SUPPLEMENT_REQUEST: "Bổ sung hồ sơ",
  NEEDS_INFO_REQUEST: "Yêu cầu bổ sung",
  APPROVE_REQUEST: "Duyệt đăng ký và cấp gói",
  REJECT_REQUEST: "Từ chối hồ sơ",
  REISSUE_REQUEST: "Cấp lại liên kết Chủ doanh",
  INVITE_STAFF: "Mời nhân viên",
  REVOKE_INVITE: "Thu hồi lời mời",
  ACCEPT_INVITE: "Nhận lời mời",
  CHANGE_ROLES: "Đổi quyền theo kho",
  LOCK_MEMBER: "Khóa thành viên",
  UNLOCK_MEMBER: "Mở khóa thành viên",
  SET_INDUSTRY: "Xác nhận ngành hàng",
  CHANGE_INDUSTRY: "Đổi ngành hàng",
}

type Roles = Record<string, keyof typeof staffRoleNames>
type AuditEvent = {
  id: string
  occurredAt: string
  actorId: string | null
  actorEmail: string | null
  action: string
  objectId: string
  targetName: string | null
  result: string
  previousIndustry: Industry | null
  industry: Industry | null
  reason: string | null
  previousRoles: Roles | null
  roles: Roles | null
}

type Props = {
  orgId?: string
  warehouses?: { warehouseId: string; warehouseName: string }[]
  onExpired: () => void
}

export default function ManagementAudit({ orgId, warehouses = [], onExpired }: Props) {
  const [page, setPage] = useState(1)
  const [refresh, setRefresh] = useState(0)
  const [rows, setRows] = useState<PageResponse<AuditEvent>>()
  const [error, setError] = useState("")
  const expired = useEffectEvent(onExpired)

  useEffect(() => {
    const controller = new AbortController()
    const path = orgId ? `/organizations/${orgId}/audit` as const : "/admin/audit"
    setRows(undefined)
    setError("")
    apiGet<PageResponse<AuditEvent>>(`${path}?page=${page}`, { signal: controller.signal })
      .then(({ data }) => { if (!controller.signal.aborted) setRows(data) })
      .catch(error => {
        if (controller.signal.aborted) return
        if (error instanceof ApiError && error.problem.status === 401) expired()
        else setError(error.message)
      })
    return () => controller.abort()
  }, [orgId, page, refresh])

  function describeRoles(roles: Roles) {
    return Object.entries(roles).map(([id, role]) => {
      const name = warehouses.find(w => w.warehouseId === id)?.warehouseName ?? id
      return `${name} · ${staffRoleNames[role] ?? role}`
    }).join(", ") || "Chưa cấp quyền"
  }

  return (
    <section aria-label="Nhật ký quản trị">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
        <h2 className="font-semibold">{orgId ? "Lịch sử quản trị doanh nghiệp" : "Lịch sử xét duyệt đăng ký"}</h2>
        <Button variant="secondary" onClick={() => { setPage(1); setRefresh(n => n + 1) }}>
          <RefreshCw size={16} /> Tải lại nhật ký
        </Button>
      </div>
      {error && <p className="callout danger" role="alert">{error}</p>}
      {!rows && !error && <p role="status">Đang tải nhật ký…</p>}
      {rows?.totalItems === 0 && <p>Chưa có hoạt động quản trị.</p>}
      <ol className="grid gap-3">
        {rows?.items.map(entry => (
          <li key={entry.id} className="min-w-0 break-words rounded-xl border border-slate-200 bg-white p-4 text-sm">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="font-semibold">{actions[entry.action] ?? entry.action}</h3>
              <time className="text-slate-600" dateTime={entry.occurredAt}>
                {new Date(entry.occurredAt).toLocaleString("vi-VN")}
              </time>
            </div>
            <p className="my-1">{entry.actorEmail ?? entry.actorId ?? "Người đăng ký"} → {entry.targetName ?? entry.objectId}</p>
            {entry.industry && <p className="text-teal-800">
              {entry.previousIndustry && <>{INDUSTRIES[entry.previousIndustry]?.label ?? entry.previousIndustry} → </>}
              {INDUSTRIES[entry.industry]?.label ?? entry.industry}
            </p>}
            {entry.reason && <p>Lý do · {entry.reason}</p>}
            {entry.previousRoles && entry.roles && (
              <p className="text-teal-800">{describeRoles(entry.previousRoles)} → {describeRoles(entry.roles)}</p>
            )}
            <p className="mt-2 text-xs text-slate-600">
              {entry.result === "SUCCESS" ? "Thành công" : entry.result} · Mã đối tượng {entry.objectId}
            </p>
          </li>
        ))}
      </ol>
      {rows && rows.totalPages > 1 && <div className="mt-4 flex items-center justify-between">
        <Button variant="secondary" disabled={page === 1} onClick={() => setPage(page - 1)}>Trang trước</Button>
        <span>{page} / {rows.totalPages}</span>
        <Button variant="secondary" disabled={page >= rows.totalPages} onClick={() => setPage(page + 1)}>Trang sau</Button>
      </div>}
    </section>
  )
}
