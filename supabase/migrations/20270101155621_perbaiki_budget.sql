-- budgets.spent selalu dihitung ulang dari transactions: jumlah transaksi
-- 'expense' milik pengguna, kategori, dan bulan itu (waktu Asia/Jakarta).

begin;

-- Tidak boleh ada transaksi yang berubah selama perhitungan diganti.
set local lock_timeout = '10s';
lock table public.transactions, public.budgets in share row exclusive mode;

-- Satu-satunya tempat spent dihitung. Nilai spent yang dikirim selalu ditimpa.
-- Harus VOLATILE: query di dalamnya perlu melihat transaksi yang baru selesai
-- di koneksi lain setelah menunggu kunci.
create or replace function public.set_budget_spent()
 returns trigger
 language plpgsql
 volatile
 set search_path = public, pg_temp
as $function$
begin
  if tg_op = 'INSERT'
     or (new.user_id, new.category, new.month) is distinct from (old.user_id, old.category, old.month)
  then
    perform pg_advisory_xact_lock(
      hashtextextended(new.user_id::text || '|' || new.month || '|' || new.category, 0)
    );
  end if;

  select coalesce(sum(t.amount), 0)::bigint
  into new.spent
  from transactions t
  where t.user_id = new.user_id
    and t.type = 'expense'
    and t.category = new.category
    and to_char(t.date at time zone 'Asia/Jakarta', 'YYYY-MM') = new.month;

  return new;
end;
$function$;

create trigger set_budget_spent
  before insert or update on public.budgets
  for each row execute function public.set_budget_spent();

-- Dipakai oleh tiga trigger yang sudah ada di transactions. Budget lama dan baru
-- cukup disentuh; angkanya dihitung oleh set_budget_spent.
-- SECURITY DEFINER: saat akun dihapus, trigger ini berjalan sebagai role layanan
-- login yang tidak punya izin ke tabel budgets.
create or replace function public.update_budget_spent()
 returns trigger
 language plpgsql
 volatile
 security definer
 set search_path = public, pg_temp
as $function$
declare
  kunci record;
begin
  for kunci in
    select distinct k.user_id, k.category, k.month
    from (
      select old.user_id, old.category,
             to_char(old.date at time zone 'Asia/Jakarta', 'YYYY-MM') as month
      where tg_op in ('UPDATE', 'DELETE')
      union all
      select new.user_id, new.category,
             to_char(new.date at time zone 'Asia/Jakarta', 'YYYY-MM')
      where tg_op in ('INSERT', 'UPDATE')
    ) k
    order by k.user_id, k.month, k.category
  loop
    -- Mencegah selisih saat budget dan transaksinya dibuat bersamaan.
    perform pg_advisory_xact_lock(
      hashtextextended(kunci.user_id::text || '|' || kunci.month || '|' || kunci.category, 0)
    );

    update budgets b
    set updated_at = now()
    where b.user_id = kunci.user_id
      and b.category = kunci.category
      and b.month = kunci.month;
  end loop;

  return null;
end;
$function$;

-- Menyentuh semua budget supaya spent lama dihitung ulang oleh trigger.
update public.budgets set spent = 0;

commit;
