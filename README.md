# Pedas 7K Express — migrasi POS ke Next.js + Supabase + Vercel

Project ini memindahkan aplikasi POS lama dari Google Apps Script/Google Sheets ke Next.js, Supabase PostgreSQL, dan Vercel. Tampilan kasir lama dipertahankan dari file HTML sumber; pemanggilan `google.script.run` diganti menjadi API Next.js.

## Yang sudah disiapkan

- Katalog utama berasal dari sheet `Products`.
- Sheet `menu` disimpan terpisah di tabel `menu_catalog` dan **tidak** menimpa katalog utama.
- Semua data historis diimpor dengan ID aslinya: `Orders`, `OrderDetails`, `StockMutations`, `Shifts`, dan `Settings`.
- Sheet `pesanan` dan `laporan` juga diarsipkan terpisah. Nilai `#ERROR!` pada sheet laporan disimpan apa adanya, tidak dihitung ulang.
- Tanggal/waktu historis disimpan sebagai teks untuk menjaga format aslinya.
- Checkout, pembatalan, mutasi stok, perubahan status, dan shift dijalankan melalui PostgreSQL RPC agar perubahan terkait berlangsung dalam satu transaksi database.
- Tabel mengaktifkan RLS dan tidak dapat diakses langsung oleh browser. Kunci Supabase rahasia hanya dipakai di server.
- PIN akses ditambahkan sebagai pengaman karena aplikasi POS lama belum memiliki autentikasi.

## A. Buat project Supabase

1. Buat project baru di [Supabase](https://supabase.com/dashboard).
2. Simpan password database dengan aman.
3. Buka **SQL Editor → New query**.
4. Salin seluruh isi `supabase/schema.sql`, jalankan sekali, dan pastikan tidak ada error.
5. Buka **Project Settings → API**. Catat Project URL dan `service_role` key/secret. Jangan pernah menaruh key rahasia ini di kode browser atau variabel `NEXT_PUBLIC_`.

## B. Isi konfigurasi lokal

1. Salin `.env.example` menjadi `.env.local`.
2. Isi nilai berikut:

```env
NEXT_PUBLIC_SUPABASE_URL=https://PROJECT-REF.supabase.co
SUPABASE_SERVICE_ROLE_KEY=ISI_SERVICE_ROLE_SECRET
POS_ACCESS_PIN=PIN_RAHASIA_ANDA
POS_SESSION_SECRET=STRING_ACAK_PANJANG_MINIMAL_32_KARAKTER
```

3. Jangan unggah `.env.local` ke GitHub.

## C. Impor data Google Sheets

File `data/business-data.json` dibuat dari workbook yang kamu upload. Isinya mencakup 9 sheet; data kosong tidak dibuat menjadi baris.

Di terminal pada folder project:

```bash
npm install
npm run import:data
```

Script melakukan upsert berdasarkan ID asli, jadi bisa dijalankan ulang tanpa membuat duplikat. Setelah selesai, periksa jumlah baris yang ditampilkan. Jumlah yang diharapkan dari file sumber:

| Tabel | Baris |
|---|---:|
| products | 4 |
| orders | 21 |
| order_details | 21 |
| stock_mutations | 48 |
| shifts | 1 |
| settings | 3 |
| menu_catalog | 4 |
| legacy_pesanan | 0 |
| legacy_laporan | 2 |

**Penting:** jangan hapus atau ubah Google Sheets lama. Periksa data di Supabase dan uji aplikasi terlebih dahulu sebelum memutuskan pindah sepenuhnya.

## D. Jalankan di komputer

```bash
npm run dev
```

Buka http://localhost:3000 lalu masukkan PIN yang kamu set di `POS_ACCESS_PIN`.

## E. Deploy ke Vercel

1. Upload folder project ini ke repository GitHub pribadi.
2. Di [Vercel](https://vercel.com), pilih **Add New → Project**, lalu impor repository.
3. Tambahkan empat environment variables dari `.env.local` di **Project Settings → Environment Variables**:
   - `NEXT_PUBLIC_SUPABASE_URL`
   - `SUPABASE_SERVICE_ROLE_KEY`
   - `POS_ACCESS_PIN`
   - `POS_SESSION_SECRET`
4. Deploy. Setelah deploy, buka URL Vercel dan masuk dengan PIN.

## F. Tes sebelum dipakai

- Pastikan produk dan stok sama dengan data lama.
- Buat satu transaksi uji dengan jumlah kecil; cek `Orders`, `OrderDetails`, stok produk, `StockMutations`, dan omzet shift.
- Batalkan transaksi uji; pastikan stok kembali dan mutasi retur tercatat.
- Uji tambah/ubah produk, stok masuk/keluar, perubahan status pesanan, mulai shift, dan tutup shift.
- Cek tampilan laporan keuangan dan cocokkan hasilnya dengan sumber lama.

## Catatan migrasi data

- Katalog POS aktif adalah `Products`, sesuai konfirmasi. `menu` tetap di tabel terpisah sebagai arsip.
- Data historis tidak diselaraskan otomatis. Omzet shift Rp116.000 sama dengan jumlah seluruh 21 transaksi (termasuk 3 transaksi dibatalkan senilai Rp16.000); jumlah transaksi yang tidak dibatalkan adalah Rp100.000. Ini dipertahankan sesuai data sumber dan perilaku kode lama yang tidak mengurangi omzet shift saat pesanan dibatalkan.
- Tabel `legacy_laporan` menyimpan nilai yang terbaca dari file Excel, termasuk teks `#ERROR!`.
- File JSON impor memuat data bisnis yang kamu unggah. Simpan project ZIP ini secara pribadi.

## Struktur folder penting

- `public/pos.html` — tampilan POS lama yang sudah diarahkan ke API Next.js.
- `app/api/[action]/route.ts` — endpoint backend dan verifikasi PIN.
- `supabase/schema.sql` — tabel, RLS, dan fungsi transaksi PostgreSQL.
- `scripts/import-data.mjs` — impor data awal ke Supabase.
- `data/business-data.json` — salinan data workbook untuk proses impor.
