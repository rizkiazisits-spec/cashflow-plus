-- PERINGATAN: berkas ini MEMBUKA KEMBALI semua celah yang ditutup oleh
-- migration amankan_akses. Jalankan hanya kalau migration itu bermasalah.
--
-- Hak EXECUTE semula tidak tercatat di definisi lama. Bagian GRANT di bawah
-- memakai bawaan Supabase: public, anon, dan authenticated boleh menjalankan.

begin;

drop policy "user_can_view_own_profile" on public.profiles;

create policy "Users can view all profiles"
  on public.profiles for select to public
  using (true);

create policy "Users can insert their own profile"
  on public.profiles for insert to public
  with check (auth.uid() = id);

create policy "Users can update their own profile"
  on public.profiles for update to public
  using (auth.uid() = id);

drop policy "creator_can_add_self_as_admin" on public.group_members;

create policy "user_can_join_self"
  on public.group_members for insert to public
  with check (user_id = auth.uid());

create policy "owner_can_manage_members"
  on public.group_members for all to public
  using (
    exists (
      select 1 from public.saving_groups sg
      where sg.id = group_members.group_id and sg.created_by = auth.uid()
    )
  )
  with check (
    exists (
      select 1 from public.saving_groups sg
      where sg.id = group_members.group_id and sg.created_by = auth.uid()
    )
  );

create policy "member_can_insert_own_contribution"
  on public.group_contributions for insert to public
  with check (user_id = auth.uid() and public.is_group_member(group_id, auth.uid()));

create policy "member_can_update_own"
  on public.group_contributions for update to public
  using (user_id = auth.uid());

create policy "member_can_delete_own"
  on public.group_contributions for delete to public
  using (user_id = auth.uid());

create policy "owner_can_update"
  on public.saving_groups for update to public
  using (created_by = auth.uid());

alter policy "authenticated_can_create"
  on public.saving_groups
  with check (created_by = auth.uid());

-- Tanpa klausa SET, CREATE OR REPLACE juga menghapus search_path yang dikunci.
create or replace function public.add_contribution(_group_id uuid, _amount bigint, _note text default ''::text)
 returns uuid
 language plpgsql
 security definer
as $function$
DECLARE
  _user_id UUID := auth.uid();
  contrib_id UUID;
BEGIN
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

alter function public.complete_group(uuid) reset search_path;
alter function public.edit_group(uuid, text, text, bigint, timestamp with time zone) reset search_path;
alter function public.get_group_detail(uuid) reset search_path;
alter function public.get_my_groups() reset search_path;
alter function public.handle_new_user() reset search_path;
alter function public.join_group_by_invite_code(text) reset search_path;
alter function public.promote_to_admin(uuid, uuid) reset search_path;
alter function public.remove_member(uuid, uuid) reset search_path;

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
to public, anon, authenticated;

commit;
