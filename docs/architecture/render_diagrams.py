from pathlib import Path
from html import escape
from PIL import Image, ImageDraw, ImageFont
out=Path('docs/architecture')
class Slide:
 def __init__(self,title,sub):
  self.im=Image.new('RGB',(1600,900),'#F5F8FD'); self.d=ImageDraw.Draw(self.im); self.svg=['<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="900" viewBox="0 0 1600 900">','<rect width="1600" height="900" fill="#F5F8FD"/>']
  self.rect(0,0,1600,110,'#122C49',r=0);self.text(48,20,'WAREMAP  /  '+title,34,'#FFFFFF',True);self.text(48,70,sub,20,'#BCD3F2')
 def rect(self,x,y,w,h,fill='#FFFFFF',stroke=None,r=16):
  self.d.rounded_rectangle((x,y,x+w,y+h),radius=r,fill=fill,outline=stroke,width=2)
  self.svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke or "none"}" stroke-width="2"/>')
 def text(self,x,y,t,size=24,color='#19334E',bold=False):
  font=ImageFont.truetype('C:/Windows/Fonts/'+('arialbd.ttf' if bold else 'arial.ttf'),size)
  self.d.text((x,y),t,font=font,fill=color)
  self.svg.append(f'<text x="{x}" y="{y}" dominant-baseline="text-before-edge" font-family="Arial, sans-serif" font-size="{size}" font-weight="{700 if bold else 400}" fill="{color}">{escape(t)}</text>')
 def arrow(self,x1,y1,x2,y2):
  import math
  col='#6F8BAA'; self.d.line((x1,y1,x2,y2),fill=col,width=3)
  a=math.atan2(y2-y1,x2-x1);pts=[(x2,y2),(x2-13*math.cos(a-.45),y2-13*math.sin(a-.45)),(x2-13*math.cos(a+.45),y2-13*math.sin(a+.45))]
  self.d.polygon(pts,fill=col);self.svg.append(f'<path d="M{x1},{y1} L{x2},{y2}" stroke="{col}" stroke-width="3"/><polygon points="'+ ' '.join(f'{x},{y}' for x,y in pts)+f'" fill="{col}"/>')
 def save(self,name):
  self.im.save(out/(name+'.png'));(out/(name+'.svg')).write_text('\n'.join(self.svg+['</svg>']),encoding='utf-8')
s=Slide('CÁC TẦNG CÔNG NGHỆ','Kiến trúc bản demo hiện tại • xử lý nghiệp vụ và hiển thị tại trình duyệt')
rows=[('05','GIAO DIỆN & TRÌNH BÀY','React 19 · TypeScript · Tailwind CSS 4 · Lucide React','Trang chủ · hai phân hệ · màn hình vận hành · giao diện theo vai trò'),('04','TRỰC QUAN 3D & MÃ QR','Three.js · React Three Fiber · Drei · qrcode · jsQR','Bản đồ và thiết kế kho 3D · tạo QR · đọc QR từ ảnh / camera được hỗ trợ'),('03','NGHIỆP VỤ & TRẠNG THÁI','TypeScript · React Context · React Hooks','Tồn kho · lô / hạn dùng · FEFO · nhập kệ · chuyển kho · phân quyền demo'),('02','DỮ LIỆU TRÊN THIẾT BỊ','LocalStorage · JSON · dữ liệu mẫu theo ngành hàng','Lưu tại từng trình duyệt · chưa có cơ sở dữ liệu tập trung hoặc đồng bộ'),('01','CÔNG CỤ & HẠ TẦNG','Vite 8 · npm · Git / GitHub · GitHub Actions · GitHub Pages','Biên dịch thành HTML / CSS / JavaScript · triển khai website tĩnh qua HTTPS')]
for i,(n,t,tech,desc) in enumerate(rows):
 y=135+i*130;s.rect(48,y,1504,113,stroke='#D9E4F2');s.rect(48,y,105,113,'#0B57C7');s.text(77,y+34,n,34,'#FFFFFF',True);s.text(179,y+13,t,24,bold=True);s.text(179,y+48,tech,23,'#0B57C7');s.text(179,y+80,desc,20,'#58708B')
s.text(50,808,'PHẠM VI HIỆN TẠI',19,'#0B57C7',True);s.text(50,839,'Chưa có backend / API nghiệp vụ, đăng nhập thật, thanh toán hay kết nối POS / Zalo thực tế.',22)
s.save('01-technology-layers')
s=Slide('HẠ TẦNG HỆ THỐNG TRIỂN KHAI','Luồng phát hành website và nơi thực thi ứng dụng • GitHub Pages')
s.text(48,134,'A. PHÁT TRIỂN & TRIỂN KHAI',22,'#0B57C7',True)
cards=[(48,310,'MÁY LẬP TRÌNH',['React + TypeScript','Vite dev server','localhost:8443']),(417,340,'GITHUB REPOSITORY',['DucHM2410 / WAREMAP','Push hoặc merge vào main','Kích hoạt workflow deploy']),(816,340,'GITHUB ACTIONS',['Ubuntu runner · Node.js 22','npm ci → tsc → Vite build','Xuất thư mục dist/']),(1215,337,'GITHUB PAGES',['Nhận artifact từ Actions','Phục vụ HTML / CSS / JS','Website công khai qua HTTPS'])]
for x,w,t,lines in cards:
 s.rect(x,177,w,180,stroke='#CBDDF3');s.text(x+20,196,t,22,bold=True)
 for j,l in enumerate(lines):s.text(x+20,238+j*32,l,19,'#58708B')
for x1,x2 in [(358,417),(757,816),(1156,1215)]:s.arrow(x1,265,x2,265)
s.text(48,392,'B. NGƯỜI DÙNG TRUY CẬP & THAO TÁC',22,'#0B57C7',True)
s.rect(48,434,1015,287,stroke='#CBDDF3');s.text(72,455,'TRÌNH DUYỆT CỦA NGƯỜI DÙNG',26,bold=True);s.text(72,495,'Tải ứng dụng từ GitHub Pages rồi chạy trực tiếp trên thiết bị.',21,'#58708B')
s.rect(72,544,450,145,'#EAF2FF');s.text(92,560,'Ứng dụng React',24,'#0B57C7',True);s.text(92,600,'Giao diện · nghiệp vụ · phân quyền demo',19);s.text(92,635,'Kho 3D (WebGL) · QR · biểu đồ',19)
s.rect(581,544,458,145,'#EAF2FF');s.text(601,560,'LocalStorage của trình duyệt',23,'#0B57C7',True);s.text(601,600,'Sản phẩm · lô · vị trí · phiếu chuyển',19);s.text(601,635,'Dữ liệu thay đổi lưu riêng tại thiết bị',19);s.arrow(522,612,581,612);s.arrow(1383,357,1383,481);s.arrow(1383,481,1063,481)
s.rect(1100,544,452,177,'#FFF6E8',stroke='#EAD6AF');s.text(1122,560,'PHẠM VI MÔ PHỎNG',23,'#95601D',True)
for j,l in enumerate(['Chưa có backend / database tập trung','Chưa đồng bộ dữ liệu giữa thiết bị','POS · Zalo OA · thanh toán chưa tích hợp']):s.text(1122,604+j*30,l,18,'#795D3A')
s.rect(48,759,1504,92,'#122C49');s.text(72,774,'ĐỊA CHỈ DEMO CỦA NHÓM',18,'#BCD3F2',True);s.text(72,806,'https://duchm2410.github.io/WAREMAP/',27,'#FFFFFF',True)
s.save('02-deployment-infrastructure')
