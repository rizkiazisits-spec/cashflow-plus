-- Tes budgets.spent. HANYA untuk Postgres lokal kosong, lewat psql superuser:
--   createdb uji_budget
--   psql -X -q -A -t -v ON_ERROR_STOP=1 -d uji_budget -f supabase/tests/budget_spent.sql
-- Role dibuat untuk seluruh server, jadi pakai server sementara yang bisa dibuang.

\set ON_ERROR_STOP 1
set client_min_messages = warning;
set timezone = 'UTC';

\ir skema_lokal.sql
set role pemilik_skema;
\ir ../migrations/20270101153759_amankan_akses.sql
reset role;

create schema uji;
create table uji.hasil (ok boolean not null);

create function uji.cek(nama text, hasil anyelement, harapan anyelement) returns text
language plpgsql as $$
begin
  insert into uji.hasil values (hasil is not distinct from harapan);
  return case when hasil is not distinct from harapan then 'LULUS' else 'GAGAL' end
    || ' | ' || nama || ' | hasil=' || coalesce(hasil::text, 'null')
    || ' harapan=' || coalesce(harapan::text, 'null');
end $$;

-- Menjalankan perintah sebagai pengguna aplikasi, sehingga RLS ikut teruji.
create function uji.sebagai(uid uuid, perintah text) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', uid::text, true);
  execute 'set local role authenticated';
  execute perintah;
  execute 'reset role';
end $$;

-- Hasilnya ok atau pesan error. Panggil di dalam begin/rollback.
create function uji.hapus_akun(uid uuid) returns text
language plpgsql as $$
begin
  execute 'set local role supabase_auth_admin';
  delete from auth.users where id = uid;
  execute 'reset role';
  return 'ok';
exception when others then return sqlerrm;
end $$;

create function uji.spent(uid uuid, kategori text, bulan text) returns bigint
language sql as $$
  select spent from public.budgets where user_id = uid and category = kategori and month = bulan
$$;

create function uji.tidak_cocok() returns bigint
language sql as $$
  select count(*) from public.budgets b
  where b.spent is distinct from (
    select coalesce(sum(t.amount), 0)::bigint from public.transactions t
    where t.user_id = b.user_id and t.type = 'expense' and t.category = b.category
      and to_char(t.date at time zone 'Asia/Jakarta', 'YYYY-MM') = b.month)
$$;

create function uji.sidik_transaksi() returns text
language sql as $$ select md5(string_agg(t::text, '|' order by t.id)) from public.transactions t $$;

create function uji.sidik_fungsi() returns text
language sql as $$
  select md5(string_agg(x, '|' order by x)) from (
    select replace(pg_get_functiondef(oid), chr(13), '') x from pg_proc where pronamespace = 'public'::regnamespace
    union all select pg_get_triggerdef(oid) from pg_trigger
      where not tgisinternal and tgrelid in ('public.budgets'::regclass, 'public.transactions'::regclass)
  ) s
$$;

\set A '''00000000-0000-0000-0000-00000000000a'''
\set B '''00000000-0000-0000-0000-00000000000b'''
insert into auth.users (id, email) values (:A, 'a@uji.test'), (:B, 'b@uji.test');

\echo
\echo == 1. Kesalahan lama, sebelum perbaiki_budget
select uji.sebagai(:A, $$insert into budgets (user_id, category, amount, month) values
  (auth.uid(), 'Makanan', 100000, '2027-01'), (auth.uid(), 'Transport', 100000, '2027-01'),
  (auth.uid(), 'Hiburan', 100000, '2027-01'), (auth.uid(), 'Lainnya', 100000, '2027-01'),
  (auth.uid(), 'Lainnya', 100000, '2027-02')$$);
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date) values
  (auth.uid(), 'hapus', 10000, 'expense', 'Makanan', '2027-01-10T00:00Z'),
  (auth.uid(), 'masuk', 7000, 'income', 'Transport', '2027-01-10T00:00Z'),
  (auth.uid(), 'pindah', 5000, 'expense', 'Hiburan', '2027-01-10T00:00Z'),
  (auth.uid(), 'batas', 3000, 'expense', 'Lainnya', '2027-01-31T17:30Z'),
  (auth.uid(), 'dulu', 4000, 'expense', 'Kebutuhan', '2027-01-10T00:00Z')$$);
select uji.sebagai(:A, $$delete from transactions where title = 'hapus'$$);
select uji.sebagai(:A, $$update transactions set category = 'Makanan' where title = 'pindah'$$);
select uji.sebagai(:A, $$insert into budgets (user_id, category, amount, month) values (auth.uid(), 'Kebutuhan', 100000, '2027-01')$$);
select 'LAMA | ' || b.category || ' ' || b.month || ' | spent=' || b.spent || ' seharusnya=' || x.benar || ' | ' || x.ket
from public.budgets b join (values
  ('Makanan', '2027-01', 5000, 'transaksi dihapus dan transaksi pindahan'),
  ('Transport', '2027-01', 0, 'pemasukan ikut dihitung'),
  ('Hiburan', '2027-01', 0, 'kategori transaksi sudah pindah'),
  ('Lainnya', '2027-01', 0, '1 Feb 00:30 WIB masuk ke Januari'),
  ('Lainnya', '2027-02', 3000, '1 Feb 00:30 WIB tidak masuk Februari'),
  ('Kebutuhan', '2027-01', 4000, 'budget dibuat setelah transaksi')
) x(kat, bln, benar, ket) on b.category = x.kat and b.month = x.bln order by x.ket;
begin;
select 'LAMA | hapus akun yang punya transaksi | ' || uji.hapus_akun(:A);
rollback;
select uji.cek('semua 6 budget salah sebelum migration', uji.tidak_cocok(), 6::bigint);

\echo
\echo == 2. Migration
select uji.sidik_transaksi() as tx_awal, uji.sidik_fungsi() as fn_awal \gset
set role pemilik_skema;
\ir ../migrations/20270101155621_perbaiki_budget.sql
reset role;
select uji.cek('budget lama dihitung ulang, tidak cocok', uji.tidak_cocok(), 0::bigint);
select uji.cek('isi transactions tidak berubah', uji.sidik_transaksi(), :'tx_awal');
select uji.sidik_fungsi() as fn_baru \gset

\echo
\echo == 3. Transaksi
delete from public.budgets; delete from public.transactions;
select uji.sebagai(:A, $$insert into budgets (user_id, category, amount, month, spent) values
  (auth.uid(), 'Makanan', 100000, '2027-01', 0), (auth.uid(), 'Transport', 100000, '2027-01', 0),
  (auth.uid(), 'Makanan', 100000, '2027-02', 0), (auth.uid(), 'Tabungan', 100000, to_char(now() at time zone 'Asia/Jakarta', 'YYYY-MM'), 0)$$);
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date) values (auth.uid(), 't1', 50000, 'expense', 'Makanan', '2027-01-10T00:00Z')$$);
select uji.cek('INSERT pengeluaran', uji.spent(:A, 'Makanan', '2027-01'), 50000::bigint);
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date) values (auth.uid(), 't2', 9000, 'income', 'Makanan', '2027-01-10T00:00Z')$$);
select uji.cek('INSERT pemasukan tidak dihitung', uji.spent(:A, 'Makanan', '2027-01'), 50000::bigint);
select uji.sebagai(:A, $$update transactions set amount = 60000 where title = 't1'$$);
select uji.cek('UPDATE nominal', uji.spent(:A, 'Makanan', '2027-01'), 60000::bigint);
select uji.sebagai(:A, $$update transactions set type = 'income' where title = 't1'$$);
select uji.cek('UPDATE tipe ke pemasukan', uji.spent(:A, 'Makanan', '2027-01'), 0::bigint);
select uji.sebagai(:A, $$update transactions set type = 'expense' where title = 't1'$$);
select uji.cek('UPDATE tipe ke pengeluaran', uji.spent(:A, 'Makanan', '2027-01'), 60000::bigint);
select uji.sebagai(:A, $$update transactions set category = 'Transport' where title = 't1'$$);
select uji.cek('UPDATE kategori, budget asal', uji.spent(:A, 'Makanan', '2027-01'), 0::bigint);
select uji.cek('UPDATE kategori, budget tujuan', uji.spent(:A, 'Transport', '2027-01'), 60000::bigint);
select uji.sebagai(:A, $$update transactions set category = 'Makanan', date = '2027-02-05T00:00Z', amount = 20000 where title = 't1'$$);
select uji.cek('UPDATE kategori+tanggal+nominal, asal', uji.spent(:A, 'Transport', '2027-01'), 0::bigint);
select uji.cek('UPDATE kategori+tanggal+nominal, tujuan', uji.spent(:A, 'Makanan', '2027-02'), 20000::bigint);
select uji.sebagai(:A, $$delete from transactions where title = 't1'$$);
select uji.cek('DELETE', uji.spent(:A, 'Makanan', '2027-02'), 0::bigint);
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date)
  select auth.uid(), 'massal', 1000, 'expense', 'Makanan', '2027-01-15T00:00Z' from generate_series(1, 10)$$);
select uji.cek('INSERT 10 baris sekaligus', uji.spent(:A, 'Makanan', '2027-01'), 10000::bigint);
select uji.sebagai(:A, $$update transactions set category = 'Transport' where title = 'massal'$$);
select uji.cek('UPDATE 10 baris sekaligus', uji.spent(:A, 'Transport', '2027-01'), 10000::bigint);
select uji.sebagai(:A, $$delete from transactions where title = 'massal'$$);
select uji.cek('DELETE 10 baris sekaligus', uji.spent(:A, 'Transport', '2027-01'), 0::bigint);

\echo
\echo == 4. Pergantian bulan waktu Jakarta
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date) values
  (auth.uid(), 'jan', 100, 'expense', 'Makanan', '2027-01-31T16:59:59Z'),
  (auth.uid(), 'feb', 7, 'expense', 'Makanan', '2027-01-31T17:00:00Z')$$);
select uji.cek('31 Jan 23:59:59 WIB masuk Januari', uji.spent(:A, 'Makanan', '2027-01'), 100::bigint);
select uji.cek('1 Feb 00:00 WIB masuk Februari', uji.spent(:A, 'Makanan', '2027-02'), 7::bigint);
set timezone = 'America/New_York';
select uji.sebagai(:A, $$update transactions set amount = 8 where title = 'feb'$$);
select uji.cek('tidak terpengaruh zona waktu koneksi', uji.spent(:A, 'Makanan', '2027-02'), 8::bigint);
set timezone = 'UTC';

\echo
\echo == 5. Budget dibuat dan diubah
select uji.sebagai(:A, $$insert into transactions (user_id, title, amount, type, category, date) values (auth.uid(), 'h', 30000, 'expense', 'Hiburan', '2027-01-10T00:00Z')$$);
select uji.sebagai(:A, $$insert into budgets (user_id, category, amount, month, spent) values (auth.uid(), 'Hiburan', 1, '2027-01', 999999)$$);
select uji.cek('budget baru, kiriman spent=999999 diabaikan', uji.spent(:A, 'Hiburan', '2027-01'), 30000::bigint);
select uji.sebagai(:A, $$update budgets set spent = 1 where category = 'Hiburan'$$);
select uji.cek('UPDATE spent langsung diabaikan', uji.spent(:A, 'Hiburan', '2027-01'), 30000::bigint);
select uji.sebagai(:A, $$update budgets set category = 'Kebutuhan' where category = 'Hiburan'$$);
select uji.cek('kategori budget diubah', uji.spent(:A, 'Kebutuhan', '2027-01'), 0::bigint);
select uji.sebagai(:A, $$update budgets set category = 'Hiburan', month = '2027-03' where category = 'Kebutuhan'$$);
select uji.cek('bulan budget diubah', uji.spent(:A, 'Hiburan', '2027-03'), 0::bigint);
select uji.sebagai(:A, $$update budgets set month = '2027-01' where category = 'Hiburan'$$);
select uji.cek('bulan budget dikembalikan', uji.spent(:A, 'Hiburan', '2027-01'), 30000::bigint);

\echo
\echo == 6. add_contribution
select uji.sebagai(:A, $$insert into saving_groups (name, target_amount, deadline, created_by, current_amount, is_completed) values ('Grup', 1000000, now(), auth.uid(), 0, false)$$);
select uji.sebagai(:A, $$insert into group_members (group_id, user_id, role) select id, auth.uid(), 'admin' from saving_groups$$);
select uji.sebagai(:A, $$select add_contribution((select id from saving_groups), 25000, 'x')$$);
select uji.cek('kontribusi masuk budget Tabungan', uji.spent(:A, 'Tabungan', to_char(now() at time zone 'Asia/Jakarta', 'YYYY-MM')), 25000::bigint);
select uji.cek('total grup ikut naik', (select current_amount from public.saving_groups), 25000::bigint);

\echo
\echo == 7. Dua pengguna
select uji.sebagai(:B, $$insert into transactions (user_id, title, amount, type, category, date) values (auth.uid(), 'b', 777, 'expense', 'Makanan', '2027-01-10T00:00Z')$$);
select uji.sebagai(:B, $$insert into budgets (user_id, category, amount, month) values (auth.uid(), 'Makanan', 1, '2027-01')$$);
select uji.cek('budget B hanya transaksi B', uji.spent(:B, 'Makanan', '2027-01'), 777::bigint);
select uji.cek('budget A tidak berubah', uji.spent(:A, 'Makanan', '2027-01'), 100::bigint);
select uji.cek('semua budget cocok', uji.tidak_cocok(), 0::bigint);

\echo
\echo == 8. Penghapusan akun
begin;
select uji.cek('hapus akun A', uji.hapus_akun(:A), 'ok'::text);
select uji.cek('budget dan transaksi A ikut terhapus', (select count(*) from public.budgets where user_id = :A) + (select count(*) from public.transactions where user_id = :A), 0::bigint);
select uji.cek('data B utuh', uji.spent(:B, 'Makanan', '2027-01'), 777::bigint);
rollback;
-- Urutan cascade mengikuti urutan pembuatan foreign key, jadi uji arah sebaliknya.
begin;
alter table public.transactions drop constraint transactions_user_id_fkey;
alter table public.transactions add constraint transactions_user_id_fkey foreign key (user_id) references auth.users (id) on delete cascade;
select uji.cek('hapus akun A', uji.hapus_akun(:A), 'ok'::text);
select uji.cek('urutan cascade terbalik juga bersih', (select count(*) from public.budgets where user_id = :A) + (select count(*) from public.transactions where user_id = :A), 0::bigint);
rollback;

\echo
\echo == 9. Rollback lalu migration lagi
set role pemilik_skema;
\ir ../rollback/20270101155621_perbaiki_budget_rollback.sql
reset role;
select uji.cek('rollback: fungsi dan pemicu sama seperti semula', uji.sidik_fungsi(), :'fn_awal');
select uji.sebagai(:A, $$update transactions set type = 'income' where title = 'h'$$);
select uji.cek('rollback: kesalahan lama kembali', uji.tidak_cocok(), 1::bigint);
set role pemilik_skema;
\ir ../migrations/20270101155621_perbaiki_budget.sql
reset role;
select uji.cek('migration kedua: sama dengan yang pertama', uji.sidik_fungsi(), :'fn_baru');
select uji.cek('migration kedua: budget tidak cocok', uji.tidak_cocok(), 0::bigint);

\echo
\echo == 10. cek_budget.sql (jumlah budget | tidak cocok | pemicu budget | pemicu transaksi)
\ir ../checks/cek_budget.sql

\echo
select 'TOTAL: ' || count(*) filter (where ok) || ' lulus, ' || count(*) filter (where not ok) || ' gagal' from uji.hasil;
do $$ begin if exists (select 1 from uji.hasil where not ok) then raise exception 'Ada tes yang gagal'; end if; end $$;
