import { useState } from "react"
import { Copy, Check } from "lucide-react"
import { Button } from "../../app/ui"

export const statuses = {
  PENDING: "Chờ duyệt",
  NEEDS_INFO: "Cần bổ sung",
  APPROVED: "Đã duyệt",
  REJECTED: "Đã từ chối",
}
export type Status = keyof typeof statuses
export const plans = { free: "Dùng thử", single: "Đơn lẻ", chain: "Chuỗi" }
export type Plan = keyof typeof plans
export type Grant = {
  planCode: Plan | null
  warehouseLimit: number | null
  staffLimit: number | null
  endsAt: string | null
}

export function PlanSummary({ grant }: { grant: Grant }) {
  if (!grant.planCode || !grant.endsAt) return null
  return <p className="text-sm text-teal-800">
    Gói {plans[grant.planCode] ?? grant.planCode} · {grant.warehouseLimit} kho · {grant.staffLimit} nhân viên ngoài Chủ doanh
    {" · "}Đến {new Date(grant.endsAt).toLocaleString("vi-VN")}
  </p>
}

export function PrivateLink({ label, url }: { label: string; url: string }) {
  const [message, setMessage] = useState("")
  return (
    <div className="grid gap-2">
      <label className="field">{label}
        <input readOnly value={url} onFocus={e => e.target.select()} />
      </label>
      <div className="flex flex-wrap items-center gap-2">
        <Button variant="secondary" onClick={async () => {
          try {
            await navigator.clipboard.writeText(url)
            setMessage("Đã sao chép")
          } catch {
            setMessage("Chọn liên kết ở trên và sao chép thủ công.")
          }
        }}>
          {message === "Đã sao chép" ? <Check size={16} /> : <Copy size={16} />} Sao chép liên kết
        </Button>
        <span role="status" className="text-sm">{message}</span>
      </div>
    </div>
  )
}
