-- Menutup celah akses pada profiles, saving_groups, group_members, dan
-- group_contributions, serta mengunci search_path fungsi SECURITY DEFINER.
--
-- DROP POLICY sengaja tanpa IF EXISTS: kalau kondisi database berbeda dari yang
-- diperkirakan, seluruh transaksi batal dan tidak ada yang berubah.

begin;

-- profiles: tiap pengguna hanya melihat profilnya sendiri.
-- Baris baru dibuat oleh trigger handle_new_user.
drop policy "Users can view all profiles" on public.profiles;
drop policy "Users can insert their own profile" on public.profiles;
drop policy "Users can update their own profile" on public.profiles;

create policy "user_can_view_own_profile"
  on public.profiles
  for select
  to authenticated
  using (id = auth.uid());

-- group_members: insert langsung hanya untuk pembuat grup yang mendaftarkan
-- dirinya sebagai admin. Anggota lain masuk lewat join_group_by_invite_code.
drop policy "user_can_join_self" on public.group_members;
drop policy "owner_can_manage_members" on public.group_members;

create policy "creator_can_add_self_as_admin"
  on public.group_members
  for insert
  to authenticated
  with check (
    user_id = auth.uid()
    and role = 'admin'
    and exists (
      select 1
      from public.saving_groups sg
      where sg.id = group_members.group_id
        and sg.created_by = auth.uid()
    )
  );

-- group_contributions: hanya ditulis lewat add_contribution supaya selalu
-- cocok dengan saving_groups.current_amount.
drop policy "member_can_insert_own_contribution" on public.group_contributions;
drop policy "member_can_update_own" on public.group_contributions;
drop policy "member_can_delete_own" on public.group_contributions;

-- saving_groups: perubahan lewat edit_group, complete_group, add_contribution.
drop policy "owner_can_update" on public.saving_groups;

alter policy "authenticated_can_create"
  on public.saving_groups
  with check (
    created_by = auth.uid()
    and current_amount = 0
    and is_completed = false
  );

create or replace function public.add_contribution(_group_id uuid, _amount bigint, _note text default ''::text)
 returns uuid
 language plpgsql
 security definer
 set search_path = public, pg_temp
as $function$
DECLARE
  _user_id UUID := auth.uid();
  contrib_id UUID;
BEGIN
  IF _amount IS NULL OR _amount <= 0 THEN
    RAISE EXCEPTION 'Nominal kontribusi harus lebih dari 0';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM group_members
    WHERE group_id = _group_id AND user_id = _user_id
  ) THEN
    RAISE EXCEPTION 'Anda bukan anggota group ini';
  END IF;

  IF EXISTS (SELECT 1 FROM saving_groups WHERE id = _group_id AND is_completed = true) THEN
    RAISE EXCEPTION 'Target sudah selesai';
  END IF;

  INSERT INTO group_contributions (group_id, user_id, amount, note)
  VALUES (_group_id, _user_id, _amount, _note)
  RETURNING id INTO contrib_id;

  UPDATE saving_groups
  SET current_amount = current_amount + _amount
  WHERE id = _group_id;

  INSERT INTO transactions (
    user_id, title, amount, type, category, date, description
  ) VALUES (
    _user_id,
    'Tabungan Bersama - ' || (SELECT name FROM saving_groups WHERE id = _group_id),
    _amount,
    'expense',
    'Tabungan',
    NOW(),
    _note
  );

  RETURN contrib_id;
END;
$function$;

alter function public.complete_group(uuid) set search_path = public, pg_temp;
alter function public.edit_group(uuid, text, text, bigint, timestamp with time zone) set search_path = public, pg_temp;
alter function public.get_group_detail(uuid) set search_path = public, pg_temp;
alter function public.get_my_groups() set search_path = public, pg_temp;
alter function public.handle_new_user() set search_path = public, pg_temp;
alter function public.join_group_by_invite_code(text) set search_path = public, pg_temp;
alter function public.promote_to_admin(uuid, uuid) set search_path = public, pg_temp;
alter function public.remove_member(uuid, uuid) set search_path = public, pg_temp;

-- handle_new_user sengaja tidak disentuh di sini.
revoke execute on function
  public.add_contribution(uuid, bigint, text),
  public.complete_group(uuid),
  public.edit_group(uuid, text, text, bigint, timestamp with time zone),
  public.get_group_detail(uuid),
  public.get_my_groups(),
  public.is_group_member(uuid, uuid),
  public.join_group_by_invite_code(text),
  public.promote_to_admin(uuid, uuid),
  public.remove_member(uuid, uuid)
from public, anon;

grant execute on function
  public.add_contribution(uuid, bigint, text),
  public.complete_group(uuid),
  public.edit_group(uuid, text, text, bigint, timestamp with time zone),
  public.get_group_detail(uuid),
  public.get_my_groups(),
  public.is_group_member(uuid, uuid),
  public.join_group_by_invite_code(text),
  public.promote_to_admin(uuid, uuid),
  public.remove_member(uuid, uuid)
to authenticated;

commit;
