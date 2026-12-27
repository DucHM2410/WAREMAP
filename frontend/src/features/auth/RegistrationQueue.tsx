import { useEffect, useState } from "react"
import { RefreshCw } from "lucide-react"
import { Button } from "../../app/ui"
import { ApiError, apiGet, apiPost, type PageResponse } from "../../shared/api/client"
import { PlanSummary, PrivateLink, plans, statuses, type Grant, type Plan, type Status } from "./registration"

type Registration = Grant & {
  id: string
  revision: number
  applicantName: string
  applicantEmail: string
  applicantNote: string | null
  companyName: string
  requestedPlan: Plan
  requestedWarehouses: number
  requestedStaff: number
  submittedAt: string
  status: Status
  decisionNote: string | null
  invitationStatus: string | null
  expiresAt: string | null
}
type Decision = "APPROVE" | "REJECT" | "NEEDS_INFO" | "REISSUE"
type Review = { decision: Decision; note?: string; plan?: Plan; warehouses?: number; staff?: number }

function ReviewForm({ item, busy, submit }: {
  item: Registration; busy: boolean; submit: (input: Review) => void
}) {
  const [decision, setDecision] = useState<Decision>("APPROVE")
  const [plan, setPlan] = useState<Plan>(item.requestedPlan)
  const [sites, setSites] = useState(item.requestedWarehouses)
  const [staff, setStaff] = useState(item.requestedStaff)
  const approve = decision === "APPROVE"
  return (
    <form className="mt-4 grid gap-3 border-t border-slate-200 pt-4" onSubmit={e => {
      e.preventDefault()
      if (approve) submit({ decision, plan, warehouses: sites, staff })
      else submit({ decision, note: String(new FormData(e.currentTarget).get("note")) })
    }}>
      <label className="field">Quyết định
        <select value={decision} onChange={e => setDecision(e.target.value as Decision)}>
          <option value="APPROVE">Duyệt và mời Chủ doanh</option>
          <option value="NEEDS_INFO">Yêu cầu bổ sung</option>
          <option value="REJECT">Từ chối</option>
        </select>
      </label>
      {approve ? <>
        <div className="grid gap-3 sm:grid-cols-3">
          <label className="field">Gói cấp
            <select value={plan} onChange={e => {
              const next = e.target.value as Plan
              setPlan(next)
              setSites(next === item.requestedPlan ? item.requestedWarehouses : next === "chain" ? 5 : 1)
              setStaff(next === item.requestedPlan ? item.requestedStaff : next === "chain" ? 18 : 4)
            }}>
              <option value="free">Dùng thử · 7 ngày</option>
              <option value="single">Đơn lẻ · 1 tháng</option>
              <option value="chain">Chuỗi · 1 tháng</option>
            </select>
          </label>
          <label className="field">Số kho
            <input type="number" required disabled={plan !== "chain"} min={plan === "chain" ? 2 : 1}
              max={500} value={sites} onChange={e => setSites(Number(e.target.value))} />
          </label>
          <label className="field">Số nhân viên
            <input type="number" required disabled={plan === "free"} min={plan === "chain" ? 18 : 4}
              max={500} value={staff} onChange={e => setStaff(Number(e.target.value))} />
          </label>
        </div>
        <p className="text-sm text-slate-600">Gói bắt đầu khi duyệt. Hạn mức nhân viên không gồm Chủ doanh.</p>
      </> : (
        <label className="field">{decision === "REJECT" ? "Lý do từ chối" : "Thông tin cần bổ sung"}
          <textarea name="note" key={decision} maxLength={2000} rows={3} required placeholder="Người đăng ký sẽ thấy nội dung này khi tra cứu." />
        </label>
      )}
      <Button type="submit" disabled={busy}>
        {approve ? "Duyệt và tạo lời mời" : decision === "REJECT" ? "Xác nhận từ chối" : "Yêu cầu bổ sung"}
      </Button>
    </form>
  )
}

export default function RegistrationQueue({ onExpired }: { onExpired: () => void }) {
  const [status, setStatus] = useState<Status>("PENDING")
  const [page, setPage] = useState(1)
  const [refresh, setRefresh] = useState(0)
  const [rows, setRows] = useState<PageResponse<Registration>>()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState("")
  const [notice, setNotice] = useState("")
  const [link, setLink] = useState<{ email: string; url: string }>()
  const [selected, setSelected] = useState("")

  useEffect(() => {
    const controller = new AbortController()
    setRows(undefined)
    setError("")
    apiGet<PageResponse<Registration>>(`/admin/registrations?status=${status}&page=${page}`, { signal: controller.signal })
      .then(({ data }) => {
        if (controller.signal.aborted) return
        if (page > 1 && !data.items.length) setPage(1)
        else setRows(data)
      })
      .catch(error => {
        if (controller.signal.aborted) return
        if (error instanceof ApiError && error.problem.status === 401) onExpired()
        else setError(error.message)
      })
    return () => controller.abort()
  }, [status, page, refresh])

  async function review(item: Registration, input: Review) {
    if (busy || link) return
    if (input.decision === "REISSUE" && !window.confirm("Liên kết cũ sẽ hết hiệu lực. Tạo liên kết mới?")) return
    setBusy(true)
    setError("")
    setNotice("")
    try {
      const { data } = await apiPost<{ token: string | null }>(`/admin/registrations/${item.id}/review`,
        { ...input, revision: item.revision })
      if (data.token) {
        setLink({ email: item.applicantEmail, url: location.origin + location.pathname + "#invite=" + data.token })
      } else {
        setNotice(input.decision === "APPROVE" ? "Hồ sơ đã được duyệt trước đó. Liên kết cũ được giữ nguyên."
          : input.decision === "REJECT" ? "Đã từ chối hồ sơ." : "Đã yêu cầu bổ sung. Người đăng ký có thể xem khi tra cứu.")
      }
      setSelected("")
      setRefresh(n => n + 1)
      window.scrollTo({ top: 0 })
    } catch (error) {
      if (error instanceof ApiError && error.problem.status === 401) onExpired()
      else setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="grid min-w-0 gap-4" aria-label="Xét duyệt đăng ký">
      {link && <div className="grid min-w-0 gap-3 rounded-xl border border-teal-300 bg-teal-50 p-5">
        <h2 className="font-semibold">Lời mời Chủ doanh</h2>
        <p className="break-words">Sao chép và gửi riêng cho <strong>{link.email}</strong>. Hệ thống chưa gửi email tự động.
          Liên kết dùng một lần, tối đa 72 giờ và chỉ hiển thị ở đây.</p>
        <PrivateLink label="Liên kết kích hoạt" url={link.url} />
        {["127.0.0.1", "localhost", "[::1]"].includes(location.hostname) ? (
          <p className="text-sm text-teal-900">Đang chạy trên máy cá nhân. Hãy mở liên kết trong cửa sổ ẩn danh trên cùng máy để thử.</p>
        ) : (
          <a className="font-medium text-teal-900 underline" href={`mailto:${encodeURIComponent(link.email)}?subject=${encodeURIComponent("Lời mời Chủ doanh WareMap")}&body=${encodeURIComponent("Mở liên kết sau để nhận quyền Chủ doanh trên WareMap. Liên kết chỉ dùng một lần và có hiệu lực tối đa 72 giờ.\n\n" + link.url)}`}>
            Soạn email mời Chủ doanh
          </a>
        )}
        <Button variant="ghost" onClick={() => setLink(undefined)}>Đóng lời mời</Button>
      </div>}
      {notice && <p role="status" className="text-teal-800">{notice}</p>}
      <div className="flex flex-wrap items-center justify-between gap-2">
        <select aria-label="Trạng thái hồ sơ" value={status} disabled={busy}
          onChange={e => { setPage(1); setSelected(""); setStatus(e.target.value as Status); setNotice("") }}>
          {Object.entries(statuses).map(([code, label]) => <option key={code} value={code}>{label}</option>)}
        </select>
        <Button variant="secondary" onClick={() => setRefresh(n => n + 1)} disabled={busy}>
          <RefreshCw size={16} /> Tải lại hồ sơ
        </Button>
      </div>
      {error && <p className="callout danger" role="alert">{error}</p>}
      {!rows && !error && <p role="status">Đang tải hồ sơ…</p>}
      {rows && <p className="text-sm text-slate-600">{rows.totalItems} hồ sơ · {statuses[status]}</p>}
      {rows?.totalItems === 0 && !link && (
        <div className="rounded-xl border border-slate-200 bg-white px-5 py-10 text-center">
          <h2 className="font-semibold">Chưa có hồ sơ ở trạng thái này</h2>
          <p className="mt-2 text-sm text-slate-600">Chọn trạng thái khác hoặc tải lại danh sách sau khi có yêu cầu mới.</p>
        </div>
      )}
      {rows?.items.map(item => (
        <article key={item.id} className="min-w-0 break-words rounded-xl border border-slate-200 bg-white p-5">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div className="min-w-0">
              <h2 className="font-semibold">{item.companyName}</h2>
              <p>{item.applicantName} · {item.applicantEmail}</p>
              <p className="text-sm text-slate-600">{new Date(item.submittedAt).toLocaleString("vi-VN")} · {item.id}</p>
            </div>
            {status === "PENDING" && <Button variant="secondary" disabled={busy || !!link}
              onClick={() => setSelected(selected === item.id ? "" : item.id)}>
              {selected === item.id ? "Thu gọn" : "Xét duyệt"}
            </Button>}
          </div>
          <p className="mt-3">Đề nghị gói {plans[item.requestedPlan] ?? item.requestedPlan} · {item.requestedWarehouses} kho · {item.requestedStaff} nhân viên</p>
          {item.applicantNote && <p className="mt-2 whitespace-pre-wrap text-sm text-slate-600">{item.applicantNote}</p>}
          {item.decisionNote && <p className="mt-2 whitespace-pre-wrap text-amber-900">{item.decisionNote}</p>}
          {status === "PENDING" && selected === item.id && <ReviewForm key={item.revision}
            item={item} busy={busy || !!link} submit={input => void review(item, input)} />}
          {status === "APPROVED" && <>
            <PlanSummary grant={item} />
            {item.invitationStatus === "ACCEPTED" && <p className="mt-3">Chủ doanh đã nhận lời mời.</p>}
            {item.invitationStatus === "PENDING" && <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
              <span>{item.expiresAt && Date.parse(item.expiresAt) <= Date.now() ? "Liên kết đã hết hạn" : "Chờ Chủ doanh nhận lời mời"}</span>
              {item.endsAt && Date.parse(item.endsAt) > Date.now() && <Button disabled={busy || !!link} variant="secondary"
                onClick={() => void review(item, { decision: "REISSUE" })}>Tạo lại liên kết</Button>}
            </div>}
          </>}
        </article>
      ))}
      {rows && rows.totalPages > 1 && <div className="flex items-center justify-between">
        <Button variant="secondary" disabled={busy || page === 1} onClick={() => setPage(page - 1)}>Trang trước</Button>
        <span>{page} / {rows.totalPages}</span>
        <Button variant="secondary" disabled={busy || page >= rows.totalPages} onClick={() => setPage(page + 1)}>Trang sau</Button>
      </div>}
    </section>
  )
}
