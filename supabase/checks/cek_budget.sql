-- Hanya membaca. Jalankan setelah migration perbaiki_budget.
-- budget_tidak_cocok harus 0. Hanya menampilkan jumlah, tanpa data pengguna.

select
  count(*) as jumlah_budget,
  count(*) filter (where b.spent is distinct from h.seharusnya) as budget_tidak_cocok,
  exists (
    select 1 from pg_trigger
    where tgrelid = 'public.budgets'::regclass
      and tgname = 'set_budget_spent'
      and tgenabled = 'O'
  ) as pemicu_budget_aktif,
  (
    select count(*) from pg_trigger
    where tgrelid = 'public.transactions'::regclass
      and tgfoid = 'public.update_budget_spent()'::regprocedure
      and tgenabled = 'O'
  ) as pemicu_transaksi_aktif_harus_3
from public.budgets b
cross join lateral (
  select coalesce(sum(t.amount), 0)::bigint as seharusnya
  from public.transactions t
  where t.user_id = b.user_id
    and t.type = 'expense'
    and t.category = b.category
    and to_char(t.date at time zone 'Asia/Jakarta', 'YYYY-MM') = b.month
) h;
