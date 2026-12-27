import { useEffect, useState } from "react"
import { RefreshCw } from "lucide-react"
import { Brand, Button } from "../../app/ui"
import { apiNoContent, apiPost } from "../../shared/api/client"
import { PlanSummary, PrivateLink, statuses, type Grant, type Status } from "./registration"

type Progress = Grant & { id: string; revision: number; status: Status; decisionNote: string | null }

export default function RegistrationStatus({ token, onLogin }: { token: string; onLogin: () => void }) {
  const [item, setItem] = useState<Progress>()
  const [error, setError] = useState("")
  const [refresh, setRefresh] = useState(0)
  const [busy, setBusy] = useState(true)

  useEffect(() => {
    let active = true
    setBusy(true)
    setError("")
    apiPost<Progress>("/registrations/status", { token })
      .then(({ data }) => { if (active) setItem(data) })
      .catch(error => { if (active) setError(error.message) })
      .finally(() => { if (active) setBusy(false) })
    return () => { active = false }
  }, [refresh, token])

  return (
    <main id="main-content" className="mx-auto grid max-w-xl gap-6 px-5 py-10">
      <Brand />
      <section className="panel grid gap-5 p-6">
        <div>
          <span className="eyebrow">Hồ sơ đăng ký WareMap</span>
          <h1>{item ? statuses[item.status] : "Tra cứu hồ sơ"}</h1>
          {item && <p className="mt-2 break-all text-sm text-slate-600">Mã yêu cầu · {item.id}</p>}
        </div>
        {item?.status === "PENDING" && <p role="status">WareMap đã nhận hồ sơ. Hãy lưu liên kết riêng bên dưới để xem kết quả hoặc bổ sung thông tin.</p>}
        {item?.decisionNote && <p className="whitespace-pre-wrap break-words rounded-lg bg-amber-50 p-4">{item.decisionNote}</p>}
        {item?.status === "NEEDS_INFO" && (
          <form className="grid gap-3" onSubmit={async e => {
            e.preventDefault()
            const note = new FormData(e.currentTarget).get("note")
            setBusy(true)
            try {
              await apiNoContent("/registrations/supplement", "POST", { token, revision: item.revision, note })
              setRefresh(n => n + 1)
            } catch (error) {
              setError((error as Error).message)
              setBusy(false)
            }
          }}>
            <label className="field">Thông tin bổ sung
              <textarea name="note" required maxLength={2000} rows={4} />
            </label>
            <Button type="submit" disabled={busy}>Gửi bổ sung</Button>
          </form>
        )}
        {item?.status === "APPROVED" && <>
          <PlanSummary grant={item} />
          <p>Mở liên kết mời do Quản trị WareMap gửi riêng để kích hoạt tài khoản Chủ doanh.</p>
        </>}
        {item && <PrivateLink label="Liên kết tra cứu riêng" url={location.href} />}
        {error && <p role="alert" className="callout danger">{error}</p>}
        <div className="flex flex-wrap justify-between gap-2">
          <Button variant="secondary" disabled={busy} onClick={() => setRefresh(n => n + 1)}>
            <RefreshCw size={16} /> Cập nhật trạng thái
          </Button>
          <Button variant="ghost" onClick={onLogin}>Đến trang đăng nhập</Button>
        </div>
      </section>
    </main>
  )
}
