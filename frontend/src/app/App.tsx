import { lazy, Suspense, Component, useEffect, useState, type ReactNode } from "react"
import { Provider, useApp } from "./store"
import { Shell } from "./Shell"
import { canAccessScreen, publicScreens } from "./access"
import { GuestWorkspace, TrialInfo } from "../features/auth/GuestExperience"
import { Button, Empty } from "./ui"
import { IndustryProvider } from "../shared/context/IndustryContext"
import { SiteContentProvider } from "../features/site-content/SiteContentContext"
const Home = lazy(() => import("../features/public-home/PublicHomeScreen"))
const Login = lazy(() => import("../features/auth/LoginScreen"))
const WarehouseAccess = lazy(() => import("../features/auth/WarehouseAccessScreen"))
const AcceptInvitation = lazy(() => import("../features/auth/AcceptInvitation"))
const Request = lazy(() =>
  import("../features/auth/LoginScreen").then((m) => ({
    default: m.RequestAccess,
  })),
)
const IndustryPickerPage = lazy(
  () => import("../features/industry-picker/IndustryPickerScreen"),
)
const Dashboard = lazy(() => import("../features/dashboard/DashboardScreen"))
const Builder = lazy(() => import("../features/builder/BuilderScreen"))
const Inventory = lazy(() => import("../features/inventory/InventoryScreen"))
const Batches = lazy(() => import("../features/batches/BatchesScreen"))
const Transit = lazy(() => import("../features/in-transit/InTransitScreen"))
const Alerts = lazy(() => import("../features/fefo-alerts/FefoAlertsScreen"))
const Putaway = lazy(() => import("../features/putaway/PutawayScreen"))
const Scanner = lazy(() => import("../features/scanner/MobileScannerScreen"))
const Reports = lazy(() => import("../features/roi/RoiDashboardScreen"))
const Account = lazy(() => import("../features/account/AccountRbacScreen"))
const Settings = lazy(() => import("../features/settings/SettingsScreen"))
const Admin = lazy(() => import("../features/account/AdminScreen"))
const WebsiteEditor = lazy(() => import("../features/site-content/HomepageEditorScreen"))
class Boundary extends Component<{ children: ReactNode }, { error: boolean }> {
  state = { error: false }
  static getDerivedStateFromError() {
    return { error: true }
  }
  render() {
    return this.state.error ? (
      <Empty
        title="Không thể mở nội dung này"
        action={
          <Button onClick={() => window.location.reload()}>
            Tải lại trang
          </Button>
        }
      >
        Thử tải lại để tiếp tục. Dữ liệu đã lưu vẫn nằm trên trình duyệt này.
      </Empty>
    ) : (
      this.props.children
    )
  }
}
const RegistrationStatus = lazy(() => import("../features/auth/RegistrationStatus"))

function receiptFromUrl() {
  return new URLSearchParams(location.hash.slice(1)).get("registration")
}

function invitationFromUrl() {
  return new URLSearchParams(location.hash.slice(1)).get("invite")
}

function Routes() {
  const { screen, role, accessMode, go, industryConfirmed, logout, notify } = useApp()
  const [showAccess, setShowAccess] = useState(() => location.hash === "#my-warehouses")
  const [receipt, setReceipt] = useState(receiptFromUrl)
  const [invite, setInvite] = useState(invitationFromUrl)
  useEffect(() => {
    const readInvitation = () => {
      setInvite(invitationFromUrl())
      setReceipt(receiptFromUrl())
    }
    window.addEventListener("hashchange", readInvitation)
    return () => window.removeEventListener("hashchange", readInvitation)
  }, [])
  function enterSession() {
    history.replaceState(null, "", "#my-warehouses")
    setShowAccess(true)
  }
  function exitSession(expired: boolean) {
    history.replaceState(null, "", location.pathname + location.search)
    setShowAccess(false)
    setInvite(null)
    setReceipt(null)
    logout()
    if (expired) notify("Phiên đã hết hạn hoặc tài khoản đã bị khóa. Vui lòng đăng nhập lại.")
  }
  if (invite) {
    return (
      <Suspense fallback={<div className="empty" role="status">Đang mở lời mời…</div>}>
        <AcceptInvitation key={invite} token={invite} onLogin={() => exitSession(false)} />
      </Suspense>
    )
  }
  if (receipt) {
    return (
      <Suspense fallback={<div className="empty" role="status">Đang tra cứu hồ sơ…</div>}>
        <RegistrationStatus key={receipt} token={receipt} onLogin={() => exitSession(false)} />
      </Suspense>
    )
  }
  if (showAccess) {
    return (
      <Suspense fallback={<div className="empty" role="status">Đang mở tài khoản…</div>}>
        <WarehouseAccess onExit={exitSession} />
      </Suspense>
    )
  }
  if (accessMode === "authenticated" && role !== "platform" && !industryConfirmed && !publicScreens.includes(screen)) {
    return role === "owner" ? (
      <Suspense fallback={<div className="empty">Đang mở thiết lập…</div>}><IndustryPickerPage /></Suspense>
    ) : (
      <div className="empty">
        <h1>Chờ Chủ doanh thiết lập phân hệ</h1>
        <p>Chủ doanh cần chọn Mẹ &amp; Bé hoặc Mỹ phẩm trước khi các tài khoản cùng sử dụng doanh nghiệp.</p>
        <Button onClick={logout}>Đăng xuất / Đổi tài khoản</Button>
      </div>
    )
  }
  const views = {
    home: <Home />,
    "trial-info": <TrialInfo />,
    login: <Login onSignedIn={enterSession} />,
    request: <Request />,
    "industry-picker": <IndustryPickerPage />,
    dashboard: <Dashboard />,
    builder: <Builder />,
    warehouse: <Builder />,
    inventory: <Inventory />,
    batches: <Batches />,
    mobile: <Transit />,
    onboarding: <Alerts />,
    scanner: <Scanner />,
    putaway: <Putaway />,
    roi: <Reports />,
    account: <Account />,
    settings: <Settings />,
    admin: <Admin />,
    "website-editor": <WebsiteEditor />,
  }
  const denied = !canAccessScreen(accessMode, role, screen)
  const content = (
    <Boundary key={screen}>
      <Suspense
        fallback={
          <div className="empty" role="status">
            Đang mở WareMap System…
          </div>
        }
      >
        {denied ? (
          <Empty
            title="Chức năng dành cho vai trò khác"
            action={
              <Button onClick={() => go("dashboard")}>Về Tổng quan</Button>
            }
          >
            Đăng nhập bằng tài khoản được cấp quyền để sử dụng chức năng này.
          </Empty>
        ) : (
          views[screen]
        )}
      </Suspense>
    </Boundary>
  )
  return publicScreens.includes(screen) || screen === "industry-picker" ? (
    content
  ) : (
    accessMode === "authenticated" ? <Shell>{content}</Shell> : <GuestWorkspace>{content}</GuestWorkspace>
  )
}
export default function App() {
  return (
    <IndustryProvider>
      <SiteContentProvider>
      <Provider>
        <a className="skip-link" href="#main-content">
          Đến nội dung chính
        </a>
        <Routes />
      </Provider>
      </SiteContentProvider>
    </IndustryProvider>
  )
}
