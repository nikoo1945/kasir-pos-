-- Pedas 7K Express POS: schema and transactional RPCs.
-- Historical timestamp values are TEXT intentionally, to preserve the exact
-- Google Sheets date/time representation during import.

create table if not exists public.products (
  id text primary key,
  name text not null,
  category text,
  price integer not null default 0 check (price >= 0),
  unit text not null default 'pcs',
  stock integer not null default 0 check (stock >= 0),
  sold_count integer not null default 0 check (sold_count >= 0),
  description text,
  image_seed text,
  active boolean not null default true,
  deleted boolean not null default false,
  sort_order integer not null default 0,
  created_at text,
  updated_at text
);

create table if not exists public.orders (
  id text primary key,
  order_no text not null unique,
  order_date text,
  created_at text,
  buyer_name text,
  payment_method text not null check (payment_method in ('TUNAI','QRIS','TRANSFER')),
  order_status text not null check (order_status in ('BARU','DIPROSES','SELESAI','DIBATALKAN')),
  total integer not null default 0 check (total >= 0),
  note text,
  cancelled_at text,
  updated_at text
);
create index if not exists orders_created_at_idx on public.orders (created_at desc);

create table if not exists public.order_details (
  id text primary key,
  order_id text not null references public.orders(id) on delete cascade,
  product_id text,
  product_name text not null,
  qty integer not null check (qty > 0),
  unit_price integer not null check (unit_price >= 0),
  subtotal integer not null check (subtotal >= 0)
);
create index if not exists order_details_order_id_idx on public.order_details (order_id);

create table if not exists public.stock_mutations (
  id text primary key,
  timestamp text,
  product_id text,
  product_name text,
  type text not null check (type in ('MASUK','KELUAR')),
  amount integer not null check (amount > 0),
  reason text,
  note text,
  ref_id text
);
create index if not exists stock_mutations_timestamp_idx on public.stock_mutations (timestamp desc);

create table if not exists public.shifts (
  id text primary key,
  name text,
  cashier text,
  start_time text,
  end_time text,
  modal_awal integer not null default 0,
  status text not null check (status in ('BERJALAN','SELESAI')),
  omzet integer not null default 0,
  trx_count integer not null default 0,
  selisih_kas integer not null default 0
);
create index if not exists shifts_start_time_idx on public.shifts (start_time desc);

create table if not exists public.settings (
  key text primary key,
  value text
);

-- Keempat sheet tambahan tetap diarsipkan terpisah. `menu` bukan katalog POS utama.
create table if not exists public.menu_catalog (
  kode_menu text primary key,
  nama_produk text,
  harga numeric,
  stok numeric,
  kategori text,
  foto text
);
create table if not exists public.legacy_pesanan (
  row_no integer primary key,
  id_order text,
  tanggal text,
  nama_pembeli text,
  produk_dipesan text,
  jumlah text,
  total_harga text,
  status_bayar text
);
create table if not exists public.legacy_laporan (
  row_no integer primary key,
  keterangan text,
  total text
);

-- No browser role can access the tables directly. The Next.js server uses the
-- Supabase service key after checking the signed PIN session cookie.
do $$ declare t text; begin
  foreach t in array array['products','orders','order_details','stock_mutations','shifts','settings','menu_catalog','legacy_pesanan','legacy_laporan'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant all on public.%I to service_role', t);
  end loop;
end $$;

create or replace function public.pos_get_public_data()
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare result jsonb;
begin
  select jsonb_build_object(
    'ok', true,
    'storeName', coalesce((select value from settings where key='STORE_NAME'), 'Pedas 7K Express'),
    'productPrice', coalesce(nullif((select value from settings where key='PRODUCT_PRICE'), '')::integer, 6000),
    'products', coalesce((select jsonb_agg(jsonb_build_object(
      'id',p.id,'name',p.name,'category',p.category,'price',p.price,'unit',p.unit,
      'stock',p.stock,'soldCount',p.sold_count,'description',coalesce(p.description,''),
      'imageSeed',coalesce(p.image_seed,''),'active',p.active,'isLow',p.stock <= 20,'isOut',p.stock <= 0
    ) order by p.sort_order,p.name) from products p where not p.deleted), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(jsonb_build_object(
      'id',o.id,'orderNo',o.order_no,'orderDate',o.order_date,'createdAt',o.created_at,
      'buyerName',o.buyer_name,'paymentMethod',o.payment_method,'orderStatus',o.order_status,
      'total',o.total,'note',coalesce(o.note,''),'cancelledAt',coalesce(o.cancelled_at,''),
      'items',coalesce((select jsonb_agg(jsonb_build_object(
        'productId',d.product_id,'productName',d.product_name,'qty',d.qty,
        'unitPrice',d.unit_price,'subtotal',d.subtotal) order by d.id)
        from order_details d where d.order_id=o.id),'[]'::jsonb)
    ) order by o.created_at desc) from (select * from orders order by created_at desc limit 200) o), '[]'::jsonb),
    'mutations', coalesce((select jsonb_agg(jsonb_build_object(
      'id',m.id,'timestamp',m.timestamp,'productId',m.product_id,'productName',m.product_name,
      'type',m.type,'amount',m.amount,'reason',m.reason,'note',coalesce(m.note,''),'refId',coalesce(m.ref_id,''))
      order by m.timestamp desc) from (select * from stock_mutations order by timestamp desc limit 100) m), '[]'::jsonb),
    'shifts', coalesce((select jsonb_agg(jsonb_build_object(
      'id',s.id,'name',s.name,'cashier',s.cashier,'startTime',s.start_time,'endTime',coalesce(s.end_time,''),
      'modalAwal',s.modal_awal,'status',s.status,'omzet',s.omzet,'trxCount',s.trx_count,'selisihKas',s.selisih_kas)
      order by s.start_time desc) from shifts s), '[]'::jsonb),
    'activeShift', (select jsonb_build_object(
      'id',s.id,'name',s.name,'cashier',s.cashier,'startTime',s.start_time,'endTime',coalesce(s.end_time,''),
      'modalAwal',s.modal_awal,'status',s.status,'omzet',s.omzet,'trxCount',s.trx_count,'selisihKas',s.selisih_kas)
      from shifts s where s.status='BERJALAN' order by s.start_time desc limit 1),
    'serverTime', to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS')
  ) into result;
  return result;
end; $$;

create or replace function public.pos_checkout(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare
  v_method text := p_payload->>'paymentMethod';
  v_buyer text := left(trim(coalesce(p_payload->>'buyerName','')),60);
  v_note text := left(trim(coalesce(p_payload->>'note','')),300);
  v_items jsonb := p_payload->'items';
  v_pid text; v_qty integer; v_product products%rowtype; v_item jsonb;
  v_total integer := 0; v_now text; v_today text; v_id text; v_order_no text;
  v_seq_date text; v_seq_no integer; v_lines jsonb := '[]'::jsonb;
  v_shift shifts%rowtype; v_has_shift boolean := false;
begin
  if v_method is null or v_method not in ('TUNAI','QRIS','TRANSFER') then raise exception 'Metode pembayaran tidak valid.'; end if;
  if v_items is null or jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) < 1 then raise exception 'Keranjang masih kosong.'; end if;
  if jsonb_array_length(v_items) > 30 then raise exception 'Terlalu banyak item dalam satu pesanan (maksimal 30).'; end if;
  if length(v_buyer) < 2 then v_buyer := 'Pelanggan'; end if;
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  v_today := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD');

  -- Validate each line (1..99) like the original Apps Script.
  for v_item in select value from jsonb_array_elements(v_items) loop
    v_qty := (v_item->>'qty')::integer;
    if v_qty is null or v_qty < 1 or v_qty > 99 then raise exception 'Jumlah item harus antara 1 dan 99.'; end if;
  end loop;

  -- Lock every product row in deterministic order, then validate aggregate demand.
  for v_pid, v_qty in
    select x.value->>'productId', sum((x.value->>'qty')::integer)::integer
    from jsonb_array_elements(v_items) as x(value)
    group by x.value->>'productId' order by x.value->>'productId'
  loop
    if v_qty < 1 then raise exception 'Jumlah item tidak valid.'; end if;
    select * into v_product from products where id=v_pid and not deleted and active for update;
    if not found then raise exception 'Salah satu produk sudah tidak tersedia. Muat ulang halaman.'; end if;
    if v_product.stock < v_qty then
      raise exception 'Stok % tidak cukup. Tersisa % pcs, dipesan % pcs.', v_product.name, v_product.stock, v_qty;
    end if;
  end loop;

  for v_item in select value from jsonb_array_elements(v_items) loop
    select * into v_product from products where id=v_item->>'productId';
    v_qty := (v_item->>'qty')::integer;
    v_total := v_total + v_product.price * v_qty;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'productId',v_product.id,'productName',v_product.name,'qty',v_qty,
      'unitPrice',v_product.price,'subtotal',v_product.price*v_qty));
  end loop;

  insert into settings(key,value) values ('ORDER_SEQ_DATE',v_today) on conflict (key) do nothing;
  insert into settings(key,value) values ('ORDER_SEQ_NO','0') on conflict (key) do nothing;
  select value into v_seq_date from settings where key='ORDER_SEQ_DATE' for update;
  select coalesce(nullif(value,'')::integer,0) into v_seq_no from settings where key='ORDER_SEQ_NO';
  if v_seq_date is distinct from to_char(now() at time zone 'Asia/Jakarta','YYYYMMDD') then v_seq_no := 0; end if;
  v_seq_no := v_seq_no + 1;
  v_today := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD');
  update settings set value=to_char(now() at time zone 'Asia/Jakarta','YYYYMMDD') where key='ORDER_SEQ_DATE';
  update settings set value=v_seq_no::text where key='ORDER_SEQ_NO';
  v_order_no := 'PSN-'||to_char(now() at time zone 'Asia/Jakarta','YYYYMMDD')||'-'||lpad(v_seq_no::text,3,'0');
  v_id := 'O-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));

  insert into orders(id,order_no,order_date,created_at,buyer_name,payment_method,order_status,total,note,cancelled_at,updated_at)
  values(v_id,v_order_no,v_today,v_now,v_buyer,v_method,'BARU',v_total,v_note,null,v_now);

  for v_item in select value from jsonb_array_elements(v_items) loop
    select * into v_product from products where id=v_item->>'productId';
    v_qty := (v_item->>'qty')::integer;
    insert into order_details(id,order_id,product_id,product_name,qty,unit_price,subtotal)
    values('D-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),v_id,v_product.id,v_product.name,v_qty,v_product.price,v_product.price*v_qty);
  end loop;

  for v_pid, v_qty in
    select x.value->>'productId', sum((x.value->>'qty')::integer)::integer
    from jsonb_array_elements(v_items) as x(value) group by x.value->>'productId' order by x.value->>'productId'
  loop
    update products set stock=stock-v_qty, sold_count=sold_count+v_qty, updated_at=v_now where id=v_pid;
    select * into v_product from products where id=v_pid;
    insert into stock_mutations(id,timestamp,product_id,product_name,type,amount,reason,note,ref_id)
    values('M-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),v_now,v_pid,v_product.name,'KELUAR',v_qty,'PENJUALAN_POS','Order '||v_order_no,v_order_no);
  end loop;

  select * into v_shift from shifts where status='BERJALAN' order by start_time desc limit 1 for update;
  if found then
    update shifts set omzet=omzet+v_total,trx_count=trx_count+1 where id=v_shift.id;
  end if;
  return jsonb_build_object('ok',true,'order',jsonb_build_object(
    'id',v_id,'orderNo',v_order_no,'orderDate',v_today,'createdAt',v_now,'buyerName',v_buyer,
    'paymentMethod',v_method,'orderStatus','BARU','total',v_total,'note',v_note,'cancelledAt','','items',v_lines));
end; $$;

create or replace function public.pos_adjust_stock(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_product products%rowtype; v_type text; v_amount integer; v_reason text; v_after integer; v_now text; v_pid text;
begin
  v_pid := coalesce(p_payload->>'productId','');
  v_type := case when p_payload->>'type'='MASUK' then 'MASUK' else 'KELUAR' end;
  v_amount := (p_payload->>'amount')::integer;
  if v_amount is null or v_amount < 1 or v_amount > 9999 then raise exception 'Jumlah tidak valid.'; end if;
  v_reason := coalesce(p_payload->>'reason','');
  if v_reason not in ('RESTOCK_DAPUR','RETUR_KONSUMEN','KOREKSI_OPNAME','TITIP_JUAL','SAMPLE_BAZAR','RUSAK_BOCOR','TERJUAL_OFFLINE','KADALUARSA','PENJUALAN_POS') then
    v_reason := case when v_type='MASUK' then 'RESTOCK_DAPUR' else 'RUSAK_BOCOR' end;
  end if;
  select * into v_product from products where id=v_pid and not deleted for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  v_after := case when v_type='MASUK' then v_product.stock+v_amount else v_product.stock-v_amount end;
  if v_after < 0 then raise exception 'Stok tidak boleh minus. Stok saat ini % pcs.',v_product.stock; end if;
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  update products set stock=v_after,updated_at=v_now where id=v_pid;
  insert into stock_mutations(id,timestamp,product_id,product_name,type,amount,reason,note,ref_id)
  values('M-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),v_now,v_pid,v_product.name,v_type,v_amount,v_reason,left(trim(coalesce(p_payload->>'note','')),200),'');
  return jsonb_build_object('ok',true,'newStock',v_after);
end; $$;

create or replace function public.pos_update_order_status(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_order orders%rowtype; v_id text := coalesce(p_payload->>'orderId',''); v_status text := coalesce(p_payload->>'status',''); v_now text;
begin
  if v_status not in ('BARU','DIPROSES','SELESAI','DIBATALKAN') then raise exception 'Status tidak valid.'; end if;
  select * into v_order from orders where id=v_id for update;
  if not found then raise exception 'Pesanan tidak ditemukan.'; end if;
  if v_order.order_status='DIBATALKAN' then raise exception 'Pesanan sudah dibatalkan.'; end if;
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  update orders set order_status=v_status,updated_at=v_now where id=v_id;
  return jsonb_build_object('ok',true);
end; $$;

create or replace function public.pos_cancel_order(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_order orders%rowtype; v_detail order_details%rowtype; v_product products%rowtype; v_now text; v_id text := coalesce(p_payload->>'orderId','');
begin
  select * into v_order from orders where id=v_id for update;
  if not found then raise exception 'Pesanan tidak ditemukan.'; end if;
  if v_order.order_status='DIBATALKAN' then raise exception 'Pesanan sudah dibatalkan sebelumnya.'; end if;
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  for v_detail in select * from order_details where order_id=v_id order by product_id for update loop
    select * into v_product from products where id=v_detail.product_id for update;
    if found then
      update products set stock=stock+v_detail.qty,sold_count=greatest(0,sold_count-v_detail.qty),updated_at=v_now where id=v_product.id;
      insert into stock_mutations(id,timestamp,product_id,product_name,type,amount,reason,note,ref_id)
      values('M-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),v_now,v_product.id,v_product.name,'MASUK',v_detail.qty,'RETUR_KONSUMEN','Pembatalan '||v_order.order_no,v_order.order_no);
    end if;
  end loop;
  update orders set order_status='DIBATALKAN',cancelled_at=v_now,updated_at=v_now where id=v_id;
  return jsonb_build_object('ok',true);
end; $$;

create or replace function public.pos_start_shift(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_now text := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS'); v_today text := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD'); v_cashier text; v_modal integer; v_count integer; v_name text; v_id text;
begin
  perform pg_advisory_xact_lock(hashtext('pedas7k-active-shift'));
  perform 1 from shifts where status='BERJALAN' for update;
  if found then raise exception 'Masih ada shift berjalan. Tutup dulu shift sebelumnya.'; end if;
  v_cashier := left(trim(coalesce(p_payload->>'cashier','')),40); if length(v_cashier)<2 then v_cashier:='Kasir'; end if;
  v_modal := greatest(0,coalesce((p_payload->>'modalAwal')::integer,0));
  select count(*) into v_count from shifts where left(coalesce(start_time,''),10)=v_today;
  v_name := 'Shift '||(v_count+1)::text; v_id := 'S-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  insert into shifts(id,name,cashier,start_time,end_time,modal_awal,status,omzet,trx_count,selisih_kas)
  values(v_id,v_name,v_cashier,v_now,null,v_modal,'BERJALAN',0,0,0);
  return jsonb_build_object('ok',true,'shift',jsonb_build_object('id',v_id,'name',v_name,'cashier',v_cashier,'startTime',v_now,'endTime','','modalAwal',v_modal,'status','BERJALAN','omzet',0,'trxCount',0,'selisihKas',0));
end; $$;

create or replace function public.pos_end_shift(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_shift shifts%rowtype; v_actual integer; v_expected integer; v_diff integer; v_id text := coalesce(p_payload->>'shiftId',''); v_now text;
begin
  v_actual := (p_payload->>'actualCash')::integer;
  if v_actual is null or v_actual < 0 then raise exception 'Jumlah uang fisik tidak valid.'; end if;
  select * into v_shift from shifts where id=v_id for update;
  if not found then raise exception 'Shift tidak ditemukan.'; end if;
  if v_shift.status<>'BERJALAN' then raise exception 'Shift sudah selesai.'; end if;
  v_expected := v_shift.modal_awal+v_shift.omzet; v_diff := v_actual-v_expected;
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  update shifts set end_time=v_now,status='SELESAI',selisih_kas=v_diff where id=v_id;
  return jsonb_build_object('ok',true,'expected',v_expected,'selisih',v_diff);
end; $$;

create or replace function public.pos_save_product(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_id text := coalesce(p_payload->>'productId',''); v_name text := left(trim(coalesce(p_payload->>'name','')),60); v_category text := left(trim(coalesce(p_payload->>'category','Makroni')),30); v_desc text := left(trim(coalesce(p_payload->>'description','')),200); v_price integer; v_stock integer; v_active boolean; v_now text; v_sort integer;
begin
  if length(v_name)<2 then raise exception 'Nama produk minimal 2 karakter.'; end if;
  select coalesce(nullif(value,'')::integer,6000) into v_price from settings where key='PRODUCT_PRICE';
  v_price := coalesce((p_payload->>'price')::integer,v_price,6000); if v_price<0 or v_price>1000000 then raise exception 'Harga tidak valid.'; end if;
  v_stock := greatest(0,least(99999,coalesce((p_payload->>'stock')::integer,0)));
  v_active := coalesce((p_payload->>'active')::boolean,true);
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  if v_id<>'' then
    update products set name=v_name,category=v_category,description=v_desc,active=v_active,price=v_price,updated_at=v_now where id=v_id and not deleted;
    if not found then raise exception 'Produk tidak ditemukan.'; end if;
  else
    select coalesce(max(sort_order),0)+1 into v_sort from products where not deleted;
    v_id := 'P-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
    insert into products(id,name,category,price,unit,stock,sold_count,description,image_seed,active,deleted,sort_order,created_at,updated_at)
    values(v_id,v_name,v_category,v_price,'pcs',v_stock,0,v_desc,lower(regexp_replace(v_name,'[[:space:]]+','-','g')),v_active,false,v_sort,v_now,v_now);
  end if;
  return jsonb_build_object('ok',true);
end; $$;

create or replace function public.pos_delete_product(p_payload jsonb)
returns jsonb language plpgsql set search_path = public, pg_temp as $$
declare v_id text := coalesce(p_payload->>'productId',''); v_now text;
begin
  v_now := to_char(now() at time zone 'Asia/Jakarta','YYYY-MM-DD HH24:MI:SS');
  update products set deleted=true,active=false,updated_at=v_now where id=v_id and not deleted;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  return jsonb_build_object('ok',true);
end; $$;

-- RPCs are callable only by the trusted Next.js server key, never by browser roles.
revoke all on function public.pos_get_public_data() from public, anon, authenticated;
revoke all on function public.pos_checkout(jsonb) from public, anon, authenticated;
revoke all on function public.pos_adjust_stock(jsonb) from public, anon, authenticated;
revoke all on function public.pos_update_order_status(jsonb) from public, anon, authenticated;
revoke all on function public.pos_cancel_order(jsonb) from public, anon, authenticated;
revoke all on function public.pos_start_shift(jsonb) from public, anon, authenticated;
revoke all on function public.pos_end_shift(jsonb) from public, anon, authenticated;
revoke all on function public.pos_save_product(jsonb) from public, anon, authenticated;
revoke all on function public.pos_delete_product(jsonb) from public, anon, authenticated;
grant execute on function public.pos_get_public_data() to service_role;
grant execute on function public.pos_checkout(jsonb) to service_role;
grant execute on function public.pos_adjust_stock(jsonb) to service_role;
grant execute on function public.pos_update_order_status(jsonb) to service_role;
grant execute on function public.pos_cancel_order(jsonb) to service_role;
grant execute on function public.pos_start_shift(jsonb) to service_role;
grant execute on function public.pos_end_shift(jsonb) to service_role;
grant execute on function public.pos_save_product(jsonb) to service_role;
grant execute on function public.pos_delete_product(jsonb) to service_role;
