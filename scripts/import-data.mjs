import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createClient } from '@supabase/supabase-js';

const here = path.dirname(fileURLToPath(import.meta.url));
const dataPath = path.join(here, '..', 'data', 'business-data.json');
const raw = JSON.parse(fs.readFileSync(dataPath, 'utf8'));
const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !key) {
  console.error('Isi NEXT_PUBLIC_SUPABASE_URL dan SUPABASE_SERVICE_ROLE_KEY terlebih dahulu.');
  process.exit(1);
}
const supabase = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

function bool(v, fallback = false) {
  if (v === true || String(v).toUpperCase() === 'TRUE') return true;
  if (v === false || String(v).toUpperCase() === 'FALSE') return false;
  return fallback;
}
function num(v, fallback = 0) {
  if (v === null || v === undefined || v === '') return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? Math.trunc(n) : fallback;
}
function txt(v) { return v === null || v === undefined ? null : String(v); }
async function upsert(table, rows, conflict) {
  if (!rows.length) return;
  for (let i = 0; i < rows.length; i += 250) {
    const batch = rows.slice(i, i + 250);
    const { error } = await supabase.from(table).upsert(batch, { onConflict: conflict });
    if (error) throw new Error(`${table}: ${error.message}`);
  }
  console.log(`OK ${table}: ${rows.length} baris`);
}

const products = (raw.Products ?? []).map(r => ({
  id: txt(r.ProductID), name: txt(r.Name) ?? '', category: txt(r.Category), price: num(r.Price),
  unit: txt(r.Unit) ?? 'pcs', stock: num(r.Stock), sold_count: num(r.SoldCount),
  description: txt(r.Description), image_seed: txt(r.ImageSeed), active: bool(r.Active, true),
  deleted: bool(r.Deleted), sort_order: num(r.SortOrder), created_at: txt(r.CreatedAt), updated_at: txt(r.UpdatedAt),
}));
const orders = (raw.Orders ?? []).map(r => ({
  id: txt(r.OrderID), order_no: txt(r.OrderNo) ?? '', order_date: txt(r.OrderDate), created_at: txt(r.CreatedAt),
  buyer_name: txt(r.BuyerName), payment_method: txt(r.PaymentMethod) ?? 'TUNAI',
  order_status: txt(r.OrderStatus) ?? 'BARU', total: num(r.Total), note: txt(r.Note),
  cancelled_at: txt(r.CancelledAt), updated_at: txt(r.UpdatedAt),
}));
const details = (raw.OrderDetails ?? []).map(r => ({
  id: txt(r.DetailID), order_id: txt(r.OrderID), product_id: txt(r.ProductID),
  product_name: txt(r.ProductName) ?? '', qty: num(r.Qty), unit_price: num(r.UnitPrice), subtotal: num(r.Subtotal),
}));
const mutations = (raw.StockMutations ?? []).map(r => ({
  id: txt(r.MutationID), timestamp: txt(r.Timestamp), product_id: txt(r.ProductID), product_name: txt(r.ProductName),
  type: txt(r.Type) ?? 'MASUK', amount: num(r.Amount), reason: txt(r.Reason), note: txt(r.Note), ref_id: txt(r.RefID),
}));
const shifts = (raw.Shifts ?? []).map(r => ({
  id: txt(r.ShiftID), name: txt(r.Name), cashier: txt(r.Cashier), start_time: txt(r.StartTime), end_time: txt(r.EndTime),
  modal_awal: num(r.ModalAwal), status: txt(r.Status) ?? 'SELESAI', omzet: num(r.Omzet),
  trx_count: num(r.TrxCount), selisih_kas: num(r.SelisihKas),
}));
const settings = (raw.Settings ?? []).map(r => ({ key: txt(r.Key), value: txt(r.Value) }));
const menu = (raw.menu ?? []).map(r => ({
  kode_menu: txt(r.KodeMenu), nama_produk: txt(r.NamaProduk), harga: Number(r.Harga ?? 0),
  stok: Number(r.Stok ?? 0), kategori: txt(r.Kategori), foto: txt(r.Foto),
}));
const legacyPesanan = (raw.pesanan ?? []).map((r, i) => ({
  row_no: i + 2, id_order: txt(r.IDOrder), tanggal: txt(r.Tanggal), nama_pembeli: txt(r.NamaPembeli),
  produk_dipesan: txt(r.ProdukDipesan), jumlah: txt(r.Jumlah), total_harga: txt(r.TotalHarga), status_bayar: txt(r.StatusBayar),
}));
const legacyLaporan = (raw.laporan ?? []).map((r, i) => ({
  row_no: i + 2, keterangan: txt(r.Keterangan), total: txt(r.Total),
}));

// Parents first to satisfy the order_details foreign key. Re-running is safe (upsert by original IDs).
await upsert('products', products, 'id');
await upsert('orders', orders, 'id');
await upsert('order_details', details, 'id');
await upsert('stock_mutations', mutations, 'id');
await upsert('shifts', shifts, 'id');
await upsert('settings', settings, 'key');
await upsert('menu_catalog', menu, 'kode_menu');
await upsert('legacy_pesanan', legacyPesanan, 'row_no');
await upsert('legacy_laporan', legacyLaporan, 'row_no');

const tables = ['products','orders','order_details','stock_mutations','shifts','settings','menu_catalog','legacy_pesanan','legacy_laporan'];
const counts = {};
for (const table of tables) {
  const { count, error } = await supabase.from(table).select('*', { count: 'exact', head: true });
  if (error) throw new Error(`Verifikasi ${table}: ${error.message}`);
  counts[table] = count ?? 0;
}
console.log('\nVerifikasi jumlah baris setelah impor:');
console.table(counts);
