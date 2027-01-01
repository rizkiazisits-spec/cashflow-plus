-- Hanya membaca katalog. Jalankan setelah migration amankan_akses.
-- Semua baris seharusnya OK. Baris PERIKSA tampil paling atas.
-- Dibuat satu query karena SQL Editor Supabase hanya menampilkan hasil terakhir.

with
policy_harapan (tabel, nama, perintah, peran) as (
  values
    ('profiles', 'user_can_view_own_profile', 'SELECT', 'authenticated'),
    ('group_members', 'select_if_same_group_member', 'SELECT', 'public'),
    ('group_members', 'creator_can_add_self_as_admin', 'INSERT', 'authenticated'),
    ('group_contributions', 'select_if_group_member', 'SELECT', 'public'),
    ('saving_groups', 'select_group_if_member_or_owner', 'SELECT', 'public'),
    ('saving_groups', 'authenticated_can_create', 'INSERT', 'public'),
    ('saving_groups', 'owner_can_delete', 'DELETE', 'public')
),
policy_ada as (
  select tablename::text as tabel, policyname::text as nama, cmd as perintah,
         array_to_string(roles, ',') as peran, qual, with_check
  from pg_policies
  where schemaname = 'public'
    and tablename in ('profiles', 'group_members', 'group_contributions', 'saving_groups')
),
fungsi_harapan (nama, khusus_login, jalur) as (
  values
    ('add_contribution', true, 'search_path=public, pg_temp'),
    ('complete_group', true, 'search_path=public, pg_temp'),
    ('edit_group', true, 'search_path=public, pg_temp'),
    ('get_group_detail', true, 'search_path=public, pg_temp'),
    ('get_my_groups', true, 'search_path=public, pg_temp'),
    ('join_group_by_invite_code', true, 'search_path=public, pg_temp'),
    ('promote_to_admin', true, 'search_path=public, pg_temp'),
    ('remove_member', true, 'search_path=public, pg_temp'),
    ('is_group_member', true, 'search_path=public'),
    ('handle_new_user', false, 'search_path=public, pg_temp')
),
fungsi_ada as (
  select p.proname::text as nama,
         coalesce(array_to_string(p.proconfig, '; '), '(tidak dikunci)') as jalur,
         exists (
           select 1
           from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
           where a.grantee = 0 and a.privilege_type = 'EXECUTE'
         ) as x_public,
         has_function_privilege('anon', p.oid, 'EXECUTE') as x_anon,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') as x_login
  from pg_proc p
  where p.pronamespace = 'public'::regnamespace
),
hasil as (
  select '1. RLS' as bagian, c.relname::text as objek,
         case when c.relrowsecurity then 'aktif' else 'MATI' end as rincian,
         c.relrowsecurity as sesuai
  from pg_class c
  where c.relnamespace = 'public'::regnamespace
    and c.relname in ('profiles', 'group_members', 'group_contributions', 'saving_groups',
                      'transactions', 'budgets', 'goals')

  union all
  select '2. policy', coalesce(a.tabel, h.tabel) || ' / ' || coalesce(a.nama, h.nama),
         case when a.nama is null then 'TIDAK ADA'
              else a.perintah || ' untuk ' || a.peran
                   || coalesce(' | USING ' || a.qual, '')
                   || coalesce(' | CHECK ' || a.with_check, '')
         end,
         a.nama is not null and h.nama is not null
           and a.perintah = h.perintah and a.peran = h.peran
           and coalesce(a.qual, '') <> 'true'
           and (a.nama <> 'authenticated_can_create'
                or (a.with_check like '%current_amount = 0%'
                    and a.with_check like '%is_completed = false%'))
  from policy_ada a
  full join policy_harapan h on h.tabel = a.tabel and h.nama = a.nama

  union all
  select '3. fungsi', h.nama,
         case when a.nama is null then 'TIDAK ADA'
              else a.jalur || ' | EXECUTE public=' || a.x_public
                   || ' anon=' || a.x_anon || ' authenticated=' || a.x_login
         end,
         coalesce(a.jalur = h.jalur
           and (not h.khusus_login or (not a.x_public and not a.x_anon and a.x_login)), false)
  from fungsi_harapan h
  left join fungsi_ada a on a.nama = h.nama
)
select case when sesuai then 'OK' else 'PERIKSA' end as status, bagian, objek, rincian
from hasil
order by sesuai, bagian, objek;
