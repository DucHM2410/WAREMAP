import { useEffect, useState } from "react"
import { Brand, Button } from "../../app/ui"
import { ApiError, apiNoContent, apiPost } from "../../shared/api/client"

type InviteInfo = { email: string; orgName: string; existing: boolean }

export default function AcceptInvitation({ token, onLogin }: { token: string; onLogin: () => void }) {
  const [info, setInfo] = useState<InviteInfo>()
  const [message, setMessage] = useState("")
  const [busy, setBusy] = useState(false)
  const [accepted, setAccepted] = useState(false)

  useEffect(() => {
    let active = true
    apiPost<InviteInfo>("/invitations/preview", { token })
      .then(({ data }) => { if (active) setInfo(data) })
      .catch(error => { if (active) setMessage(error.message) })
    return () => { active = false }
  }, [token])

  async function accept(form: HTMLFormElement) {
    if (busy || !info) return
    const values = new FormData(form)
    const password = values.get("password")
    if (!info.existing && password !== values.get("confirmation")) {
      setMessage("Hai mật khẩu cần trùng nhau.")
      return
    }
    setBusy(true)
    setMessage("")
    try {
      await apiNoContent("/invitations/accept", "POST", { token, password })
      history.replaceState(null, "", location.pathname + location.search)
      setAccepted(true)
    } catch (error) {
      setMessage(error instanceof ApiError ? error.message : "Chưa thể nhận lời mời.")
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className="mx-auto max-w-lg px-5 py-12" id="main-content">
      <Brand />
      <section className="panel mt-8 grid gap-5 p-6">
        <h1>{accepted ? "Đã nhận lời mời" : "Lời mời tham gia"}</h1>
        {info && <p className="break-words"><strong>{info.orgName}</strong> · {info.email}</p>}
        {message && <p className="callout danger" role="alert">{message}</p>}
        {!info && !message && <p role="status">Đang kiểm tra lời mời…</p>}
        {info && !accepted && (
          <form onSubmit={event => { event.preventDefault(); void accept(event.currentTarget) }}>
            <label className="field">
              {info.existing ? "Mật khẩu tài khoản hiện tại" : "Tạo mật khẩu (ít nhất 12 ký tự)"}
              <input type="password" name="password" required minLength={info.existing ? 1 : 12} maxLength={256}
                autoComplete={info.existing ? "current-password" : "new-password"} />
            </label>
            {!info.existing && (
              <label className="field">Nhập lại mật khẩu
                <input type="password" name="confirmation" required autoComplete="new-password" />
              </label>
            )}
            <Button type="submit" disabled={busy}>{busy ? "Đang xác nhận…" : "Nhận lời mời"}</Button>
          </form>
        )}
        <Button variant={accepted ? "primary" : "ghost"} onClick={onLogin} disabled={busy}>Đến trang đăng nhập</Button>
      </section>
    </main>
  )
}
