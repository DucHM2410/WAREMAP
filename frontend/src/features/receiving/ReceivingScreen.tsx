import { useState } from "react"
import { ArrowLeft, ChevronRight, ClipboardList, Plus, RefreshCw } from "lucide-react"
import { Button } from "../../app/ui"
import { type PageResponse } from "../../shared/api/client"
import { field, formatDate, statuses, useReceivingData, type Context, type Receipt, type Site } from "./receiving"
import ReceiptForm from "./ReceiptForm"
import ReceiptDetail from "./ReceiptDetail"

export default function Receiving({ warehouses, onExpired }: { warehouses: Site[]; onExpired: () => void }) {
  const [siteId, setSiteId] = useState(warehouses[0].warehouseId)
  const site = warehouses.find(w => w.warehouseId === siteId)
  if (!site) return <div className="mt-6" role="alert">Bạn đã mất quyền ghi tại kho này.
    <Button onClick={() => setSiteId(warehouses[0].warehouseId)}>Chọn kho khác</Button></div>
  return <Workspace key={siteId} site={site} onExpired={onExpired}
    base={`/organizations/${site.orgId}/warehouses/${siteId}/receiving`}
    selector={<select aria-label="Kho nhận" className={field} value={siteId} onChange={e => setSiteId(e.target.value)}>
      {warehouses.map(w => <option key={w.warehouseId} value={w.warehouseId}>{w.warehouseName} · {w.orgName}</option>)}
    </select>} />
}

function Workspace({ site, selector, ...ctx }: Context & { site: Site; selector: React.ReactNode }) {
  const [view, setView] = useState("list")
  const [status, setStatus] = useState("")
  const [query, setQuery] = useState("")
  const [page, setPage] = useState(1)
  const list = view === "list"
  const creating = view === "new"
  const params = new URLSearchParams({ q: query.trim(), page: String(page), size: "10" })
  if (status) params.set("status", status)
  const { data, error, refresh } = useReceivingData<PageResponse<Receipt>>(
    list ? `${ctx.base}/receipts?${params}` : null, ctx.onExpired)
  function back() {
    setView("list")
  }
  function open(id: string) {
    setView(id)
    window.scrollTo(0, 0)
  }
  return <section className="mt-6 grid min-w-0 gap-5">
    {list ? <>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="text-2xl font-semibold tracking-tight">Phiếu nhập nhà cung cấp</h1>
        <Button onClick={() => open("new")}><Plus size={18} /> Lập phiếu nhập</Button>
      </div>
      <div className="grid gap-3 sm:grid-cols-[1fr_1fr_10rem_auto]">
        {selector}
        <input className={field} type="search" placeholder="Tìm mã phiếu, chứng từ, nhà cung cấp" aria-label="Tìm phiếu nhập"
          value={query} maxLength={200} onChange={e => { setQuery(e.target.value); setPage(1) }} />
        <select className={field} aria-label="Trạng thái" value={status} onChange={e => { setStatus(e.target.value); setPage(1) }}>
          <option value="">Mọi trạng thái</option>
          {Object.entries(statuses).map(([key, name]) => <option key={key} value={key}>{name}</option>)}
        </select>
        <Button variant="secondary" aria-label="Tải lại danh sách" onClick={refresh}><RefreshCw size={16} /></Button>
      </div>
      {error ? <p role="alert" className="text-red-800">{error}</p> : !data ? <p role="status">Đang tải phiếu…</p> :
        <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white">
          {data.items.length === 0 && <div className="grid justify-items-center gap-3 px-4 py-14 text-center">
            <ClipboardList className="text-teal-700" size={36} />
            <h2 className="font-semibold">{status || query || page > 1 ? "Không có phiếu phù hợp" : "Kho chưa có phiếu nhập"}</h2>
            {status || query || page > 1 ? <Button variant="secondary" onClick={() => { setStatus(""); setQuery(""); setPage(1) }}>Xem tất cả</Button>
              : <p className="text-sm text-slate-600">Lập phiếu để khai báo số lượng dự kiến và lấy nhãn QR cho từng thùng.</p>}
          </div>}
          {data.items.map(row => <button key={row.id} onClick={() => open(row.id)}
            className="grid w-full cursor-pointer grid-cols-[minmax(0,1fr)_minmax(0,1fr)] items-center gap-3 border-b border-slate-100 p-4 text-left last:border-0 hover:bg-teal-50 sm:grid-cols-[9rem_1fr_6rem_8rem_1rem] sm:px-6">
            <span className="grid"><strong className="text-teal-800">{row.docNo}</strong><small>{formatDate(row.plannedDate)}</small></span>
            <span className="grid min-w-0 [overflow-wrap:anywhere]"><b>{row.supplierName}</b><small className="text-slate-600">{row.sourceReference}</small></span>
            <span className="text-sm">{row.cartonCount} thùng</span>
            <span className={`w-fit rounded-full px-3 py-1 text-sm font-medium ${row.status === "DRAFT" ? "bg-amber-50 text-amber-900" : "bg-slate-100 text-slate-700"}`}>{statuses[row.status]}</span>
            <ChevronRight className="hidden text-slate-400 sm:block" size={18} />
          </button>)}
        </div>}
      {data && data.totalPages > 1 && <div className="flex items-center justify-between gap-2 text-sm">
        <Button variant="secondary" disabled={page <= 1} onClick={() => setPage(page - 1)}>Trước</Button>
        Trang {page}/{data.totalPages} · {data.totalItems} phiếu
        <Button variant="secondary" disabled={page >= data.totalPages} onClick={() => setPage(page + 1)}>Sau</Button>
      </div>}
    </> : <>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <Button variant="ghost" onClick={back}><ArrowLeft size={16} /> Danh sách phiếu</Button>
        <span className="text-sm text-slate-600">{site.orgName} · <b>{site.warehouseName}</b></span>
      </div>
      {creating ? <ReceiptForm {...ctx} onCreated={id => { setStatus(""); setQuery(""); setPage(1); open(id) }} />
        : <ReceiptDetail {...ctx} id={view} />}
    </>}
  </section>
}
