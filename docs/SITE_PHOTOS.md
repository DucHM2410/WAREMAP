# Website photography

Real stock photographs used as editorial illustrations, not endorsements or
photographs of WareMap premises. Downloaded 2026-10-30 at 1200px width.
License: https://www.pexels.com/license/ (free website/commercial use).

| Asset | Source |
| --- | --- |
| warehouse-picking.jpg | https://www.pexels.com/photo/person-pulling-box-from-a-shelf-7019313/ |
| warehouse-team.jpg | https://www.pexels.com/photo/men-working-in-a-warehouse-4481258/ |
| cosmetics-shelves.jpg | https://www.pexels.com/photo/beauty-products-on-shelves-3735623/ |
| cosmetics-products.jpg | https://www.pexels.com/photo/beauty-products-on-shelves-3735654/ |
| baby-clothes.jpg | https://www.pexels.com/photo/white-and-blue-textiles-2252000/ |
| baby-feeding.jpg | https://www.pexels.com/photo/a-close-up-shot-of-a-scooped-formula-milk-powder-11501481/ |
| inventory-tablet.jpg | https://www.pexels.com/photo/employee-looking-at-an-inventory-4484047/ |
| inventory-computer.jpg | https://www.pexels.com/photo/warehouse-personnel-conducting-stock-check-operations-30824281/ |
| inventory-check.jpg | https://www.pexels.com/photo/warehouse-worker-using-tablet-for-inventory-management-38136632/ |

`waremap-3d-screen.png` is an actual browser screenshot of WareMap's read-only
sample warehouse, captured 2026-10-30. It contains sample inventory only.
The About page uses four distinct images: the product screen, barcode/tablet
inventory work, handheld stock checks, and computer-assisted packing.

Files in `frontend/src/assets/site-photos/` are bundled by Vite, including under the
GitHub Pages `/WAREMAP/` base. `sitePhotos.ts` maps them to public pages and
sections with empty CMS image fields. Custom images keep priority. CMS draft
and export formats are unchanged; hashed build URLs are never persisted.
