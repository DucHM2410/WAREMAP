import { useEffect, useEffectEvent, useState } from "react"
import { LogOut, RefreshCw, Warehouse } from "lucide-react"
import { Brand, Button } from "../../app/ui"
import { ApiError, apiGet, apiPostForm } from "../../shared/api/client"
import StaffDirectory, { staffRoleNames } from "../account/StaffDirectory"

const roleNames = {
  OWNER: "Chủ doanh nghiệp",
  ...staffRoleNames,
}

type WarehouseAccess = {
  orgId: string
  orgName: string
  warehouseId: string
  warehouseName: string
  roleCode: keyof typeof roleNames
  canWrite: boolean
  canApprove: boolean
}

type Profile = {
  userId: string
  email: string
  warehouses: WarehouseAccess[]
  managedOrganizations: { orgId: string; orgName: string }[]
}

export default function WarehouseAccessScreen({ onExit }: { onExit: (expired: boolean) => void }) {
  const [profile, setProfile] = useState<Profile | null>(null)
  const [message, setMessage] = useState("")
  const [revision, setRevision] = useState(0)
  const [signingOut, setSigningOut] = useState(false)
  const [organization, setOrganization] = useState("")
  const [staffOpen, setStaffOpen] = useState(false)
  const managed = profile?.managedOrganizations ?? []
  const selectedOrg = managed.find(item => item.orgId === organization) ?? managed[0]
  const selectedWarehouses = profile?.warehouses.filter(w => w.orgId === selectedOrg?.orgId) ?? []
  const expired = useEffectEvent(() => onExit(true))

  useEffect(() => {
    const controller = new AbortController()
    const refresh = () => setRevision(value => value + 1)
    window.addEventListener("focus", refresh)
    setMessage("")
    apiGet<Profile>("/me", { signal: controller.signal })
      .then(({ data }) => {
        if (!controller.signal.aborted) setProfile(data)
      })
      .catch(error => {
        if (controller.signal.aborted) return
        if (error instanceof ApiError && error.problem.status === 401) {
          expired()
          return
        }
        setProfile(null)
        setMessage("Chưa tải được quyền truy cập. Hãy thử lại.")
      })
    return () => {
      controller.abort()
      window.removeEventListener("focus", refresh)
    }
  }, [revision])

  async function signOut() {
    setSigningOut(true)
    try {
      await apiPostForm("/auth/logout")
      onExit(false)
    } catch {
      setMessage("Chưa thể đăng xuất. Hãy kiểm tra kết nối và thử lại.")
      setSigningOut(false)
    }
  }

  return (
    <main id="main-content" className="min-h-screen bg-slate-50 px-5 py-8 text-slate-900">
      <div className="mx-auto max-w-3xl">
        <header className="flex items-center justify-between gap-3 border-b border-slate-200 pb-5">
          <Brand />
          <Button variant="ghost" onClick={signOut} disabled={signingOut}>
            <LogOut size={16} /> Đăng xuất
          </Button>
        </header>
        {selectedOrg && (
          <nav className="tabs mt-6 w-fit max-w-full flex-wrap" aria-label="Quản lý doanh nghiệp">
            <button className={!staffOpen ? "active" : ""} aria-pressed={!staffOpen} onClick={() => setStaffOpen(false)}>Kho của tôi</button>
            <button className={staffOpen ? "active" : ""} aria-pressed={staffOpen} onClick={() => setStaffOpen(true)}>Nhân viên</button>
          </nav>
        )}
        <div className="my-7 flex flex-wrap items-center justify-between gap-4">
          <div>
            <h1 className="text-2xl font-semibold">{staffOpen && selectedOrg ? selectedOrg.orgName : "Quyền truy cập kho"}</h1>
            <p className="mt-1 break-all text-sm text-slate-600">{profile?.email}</p>
          </div>
          {staffOpen && selectedOrg ? (managed.length > 1 && (
            <select aria-label="Doanh nghiệp" value={selectedOrg.orgId} onChange={e => setOrganization(e.target.value)}>
              {managed.map(org => <option key={org.orgId} value={org.orgId}>{org.orgName}</option>)}
            </select>
          )) : <Button variant="secondary" onClick={() => setRevision(value => value + 1)} disabled={signingOut}>
            <RefreshCw size={16} /> Tải lại quyền
          </Button>}
        </div>
        {message && <p role="alert" className="mb-4 text-red-800">{message}</p>}
        {!profile && !message && <p role="status">Đang kiểm tra quyền…</p>}
        {staffOpen && selectedOrg ? (
          <StaffDirectory key={selectedOrg.orgId} orgId={selectedOrg.orgId}
            warehouses={selectedWarehouses} onExpired={() => onExit(true)} />
        ) : (
          <ul className="grid gap-3">
            {profile?.warehouses.length === 0 && <li>Tài khoản chưa được cấp quyền tại kho nào.</li>}
            {profile?.warehouses.map(warehouse => (
              <li key={warehouse.warehouseId} className="flex flex-wrap items-center gap-4 rounded-xl border border-slate-200 bg-white p-5">
                <Warehouse size={24} className="text-teal-800" />
                <div className="min-w-0 flex-1 basis-44">
                  <p className="text-sm text-slate-600">{warehouse.orgName}</p>
                  <h2 className="font-semibold">{warehouse.warehouseName}</h2>
                </div>
                <div>
                  <p className="font-medium">{roleNames[warehouse.roleCode]}</p>
                  <p className="text-sm text-teal-800">
                    {warehouse.canApprove ? "Xem, ghi và duyệt" : warehouse.canWrite ? "Xem và ghi" : "Chỉ xem"}
                  </p>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>
    </main>
  )
}
