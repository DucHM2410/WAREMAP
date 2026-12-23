import { useEffect, useEffectEvent, useState } from "react"
import { Copy, LockKeyhole, Mail, Pencil, RefreshCw, UnlockKeyhole, UserPlus } from "lucide-react"
import { Badge, Button, Empty, Modal } from "../../app/ui"
import { ApiError, apiGet, apiNoContent, apiPost, type PageResponse } from "../../shared/api/client"

export const staffRoleNames = {
  MANAGER: "Quản lý kho",
  STAFF: "Nhân viên kho",
  SALES: "Nhân viên bán hàng",
}

type Role = keyof typeof staffRoleNames
type Roles = Record<string, Role>
type Member = {
  id: string
  email: string
  status: "ACTIVE" | "INACTIVE" | "PENDING"
  roles: Roles | null
  revision: string | null
  expiresAt: string | null
}
type Editor =
  | { kind: "invite" }
  | { kind: "roles" | "status" | "revoke"; member: Member }
  | { kind: "link"; url: string; email: string }

type Props = {
  orgId: string
  warehouses: { warehouseId: string; warehouseName: string }[]
  onExpired: () => void
}

export default function StaffDirectory({ orgId, warehouses, onExpired }: Props) {
  const path = `/organizations/${orgId}/staff` as const
  const [page, setPage] = useState(1)
  const [directory, setDirectory] = useState<PageResponse<Member>>()
  const [refresh, setRefresh] = useState(0)
  const [editor, setEditor] = useState<Editor>()
  const [roles, setRoles] = useState<Roles>({})
  const [email, setEmail] = useState("")
  const [loadError, setLoadError] = useState("")
  const [error, setError] = useState("")
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)
  const expired = useEffectEvent(onExpired)

  useEffect(() => {
    const reload = () => setRefresh(n => n + 1)
    window.addEventListener("focus", reload)
    return () => window.removeEventListener("focus", reload)
  }, [])

  useEffect(() => {
    const controller = new AbortController()
    setLoadError("")
    apiGet<PageResponse<Member>>(`${path}?page=${page}`, { signal: controller.signal })
      .then(({ data }) => {
        if (controller.signal.aborted) return
        if (page > 1 && data.items.length === 0) {
          setPage(Math.max(1, data.totalPages))
          return
        }
        setDirectory(data)
      })
      .catch(reason => {
        if (controller.signal.aborted) return
        setDirectory(undefined)
        if (reason instanceof ApiError && reason.problem.status === 401) expired()
        else setLoadError(reason.message)
      })
    return () => controller.abort()
  }, [path, page, refresh])

  function open(next: Editor) {
    setEditor(next)
    setEmail("")
    setRoles(next.kind === "roles" ? next.member.roles ?? {} : {})
    setError("")
    setNotice("")
  }

  function setRole(id: string, role: Role | "") {
    const next = { ...roles }
    if (role) next[id] = role
    else delete next[id]
    setRoles(next)
  }

  async function save() {
    if (!editor || busy || editor.kind === "link") return
    setBusy(true)
    setError("")
    try {
      if (editor.kind === "invite") {
        const { data } = await apiPost<{ token: string }>(`${path}/invitations`, { email: email.trim(), roles })
        const url = new URL(location.pathname, location.origin)
        url.hash = "invite=" + data.token
        open({ kind: "link", email: email.trim(), url: url.href })
        setPage(1)
      } else {
        const { member, kind } = editor
        if (kind === "revoke") {
          await apiNoContent(`${path}/invitations/${member.id}`, "DELETE")
          setNotice("Đã thu hồi lời mời.")
        } else {
          const enabled = member.status === "INACTIVE"
          const payload = kind === "roles" ? { roles } : { enabled }
          await apiNoContent(`${path}/${member.id}/${kind}`, "PUT", { revision: member.revision, ...payload })
          setNotice(kind === "roles" ? "Đã cập nhật quyền kho." : enabled ? "Đã mở khóa tài khoản." : "Đã khóa tài khoản.")
        }
        setEditor(undefined)
      }
      setRefresh(n => n + 1)
    } catch (reason) {
      if (reason instanceof ApiError && reason.problem.status === 401) return onExpired()
      setError(reason instanceof ApiError ? reason.message : "Chưa lưu được thay đổi.")
      setRefresh(n => n + 1)
    } finally {
      setBusy(false)
    }
  }

  const isLock = editor?.kind === "status" && editor.member.status === "ACTIVE"
  const action = {
    invite: "Tạo lời mời",
    roles: "Lưu quyền",
    revoke: "Thu hồi lời mời",
    status: isLock ? "Khóa tài khoản" : "Mở khóa tài khoản",
  }
  const siteNames = new Map(warehouses.map(w => [w.warehouseId, w.warehouseName]))
  const statusLabels = { ACTIVE: "Đang hoạt động", INACTIVE: "Đã khóa", PENDING: "Chờ nhận lời mời" }
  const statusTones = { ACTIVE: "success", INACTIVE: "neutral", PENDING: "warning" }

  return (
    <section aria-label="Nhân viên">
      <div className="mb-5 flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-1">
          <h2>Nhân viên {directory && <span className="text-slate-500">({directory.totalItems})</span>}</h2>
          <Button variant="ghost" aria-label="Tải lại nhân viên" onClick={() => setRefresh(n => n + 1)}>
            <RefreshCw size={15} />
          </Button>
        </div>
        <Button onClick={() => open({ kind: "invite" })} disabled={!warehouses.length}>
          <UserPlus size={16} /> Mời nhân viên
        </Button>
      </div>
      {!warehouses.length && <p>Hãy tạo kho trước khi mời nhân viên.</p>}
      {notice && !editor && <p role="status" className="callout success mb-3">{notice}</p>}
      {loadError && <p role="alert" className="callout danger">{loadError}</p>}
      {!directory && !loadError && <p role="status">Đang tải nhân viên…</p>}
      {directory?.totalItems === 0 && <Empty title="Chưa có nhân viên">Mời nhân viên bằng email và chọn quyền theo kho.</Empty>}
      <ul className="grid gap-3">
        {directory?.items.map(member => (
          <li key={member.id} className="panel p-5">
            <div className="flex flex-wrap items-center gap-3">
              <strong className="break-all">{member.email}</strong>
              <Badge tone={statusTones[member.status]}>{statusLabels[member.status]}</Badge>
            </div>
            <div className="mt-3 flex flex-wrap items-end justify-between gap-3">
              <div className="grid gap-1 text-sm">
                {Object.entries(member.roles ?? {}).map(([id, role]) => (
                  <p key={id}><strong className="text-slate-800">{siteNames.get(id) ?? "Kho ngừng hoạt động"}</strong> · {staffRoleNames[role]}</p>
                ))}
                {!Object.keys(member.roles ?? {}).length && <p>Chưa cấp quyền kho</p>}
                {member.expiresAt && <p>Hết hạn lúc {new Date(member.expiresAt).toLocaleString("vi-VN")}</p>}
              </div>
              {member.status === "PENDING" ? (
                <Button variant="ghost" onClick={() => open({ kind: "revoke", member })}>Thu hồi lời mời</Button>
              ) : (
                <div className="flex flex-wrap gap-2">
                  <Button variant="secondary" onClick={() => open({ kind: "roles", member })}>
                    <Pencil size={15} /> Sửa quyền
                  </Button>
                  <Button variant={member.status === "ACTIVE" ? "danger" : "ghost"} onClick={() => open({ kind: "status", member })}>
                    {member.status === "ACTIVE" ? <><LockKeyhole size={15} /> Khóa</> : <><UnlockKeyhole size={15} /> Mở khóa</>}
                  </Button>
                </div>
              )}
            </div>
          </li>
        ))}
      </ul>
      {directory && directory.totalPages > 1 && (
        <div className="row between mt-4">
          <Button variant="secondary" disabled={page <= 1} onClick={() => setPage(page - 1)}>Trang trước</Button>
          <span>{page} / {directory.totalPages}</span>
          <Button variant="secondary" disabled={page >= directory.totalPages} onClick={() => setPage(page + 1)}>Trang sau</Button>
        </div>
      )}
      {editor?.kind === "link" && (
        <Modal title="Đã tạo lời mời" close={() => { setNotice(""); setEditor(undefined) }}>
          <div className="grid gap-4">
            <p>Gửi riêng liên kết này cho <strong className="break-all">{editor.email}</strong>. Liên kết chỉ hiển thị lần này, dùng một lần trong 72 giờ.</p>
            <input aria-label="Liên kết mời" readOnly value={editor.url} onFocus={e => e.target.select()} />
            <Button onClick={async () => {
              try {
                await navigator.clipboard.writeText(editor.url)
                setNotice("Đã sao chép liên kết.")
              } catch {
                setNotice("Chọn liên kết rồi nhấn Ctrl+C để sao chép.")
              }
            }}><Copy size={16} /> Sao chép liên kết</Button>
            {notice && <p role="status">{notice}</p>}
          </div>
        </Modal>
      )}
      {editor && editor.kind !== "link" && (
        <Modal title={editor.kind === "invite" ? "Mời nhân viên" : editor.kind === "roles" ? "Quyền theo kho" : action[editor.kind]}
          close={() => { if (!busy) setEditor(undefined) }}>
          <form onSubmit={event => { event.preventDefault(); void save() }}>
            {editor.kind === "invite" ? (
              <label className="field">Email nhân viên
                <input type="email" required maxLength={254} value={email} onChange={event => setEmail(event.target.value)} placeholder="nhanvien@congty.vn" />
              </label>
            ) : <strong className="break-all">{editor.member.email}</strong>}
            {(editor.kind === "invite" || editor.kind === "roles") && (
              <fieldset className="grid gap-4">
                <legend className="mb-2 text-sm text-slate-600">Chọn một vai trò cho mỗi kho được phép truy cập.</legend>
                {warehouses.map(warehouse => (
                  <label className="field" key={warehouse.warehouseId}>
                    {warehouse.warehouseName}
                    <select value={roles[warehouse.warehouseId] ?? ""}
                      onChange={event => setRole(warehouse.warehouseId, event.target.value as Role | "")}>
                      <option value="">Không cấp quyền</option>
                      <option value="MANAGER">Quản lý kho · Xem, ghi và duyệt</option>
                      <option value="STAFF">Nhân viên kho · Xem và ghi</option>
                      <option value="SALES">Nhân viên bán hàng · Chỉ xem</option>
                    </select>
                  </label>
                ))}
              </fieldset>
            )}
            {editor.kind === "revoke" && <p>Liên kết đã gửi sẽ hết hiệu lực ngay.</p>}
            {editor.kind === "status" && <p>{isLock
              ? "Nhân viên sẽ mất quyền tại mọi kho của doanh nghiệp này từ yêu cầu kế tiếp."
              : "Nhân viên sẽ được truy cập lại các kho theo vai trò đã lưu."}</p>}
            {error && <p role="alert" className="callout danger">{error}</p>}
            <div className="flex justify-end gap-2">
              <Button variant="ghost" onClick={() => setEditor(undefined)} disabled={busy}>Hủy</Button>
              <Button type="submit" variant={isLock || editor.kind === "revoke" ? "danger" : "primary"}
                disabled={busy || (editor.kind === "invite" && !Object.keys(roles).length)}>
                {editor.kind === "invite" && <Mail size={16} />}
                {busy ? "Đang lưu…" : action[editor.kind]}
              </Button>
            </div>
          </form>
        </Modal>
      )}
    </section>
  )
}
