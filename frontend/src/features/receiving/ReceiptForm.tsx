import { useRef, useState, type FormEvent } from "react"
import { Plus, Save, Trash2, X } from "lucide-react"
import { Button, Modal } from "../../app/ui"
import { apiPost, type PageResponse } from "../../shared/api/client"
import { card, failure, field, formatDate, useReceivingData, type Choice, type Context, type Options } from "./receiving"

type Line = {
  key: number
  sku?: Choice
  lot?: Options["lots"][number]
  profile?: Options["packageProfiles"][number]
  cartons: string[]
}

function emptyLine(key: number): Line {
  return { key, cartons: [""] }
}

function Lookup({ path, label, value, onSelect, onExpired }: {
  path: `/${string}`; label: string; value?: Choice; onSelect: (item?: Choice) => void; onExpired: () => void
}) {
  const [query, setQuery] = useState("")
  const [page, setPage] = useState(1)
  const { data, error, refresh } = useReceivingData<PageResponse<Choice>>(
    `${path}?size=100&page=${page}&q=${encodeURIComponent(query.trim())}`, onExpired)
  const items = data?.items ?? []
  const choices = value && !items.some(x => x.id === value.id) ? [value, ...items] : items
  return <div className="grid min-w-0 gap-1.5">
    {(query || (data && data.totalPages > 1)) && <input className={field} type="search" placeholder={`Tìm ${label.toLowerCase()}`}
      maxLength={200} value={query} onChange={e => { setQuery(e.target.value); setPage(1) }} />}
    <select aria-label={label} className={field} required value={value?.id ?? ""}
      onChange={e => onSelect(choices.find(x => x.id === e.target.value))}>
      <option value="">{data ? `Chọn ${label.toLowerCase()}` : "Đang tải…"}</option>
      {choices.map(x => <option key={x.id} value={x.id}>{x.code} · {x.name}</option>)}
    </select>
    {data && !data.totalItems && <small>Chưa có {label.toLowerCase()} phù hợp.</small>}
    {data && data.totalPages > 1 && <div className="flex items-center gap-2 text-sm">
      <Button variant="ghost" disabled={page === 1} onClick={() => setPage(page-1)}>Trước</Button>
      {page}/{data.totalPages}
      <Button variant="ghost" disabled={page === data.totalPages} onClick={() => setPage(page+1)}>Sau</Button>
    </div>}
    {error && <div role="alert">{error} <Button variant="ghost" onClick={refresh}>Thử lại</Button></div>}
  </div>
}

function SupplierForm({ base, onExpired, close, created }: Context & { close: () => void; created: (s: Choice) => void }) {
  const [error, setError] = useState("")
  const [saving, setSaving] = useState(false)
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (saving) return
    const fields = new FormData(e.currentTarget)
    setSaving(true)
    try {
      const result = await apiPost<Choice>(`${base}/suppliers`, Object.fromEntries(fields))
      created(result.data)
    } catch (err) {
      setError(failure(err, onExpired))
      setSaving(false)
    }
  }
  return <Modal title="Thêm nhà cung cấp" close={() => { if (!saving) close() }}>
    <form onSubmit={submit} className="grid gap-4 pt-4">
      <label>Mã nhà cung cấp<input required name="code" maxLength={60} className={field} /></label>
      <label>Tên nhà cung cấp<input required name="name" maxLength={200} className={field} /></label>
      {error && <p role="alert" className="text-red-800">{error}</p>}
      <Button disabled={saving} type="submit">Lưu nhà cung cấp</Button>
    </form>
  </Modal>
}

function LineEditor({ line, number, update, remove, base, onExpired }: Context & {
  line: Line; number: number; update: (line: Line) => void; remove?: () => void
}) {
  const { data, error, refresh } = useReceivingData<Options>(
    line.sku ? `${base}/skus/${line.sku.id}/options` : null, onExpired)
  const limit = line.profile?.mode === "CARTON" ? line.profile.unitsPerCarton : null
  const total = line.cartons.reduce((sum, q) => sum + Number(q), 0)
  return <article className={card}>
    <div className="mb-4 flex items-center justify-between">
      <h3 className="font-semibold">Dòng {number}</h3>
      {remove && <Button variant="ghost" onClick={remove}><Trash2 size={15} /> Xóa dòng</Button>}
    </div>
    <div className="grid gap-4 text-sm sm:grid-cols-[1.25fr_1fr_1fr]">
      <div className="grid min-w-0 content-start gap-1.5"><span>Sản phẩm</span>
        <Lookup label="Sản phẩm" path={`${base}/skus`} value={line.sku} onExpired={onExpired}
          onSelect={sku => update({ ...emptyLine(line.key), sku })} />
      </div>
      <label className="grid min-w-0 content-start gap-1.5">Lô và hạn dùng
        <select className={field} required disabled={!data} value={line.lot?.id ?? ""}
          onChange={e => update({ ...line, lot: data?.lots.find(l => l.id === e.target.value) })}>
          <option value="">Chọn lô</option>
          {data?.lots.map(l => <option value={l.id} key={l.id}>{l.printedLotCode} · {formatDate(l.expiryDate)}</option>)}
        </select>
      </label>
      <label className="grid min-w-0 content-start gap-1.5">Quy cách
        <select className={field} required disabled={!data} value={line.profile?.id ?? ""}
          onChange={e => update({ ...line, profile: data?.packageProfiles.find(p => p.id === e.target.value) })}>
          <option value="">Chọn quy cách</option>
          {data?.packageProfiles.map(p => <option value={p.id} key={p.id}>{p.versionCode}</option>)}
        </select>
      </label>
    </div>
    {error && <p role="alert">{error} <Button variant="ghost" onClick={refresh}>Thử lại</Button></p>}
    {data && (!data.lots.length || !data.packageProfiles.length) && <p role="alert">Sản phẩm chưa có đủ thông tin lô và quy cách.</p>}
    <div className="mt-5 rounded-xl bg-slate-50 p-4">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2 text-sm">
        <span>Số lượng dự kiến {limit && `· Tối đa ${limit} ${line.sku?.baseUom}/thùng`}</span>
        <strong className="text-teal-800">{line.cartons.length} thùng · {total} {line.sku?.baseUom ?? "đơn vị"}</strong>
      </div>
      <div className="flex flex-wrap items-end gap-3">
        {line.cartons.map((q, i) => <div key={i} className="flex items-end gap-1">
          <label className="grid w-32 gap-1 text-sm">Thùng {number}.{i + 1}
            <input className={field} required type="number" inputMode="numeric" min={1} step={1} max={limit ?? 999999999}
              placeholder="Số lượng" value={q} onChange={e => update({ ...line, cartons: line.cartons.map((v, j) => i === j ? e.target.value : v) })} />
          </label>
          {line.cartons.length > 1 && <Button variant="ghost" aria-label={`Xóa thùng ${number}.${i+1}`}
            onClick={() => update({ ...line, cartons: line.cartons.filter((_, j) => i !== j) })}><X size={15} /></Button>}
        </div>)}
        <Button variant="secondary" disabled={line.cartons.length >= 100}
          onClick={() => update({ ...line, cartons: [...line.cartons, ""] })}><Plus size={16} /> Thêm thùng</Button>
      </div>
    </div>
  </article>
}

export default function ReceiptForm({ onCreated, ...ctx }: Context & { onCreated: (id: string) => void }) {
  const [supplier, setSupplier] = useState<Choice>()
  const [creating, setCreating] = useState(false)
  const [lines, setLines] = useState<Line[]>([emptyLine(1)])
  const nextKey = useRef(2)
  const request = useRef<{ body: string; key: string } | null>(null)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState("")
  const today = new Date()
  const localDate = new Date(today.getTime() - today.getTimezoneOffset() * 60000).toISOString().slice(0, 10)
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (saving) return
    const fields = new FormData(e.currentTarget)
    const sourceReference = String(fields.get("reference")).trim()
    if (!sourceReference || !supplier || lines.some(l => !l.sku || !l.lot || !l.profile)) {
      setError("Hãy điền đủ chứng từ, nhà cung cấp, sản phẩm, lô và quy cách.")
      return
    }
    const input = { supplierId: supplier.id, plannedDate: fields.get("date"), sourceReference,
      lines: lines.map(l => ({ skuId: l.sku?.id, lotId: l.lot?.id, expiryDate: l.lot?.expiryDate,
        packageProfileId: l.profile?.id, cartons: l.cartons.map(Number) })) }
    const body = JSON.stringify(input)
    if (request.current?.body !== body) request.current = { body, key: crypto.randomUUID() }
    setSaving(true)
    setError("")
    try {
      const { data } = await apiPost<{ id: string }>(`${ctx.base}/receipts`, { ...input, requestKey: request.current.key })
      onCreated(data.id)
    } catch (err) {
      setError(failure(err, ctx.onExpired))
      setSaving(false)
    }
  }
  return <>
    <h1 className="text-2xl font-semibold">Lập phiếu nhập</h1>
    <form onSubmit={submit}>
      <fieldset className="grid min-w-0 gap-5" disabled={saving}>
        <div className={card}>
          <h2 className="mb-4 font-semibold">Thông tin chứng từ</h2>
          <div className="grid gap-4 text-sm sm:grid-cols-[1.3fr_1fr_1fr]">
            <div className="grid min-w-0 content-start gap-1.5"><span>Nhà cung cấp</span>
              <Lookup key={String(creating)} path={`${ctx.base}/suppliers`} label="Nhà cung cấp" value={supplier} onSelect={setSupplier} onExpired={ctx.onExpired} />
              <button type="button" className="w-fit cursor-pointer text-sm font-semibold text-teal-800 hover:underline" onClick={() => setCreating(true)}>+ Thêm nhà cung cấp</button>
            </div>
            <label className="grid min-w-0 content-start gap-1.5">Ngày nhập dự kiến<input type="date" name="date" className={field} defaultValue={localDate} required /></label>
            <label className="grid min-w-0 content-start gap-1.5">Mã chứng từ nguồn<input name="reference" className={field} placeholder="Ví dụ HD-001" required maxLength={150} /></label>
          </div>
        </div>
        {lines.map((line, i) => <LineEditor {...ctx} key={line.key} number={i + 1} line={line}
          update={next => setLines(prev => prev.map(l => l.key === line.key ? next : l))}
          remove={lines.length > 1 ? () => setLines(prev => prev.filter(l => l.key !== line.key)) : undefined} />)}
        <div><Button variant="secondary" disabled={lines.length >= 100}
          onClick={() => setLines([...lines, emptyLine(nextKey.current++)])}><Plus size={16} /> Thêm dòng hàng</Button></div>
        {error && <p className="text-red-800" role="alert">{error}</p>}
        <div className="flex flex-wrap items-center justify-between gap-4 border-t border-slate-200 pt-5">
          <div><strong>{lines.length} dòng hàng · {lines.reduce((n, l) => n + l.cartons.length, 0)} thùng</strong>
            <p className="text-sm text-slate-600">Lưu nháp sẽ cấp QR cho từng thùng. Tồn kho vẫn giữ nguyên.</p></div>
          <Button type="submit" disabled={saving}><Save size={16} /> {saving ? "Đang lưu…" : "Lưu phiếu nháp"}</Button>
        </div>
      </fieldset>
    </form>
    {creating && <SupplierForm {...ctx} close={() => setCreating(false)} created={item => { setSupplier(item); setCreating(false) }} />}
  </>
}
