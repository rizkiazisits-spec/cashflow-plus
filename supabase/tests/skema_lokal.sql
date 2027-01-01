-- HANYA UNTUK POSTGRES LOKAL KOSONG. Tiruan skema public Supabase sebelum
-- migration amankan_akses, disalin dari katalog database asli. Skema auth,
-- role, dan auth.uid() adalah tiruan sederhana. Dipanggil oleh budget_spent.sql.

do $$
begin
  if exists (select 1 from pg_namespace where nspname in ('auth', 'storage', 'realtime'))
     or exists (select 1 from pg_class where relnamespace = 'public'::regnamespace) then
    raise exception 'Database ini tidak kosong. Tes hanya boleh dijalankan di Postgres lokal yang kosong.';
  end if;
end;
$$;

create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create role supabase_auth_admin nologin;
-- Pemilik tabel bukan superuser, seperti role postgres di Supabase.
create role pemilik_skema nologin bypassrls;

create schema auth authorization supabase_auth_admin;
create schema extensions;
create extension "uuid-ossp" schema extensions;
grant usage on schema auth, extensions to anon, authenticated, service_role, pemilik_skema;
grant usage on schema public to anon, authenticated, service_role;
grant usage, create on schema public to pemilik_skema;

create table auth.users (
  id uuid primary key,
  email text,
  raw_user_meta_data jsonb not null default '{}'
);
alter table auth.users owner to supabase_auth_admin;
grant select, references, trigger on auth.users to pemilik_skema;

create function auth.uid() returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

set role pemilik_skema;
set search_path = public, extensions;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

create table public.budgets (
  id uuid not null default uuid_generate_v4(),
  user_id uuid not null,
  category text not null,
  amount bigint not null,
  month text not null,
  spent bigint default 0,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.goals (
  id uuid not null default uuid_generate_v4(),
  user_id uuid not null,
  name text not null,
  target_amount bigint not null,
  current_amount bigint default 0,
  deadline timestamp with time zone not null,
  description text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.group_contributions (
  id uuid not null default uuid_generate_v4(),
  group_id uuid not null,
  user_id uuid not null,
  amount bigint not null,
  note text,
  created_at timestamp with time zone default now()
);

create table public.group_members (
  id uuid not null default uuid_generate_v4(),
  group_id uuid not null,
  user_id uuid not null,
  role text not null default 'member'::text,
  joined_at timestamp with time zone default now()
);

create table public.profiles (
  id uuid not null,
  full_name text not null,
  email text not null,
  avatar_url text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.saving_groups (
  id uuid not null default uuid_generate_v4(),
  name text not null,
  description text,
  target_amount bigint not null,
  current_amount bigint default 0,
  deadline timestamp with time zone not null,
  created_by uuid not null,
  is_completed boolean default false,
  invite_code text not null,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.transactions (
  id uuid not null default uuid_generate_v4(),
  user_id uuid not null,
  title text not null,
  amount bigint not null,
  type text not null,
  category text not null,
  date timestamp with time zone not null,
  description text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

alter table public.transactions add CHECK ((type = ANY (ARRAY['income'::text, 'expense'::text])));
alter table public.transactions add PRIMARY KEY (id);
alter table public.budgets add PRIMARY KEY (id);
alter table public.budgets add UNIQUE (user_id, category, month);
alter table public.goals add PRIMARY KEY (id);
alter table public.saving_groups add PRIMARY KEY (id);
alter table public.saving_groups add UNIQUE (invite_code);
alter table public.group_members add CHECK ((role = ANY (ARRAY['admin'::text, 'member'::text])));
alter table public.group_members add PRIMARY KEY (id);
alter table public.group_members add UNIQUE (group_id, user_id);
alter table public.group_contributions add PRIMARY KEY (id);
alter table public.profiles add PRIMARY KEY (id);
alter table public.transactions add FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.budgets add FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.goals add FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.saving_groups add FOREIGN KEY (created_by) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.group_members add FOREIGN KEY (group_id) REFERENCES saving_groups(id) ON DELETE CASCADE;
alter table public.group_members add FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.group_contributions add FOREIGN KEY (group_id) REFERENCES saving_groups(id) ON DELETE CASCADE;
alter table public.group_contributions add FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table public.profiles add FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;

alter table public.transactions enable row level security;
alter table public.budgets enable row level security;
alter table public.goals enable row level security;
alter table public.group_members enable row level security;
alter table public.saving_groups enable row level security;
alter table public.group_contributions enable row level security;
alter table public.profiles enable row level security;

CREATE OR REPLACE FUNCTION public.add_contribution(_group_id uuid, _amount bigint, _note text DEFAULT ''::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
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

CREATE OR REPLACE FUNCTION public.complete_group(_group_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _user_id UUID := auth.uid();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM saving_groups g
    LEFT JOIN group_members m ON m.group_id = g.id AND m.user_id = _user_id
    WHERE g.id = _group_id
    AND (g.created_by = _user_id OR m.role = 'admin')
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki izin';
  END IF;

  UPDATE saving_groups
  SET is_completed = true
  WHERE id = _group_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.edit_group(_group_id uuid, _name text, _description text, _target_amount bigint, _deadline timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _user_id UUID := auth.uid();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM saving_groups g
    LEFT JOIN group_members m ON m.group_id = g.id AND m.user_id = _user_id
    WHERE g.id = _group_id
    AND (g.created_by = _user_id OR m.role = 'admin')
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki izin untuk mengedit target ini';
  END IF;

  UPDATE saving_groups
  SET 
    name = _name,
    description = _description,
    target_amount = _target_amount,
    deadline = _deadline,
    updated_at = NOW()
  WHERE id = _group_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.generate_invite_code()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.invite_code := substring(md5(random()::text || now()::text) from 1 for 8);
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_group_detail(_group_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  result JSON;
  user_has_access BOOLEAN;
BEGIN
  -- Cek akses
  SELECT EXISTS (
    SELECT 1 FROM saving_groups g
    WHERE g.id = _group_id
    AND (
      g.created_by = auth.uid()
      OR EXISTS (
        SELECT 1 FROM group_members
        WHERE group_id = g.id AND user_id = auth.uid()
      )
    )
  ) INTO user_has_access;

  IF NOT user_has_access THEN
    RAISE EXCEPTION 'Tidak memiliki akses ke group ini';
  END IF;

  -- Build JSON
  SELECT json_build_object(
    'id', g.id,
    'name', g.name,
    'description', g.description,
    'targetAmount', g.target_amount,
    'currentAmount', g.current_amount,
    'deadline', g.deadline,
    'createdBy', g.created_by,
    'isCompleted', g.is_completed,
    'inviteCode', g.invite_code,
    'members', (
      SELECT json_agg(
        json_build_object(
          'id', m.id,
          'groupId', m.group_id,
          'userId', m.user_id,
          'role', m.role,
          'joinedAt', m.joined_at,
          'user', (
            SELECT json_build_object(
              'fullName', p.full_name,
              'email', p.email
            )
            FROM profiles p
            WHERE p.id = m.user_id
          )
        )
      )
      FROM group_members m
      WHERE m.group_id = g.id
    ),
    'contributions', (
      SELECT json_agg(
        json_build_object(
          'id', c.id,
          'groupId', c.group_id,
          'userId', c.user_id,
          'amount', c.amount,
          'note', c.note,
          'createdAt', c.created_at,
          'user', (
            SELECT json_build_object(
              'fullName', p.full_name,
              'email', p.email
            )
            FROM profiles p
            WHERE p.id = c.user_id
          )
        )
        ORDER BY c.created_at DESC
      )
      FROM group_contributions c
      WHERE c.group_id = g.id
    )
  ) INTO result
  FROM saving_groups g
  WHERE g.id = _group_id;

  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_groups()
 RETURNS TABLE(id uuid, name text, description text, target_amount bigint, current_amount bigint, deadline timestamp with time zone, created_by uuid, is_completed boolean, invite_code text, member_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    g.id,
    g.name,
    g.description,
    g.target_amount,
    g.current_amount,
    g.deadline,
    g.created_by,
    g.is_completed,
    g.invite_code,
    (SELECT COUNT(*) FROM group_members WHERE group_id = g.id) AS member_count
  FROM saving_groups g
  WHERE g.created_by = auth.uid()
     OR EXISTS (
       SELECT 1 FROM group_members
       WHERE group_id = g.id AND user_id = auth.uid()
     )
  ORDER BY g.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  INSERT INTO public.profiles (id, full_name, email)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.email),
    NEW.email
  );
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_group_member(_group_id uuid, _user_id uuid DEFAULT auth.uid())
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from group_members
    where group_id = _group_id and user_id = _user_id
  );
$function$;

CREATE OR REPLACE FUNCTION public.join_group_by_invite_code(_invite_code text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  target_group_id UUID;
  member_record_id UUID;
  _user_id UUID := auth.uid();
BEGIN
  SELECT id INTO target_group_id
  FROM saving_groups
  WHERE LOWER(invite_code) = LOWER(_invite_code)
  LIMIT 1;

  IF target_group_id IS NULL THEN
    RAISE EXCEPTION 'Kode undangan tidak valid';
  END IF;

  SELECT id INTO member_record_id
  FROM group_members
  WHERE group_id = target_group_id AND user_id = _user_id;

  IF member_record_id IS NOT NULL THEN
    RAISE EXCEPTION 'Anda sudah bergabung dengan target ini';
  END IF;

  INSERT INTO group_members (group_id, user_id, role)
  VALUES (target_group_id, _user_id, 'member');

  RETURN target_group_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.promote_to_admin(_group_id uuid, _target_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _user_id UUID := auth.uid();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM saving_groups g
    LEFT JOIN group_members m ON m.group_id = g.id AND m.user_id = _user_id
    WHERE g.id = _group_id
    AND (g.created_by = _user_id OR m.role = 'admin')
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki izin';
  END IF;

  UPDATE group_members
  SET role = 'admin'
  WHERE group_id = _group_id AND user_id = _target_user_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.remove_member(_group_id uuid, _target_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _user_id UUID := auth.uid();
  admin_count INT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM saving_groups g
    LEFT JOIN group_members m ON m.group_id = g.id AND m.user_id = _user_id
    WHERE g.id = _group_id
    AND (g.created_by = _user_id OR m.role = 'admin')
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki izin';
  END IF;

  SELECT COUNT(*) INTO admin_count
  FROM group_members
  WHERE group_id = _group_id AND role = 'admin';

  IF admin_count = 1 AND EXISTS (
    SELECT 1 FROM group_members
    WHERE group_id = _group_id AND user_id = _target_user_id AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Tidak bisa menghapus admin terakhir';
  END IF;

  DELETE FROM group_members
  WHERE group_id = _group_id AND user_id = _target_user_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rls_auto_enable()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_budget_spent()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  month_str TEXT;
  delta BIGINT;
BEGIN
  month_str := TO_CHAR(NEW.date, 'YYYY-MM');
  
  IF TG_OP = 'INSERT' THEN
    delta := NEW.amount;
  ELSIF TG_OP = 'DELETE' THEN
    delta := -OLD.amount;
  ELSIF TG_OP = 'UPDATE' THEN
    delta := NEW.amount - OLD.amount;
  END IF;

  -- Update spent di tabel budgets
  UPDATE budgets
  SET spent = spent + delta,
      updated_at = NOW()
  WHERE user_id = NEW.user_id
    AND category = NEW.category
    AND month = month_str;

  RETURN NEW;
END;
$function$;

create policy "Users can view their own transactions" on public.transactions for select to public
  using ((auth.uid() = user_id));
create policy "Users can insert their own transactions" on public.transactions for insert to public
  with check ((auth.uid() = user_id));
create policy "Users can update their own transactions" on public.transactions for update to public
  using ((auth.uid() = user_id))
  with check ((auth.uid() = user_id));
create policy "Users can delete their own transactions" on public.transactions for delete to public
  using ((auth.uid() = user_id));
create policy "Users can view their own budgets" on public.budgets for select to public
  using ((auth.uid() = user_id));
create policy "Users can insert their own budgets" on public.budgets for insert to public
  with check ((auth.uid() = user_id));
create policy "Users can update their own budgets" on public.budgets for update to public
  using ((auth.uid() = user_id))
  with check ((auth.uid() = user_id));
create policy "Users can delete their own budgets" on public.budgets for delete to public
  using ((auth.uid() = user_id));
create policy "Users can view their own goals" on public.goals for select to public
  using ((auth.uid() = user_id));
create policy "Users can insert their own goals" on public.goals for insert to public
  with check ((auth.uid() = user_id));
create policy "Users can update their own goals" on public.goals for update to public
  using ((auth.uid() = user_id))
  with check ((auth.uid() = user_id));
create policy "Users can delete their own goals" on public.goals for delete to public
  using ((auth.uid() = user_id));
create policy "select_group_if_member_or_owner" on public.saving_groups for select to public
  using (((created_by = auth.uid()) OR is_group_member(id, auth.uid())));
create policy "authenticated_can_create" on public.saving_groups for insert to public
  with check ((created_by = auth.uid()));
create policy "owner_can_update" on public.saving_groups for update to public
  using ((created_by = auth.uid()));
create policy "owner_can_delete" on public.saving_groups for delete to public
  using ((created_by = auth.uid()));
create policy "select_if_same_group_member" on public.group_members for select to public
  using (is_group_member(group_id, auth.uid()));
create policy "user_can_join_self" on public.group_members for insert to public
  with check ((user_id = auth.uid()));
create policy "owner_can_manage_members" on public.group_members for all to public
  using ((EXISTS ( SELECT 1
   FROM saving_groups sg
  WHERE ((sg.id = group_members.group_id) AND (sg.created_by = auth.uid())))))
  with check ((EXISTS ( SELECT 1
   FROM saving_groups sg
  WHERE ((sg.id = group_members.group_id) AND (sg.created_by = auth.uid())))));
create policy "select_if_group_member" on public.group_contributions for select to public
  using (is_group_member(group_id, auth.uid()));
create policy "member_can_insert_own_contribution" on public.group_contributions for insert to public
  with check (((user_id = auth.uid()) AND is_group_member(group_id, auth.uid())));
create policy "member_can_update_own" on public.group_contributions for update to public
  using ((user_id = auth.uid()));
create policy "member_can_delete_own" on public.group_contributions for delete to public
  using ((user_id = auth.uid()));
create policy "Users can view all profiles" on public.profiles for select to public
  using (true);
create policy "Users can insert their own profile" on public.profiles for insert to public
  with check ((auth.uid() = id));
create policy "Users can update their own profile" on public.profiles for update to public
  using ((auth.uid() = id));

CREATE TRIGGER update_budget_on_insert AFTER INSERT ON public.transactions FOR EACH ROW EXECUTE FUNCTION update_budget_spent();
CREATE TRIGGER update_budget_on_delete AFTER DELETE ON public.transactions FOR EACH ROW EXECUTE FUNCTION update_budget_spent();
CREATE TRIGGER update_budget_on_update AFTER UPDATE ON public.transactions FOR EACH ROW EXECUTE FUNCTION update_budget_spent();
CREATE TRIGGER set_invite_code BEFORE INSERT ON public.saving_groups FOR EACH ROW EXECUTE FUNCTION generate_invite_code();
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_user();

reset search_path;
reset role;
