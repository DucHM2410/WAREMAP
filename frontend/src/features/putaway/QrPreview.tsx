import { useEffect, useState } from "react"
import QRCode from "qrcode"
export function QrPreview({ code, label, filename }: { code: string; label: string; filename?: string }) {
  const [image, setImage] = useState<{ code: string; src: string }>()
  useEffect(() => {
    let active = true
    QRCode.toDataURL(code, { width: 360, margin: 4, errorCorrectionLevel: "M" })
      .then(src => { if (active) setImage({ code, src }) })
      .catch(() => { if (active) setImage({ code, src: "" }) })
    return () => { active = false }
  }, [code])
  const src = image?.code === code ? image.src : undefined
  const size = filename ? 220 : 150
  return (
    <figure className={filename ? "grid justify-items-center gap-4 text-center" : "putaway-qr"}>
      {src && <img src={src} width={size} height={size} alt={label} />}
      {src === "" && <p role="alert">Không thể tạo ảnh QR. Hãy thử mở lại nhãn.</p>}
      <figcaption className="min-w-0">
        {label}
        <code className="mt-1 block text-xs break-all text-slate-500">{code}</code>
      </figcaption>
      {src && <a className="button secondary" href={src}
        download={`${(filename ?? code).replace(/[^a-zA-Z0-9_-]/g, "-")}.png`}>Tải nhãn QR</a>}
    </figure>
  )
}
