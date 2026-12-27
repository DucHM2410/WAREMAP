import { useState } from "react"
import { Baby, Check, Pencil, Sparkles } from "lucide-react"
import { Button } from "../../app/ui"
import { ApiError, apiNoContent } from "../../shared/api/client"
import { INDUSTRIES, type Industry } from "../../shared/config/industries"
import { PlanSummary, type Grant } from "../auth/registration"

export type OrganizationSettings = {
  orgId: string
  orgName: string
  industryCode: Industry | null
  revision: string
}

type Props = {
  settings: OrganizationSettings
  ownerPlan?: Grant
  onSaved: () => void
  onExpired: () => void
}

export default function OrganizationIndustry({ settings, ownerPlan, onSaved, onExpired }: Props) {
  const { orgId, orgName, industryCode, revision } = settings
  const [editing, setEditing] = useState(!industryCode)
  const [choice, setChoice] = useState<Industry | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState("")
  const current = industryCode && INDUSTRIES[industryCode]

  async function save(form: HTMLFormElement) {
    if (!ownerPlan || !choice || busy) return
    const reason = new FormData(form).get("reason")
    setBusy(true)
    setError("")
    try {
      await apiNoContent(`/organizations/${orgId}/industry`, "PUT", {
        revision, industryCode: choice, reason,
      })
      onSaved()
    } catch (err) {
      if (err instanceof ApiError && err.problem.status === 401) onExpired()
      else setError((err as Error).message)
      setBusy(false)
    }
  }

  return (
    <section aria-label={orgName} className="min-w-0 rounded-xl border border-teal-200 bg-white p-5">
      <h2 className="break-words text-lg font-semibold">{orgName}{ownerPlan && " · Chủ doanh"}</h2>
      {ownerPlan && <PlanSummary grant={ownerPlan} />}
      {industryCode && <div className="mt-4 flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-semibold">Ngành hàng · {current?.label ?? industryCode}</h3>
        {ownerPlan && !editing && (
          <Button variant="ghost" onClick={() => setEditing(true)}><Pencil size={15} /> Đổi ngành</Button>
        )}
      </div>}
      {current && !editing && <>
        <p className="mt-2 text-sm text-slate-600">Danh mục gợi ý</p>
        <ul className="mt-2 flex flex-wrap gap-2">
          {current.sampleCategories.map(name => (
            <li key={name} className="rounded-lg bg-teal-50 px-3 py-1 text-sm text-teal-900">{name}</li>
          ))}
        </ul>
      </>}
      {!industryCode && !ownerPlan && <p className="mt-3 text-sm">Chờ Chủ doanh xác nhận ngành hàng.</p>}
      {ownerPlan && editing && (
        <form className="mt-4 grid gap-4" onSubmit={e => { e.preventDefault(); void save(e.currentTarget) }}>
          <fieldset disabled={busy}>
            <legend className="font-semibold">{industryCode ? "Chọn ngành mới" : "Chọn ngành hàng cho doanh nghiệp"}</legend>
            <div className="mt-3 grid gap-3 sm:grid-cols-2">
              {Object.values(INDUSTRIES).map(item => {
                const Icon = item.id === "mom-baby" ? Baby : Sparkles
                const selected = choice === item.id
                return (
                  <label key={item.id} className={`relative flex cursor-pointer items-start gap-3 rounded-xl border p-4 focus-within:ring-2 focus-within:ring-teal-700 ${selected ? "border-teal-700 bg-teal-50" : "border-slate-200"}`}>
                    <input className="sr-only" type="radio" name="industry" value={item.id}
                      checked={selected} disabled={industryCode === item.id} onChange={() => setChoice(item.id)} />
                    <Icon className="shrink-0 text-teal-800" size={22} />
                    <span>
                      <strong>{item.shortLabel}</strong>
                      {industryCode === item.id && <span className="ml-2 text-sm">Đang dùng</span>}
                      <span className="mt-1 block text-sm leading-6 text-slate-600">{item.sampleCategories.join(" · ")}</span>
                    </span>
                    {selected && <Check size={18} className="ml-auto shrink-0 text-teal-800" />}
                  </label>
                )
              })}
            </div>
          </fieldset>
          {industryCode && <label className="field">Lý do đổi ngành
            <textarea name="reason" maxLength={500} required disabled={busy} rows={2} />
          </label>}
          <p className="text-sm text-slate-600">Mọi thành viên sẽ thấy danh mục gợi ý theo ngành đã chọn. Dữ liệu kho hiện có được giữ nguyên.</p>
          {error && <p role="alert" className="callout danger">{error}</p>}
          <div className="flex flex-wrap justify-end gap-2">
            {industryCode && <Button variant="secondary" disabled={busy} onClick={() => {
              setEditing(false)
              setChoice(null)
              setError("")
            }}>Hủy</Button>}
            <Button type="submit" disabled={!choice || busy}>
              {busy ? "Đang lưu…" : industryCode ? "Xác nhận đổi ngành" : "Xác nhận ngành hàng"}
            </Button>
          </div>
        </form>
      )}
    </section>
  )
}
