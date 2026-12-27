import { useEffect, useState } from "react"
import { Ban, QrCode, RefreshCw } from "lucide-react"
import { Button, Modal } from "../../app/ui"
import { apiNoContent } from "../../shared/api/client"
import { QrPreview } from "../putaway/QrPreview"
import { card, failure, formatDate, statuses, useReceivingData, type Context, type Detail } from "./receiving"

export default function ReceiptDetail({ base, id, onExpired }: Context & { id: string }) {
  const path = `${base}/receipts/${id}` as const
  const { data, error, refresh } = useReceivingData<Detail>(path, onExpired)
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState("")
  const [label, setLabel] = useState<{ code: string; title: string; filename: string }>()
  useEffect(() => {
    const reload = () => { if (!confirming && !busy && !label) refresh() }
    window.addEventListener("focus", reload)
    return () => window.removeEventListener("focus", reload)
  }, [confirming, busy, label, refresh])

  async function cancel() {
    setBusy(true)
    setMessage("")
    try {
      await apiNoContent(`${path}/cancel`, "POST")
    } catch (err) {
      setMessage(failure(err, onExpired))
    } finally {
      setBusy(false)
      setConfirming(false)
      refresh()
    }
  }

  if (error) return <div role="alert">{error} <Button onClick={refresh}>Tải lại</Button></div>
  if (!data) return <p role="status">Đang mở phiếu…</p>
  const canceled = data.status === "CANCELED"
  return <>
    <div className={card}>
      <div className="flex flex-wrap items-center gap-3">
        <h1 className="text-2xl font-semibold">Phiếu nhập {data.docNo}</h1>
        <span className="rounded-full bg-slate-100 px-3 py-1 text-sm font-medium">{statuses[data.status]}</span>
        <Button className="ml-auto" variant="ghost" onClick={refresh}><RefreshCw size={16} /> Tải lại</Button>
      </div>
      <dl className="mt-5 grid gap-4 text-sm [overflow-wrap:anywhere] sm:grid-cols-3">
        <div><dt className="text-slate-600">Nhà cung cấp</dt><dd className="font-semibold">{data.supplierName} · {data.supplierCode}</dd></div>
        <div><dt className="text-slate-600">Mã chứng từ nguồn</dt><dd className="font-semibold">{data.sourceReference}</dd></div>
        <div><dt className="text-slate-600">Ngày nhập dự kiến</dt><dd className="font-semibold">{formatDate(data.plannedDate)}</dd></div>
      </dl>
    </div>
    {message && <p className="text-red-800" role="alert">{message}</p>}
    {canceled && <p className="rounded-lg bg-slate-200 p-4" role="status">Phiếu đã hủy. Tất cả nhãn QR của phiếu đã hết hiệu lực.</p>}
    {data.status === "DRAFT" && <p className="rounded-lg bg-teal-50 p-4 text-sm text-teal-900">Phiếu nháp chưa làm tăng tồn kho. Tải nhãn QR tương ứng cho từng thùng.</p>}
    <h2 className="text-lg font-semibold">{data.lines.length} dòng hàng · {data.cartonCount} thùng</h2>
    {data.lines.map(line => <article className={card} key={line.id}>
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0 [overflow-wrap:anywhere]">
          <h3 className="font-semibold">{line.skuCode} · {line.skuName}</h3>
          <p className="mt-1 text-sm text-slate-600">Lô {line.printedLotCode} · HSD {formatDate(line.expiryDate)} · {line.versionCode}</p>
        </div>
        <b className="text-teal-800">Dự kiến {line.plannedQty} {line.baseUom}</b>
      </div>
      <ul className="mt-4 divide-y divide-slate-100 border-t border-slate-200">
        {line.cartons.map((box, i) => {
          const number = `${line.lineNo}.${i+1}`
          const token = box.qrToken
          return <li key={box.id} className="flex flex-wrap items-center gap-3 pt-3 pb-2">
            <b>Thùng {number}</b><span>{box.plannedQty} {line.baseUom}</span>
            {token && !canceled && <Button variant="secondary" className="ml-auto"
              onClick={() => setLabel({ code: token, filename: `${data.docNo}-thung-${number}`,
                title: `${data.docNo} · Thùng ${number} · ${line.skuCode} · ${line.printedLotCode} · ${box.plannedQty} ${line.baseUom}` })}>
              <QrCode size={17} /> Xem và tải QR</Button>}
          </li>
        })}
      </ul>
    </article>)}
    {label && !canceled && <Modal title="Nhãn QR thùng hàng" close={() => setLabel(undefined)}>
      <QrPreview code={label.code} label={label.title} filename={label.filename} />
    </Modal>}
    {data.status === "DRAFT" && <div className="flex justify-end">
      <Button variant="danger" onClick={() => setConfirming(true)}><Ban size={16} /> Hủy phiếu nháp</Button>
      {confirming && <Modal title={`Hủy phiếu ${data.docNo}?`} close={() => { if (!busy) setConfirming(false) }}>
        <p className="my-4">Tất cả {data.cartonCount} nhãn QR sẽ hết hiệu lực. Sau khi hủy, bạn không thể khôi phục phiếu này.</p>
        <div className="flex flex-wrap justify-end gap-2">
          <Button variant="secondary" disabled={busy} onClick={() => setConfirming(false)}>Giữ phiếu</Button>
          <Button variant="danger" disabled={busy} onClick={cancel}>{busy ? "Đang hủy…" : "Xác nhận hủy"}</Button>
        </div>
      </Modal>}
    </div>}
  </>
}
