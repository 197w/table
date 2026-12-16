-- 0118: TableDev: pracownicy zespołu z hasłem tymczasowym i zdalne sterowanie panelem lokalu.
--
-- 16.12.2026, prośby użytkownika:
--   „do TableDev dodaj »Pracownicy« możliwość utworzenia konta dla pracownika dodaje się maila i tworzy się
--    tymczasowe hasło które pracownik zmienia przy pierwszym logowaniu (od razu dodaj to w logowaniu)”
--   „w tabledev w restauracjach dodaj przycisk »Zdalne sterowanie« po wciśnięciu pokazuje panel który jest w Table
--    dodaj też jakiś przycisk żeby można było wyjść z tego panelu”
--
-- Pracownicy: konto zakłada funkcja Edge `tabledev-team` (klucz serwisowy, `auth.admin.createUser`), bo baza nie
-- tworzy kont. Hasło tymczasowe losuje ta funkcja i pokazuje raz; w bazie zostaje tylko odcisk hasła z `auth.users`
-- z chwili nadania, żeby sprawdzić, czy pracownik naprawdę ustawił własne. Dopóki tego nie zrobi, `is_table_dev`
-- go nie wpuszcza (żadna funkcja `dev_*` ani podgląd lokalu), a TableDev pokazuje tylko ustawienie hasła.
-- Hasło tymczasowe działa 7 dni.
--
-- Zdalne sterowanie: sesja (`private.dev_remote_sessions`) daje osobie z zespołu w jednym lokalu prawa właściciela,
-- bo `private.has_staff_role` (na nim stoją `has_permission`, `require_staff`, zasady RLS, Realtime i Storage)
-- przepuszcza ją jak właściciela. Sesja trwa 30 minut od ostatniego sygnału TableDev (co 5 minut), wyjście z panelu
-- ją kończy. Historia sesji zostaje na stronie lokalu w TableDev.

-- ---------------------------------------------------------------
-- Pracownicy zespołu
-- ---------------------------------------------------------------

alter table private.table_devs
  add column if not exists added_by uuid references auth.users (id) on delete set null,
  add column if not exists must_change_password boolean not null default false,
  add column if not exists temp_password_hash text,
  add column if not exists temp_password_until timestamptz;

-- Konto z hasłem tymczasowym nie ma jeszcze dostępu: najpierw ustawia własne hasło.
create or replace function private.is_table_dev()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.table_devs
    where user_id = (select auth.uid()) and not must_change_password
  )
$$;

-- Stan konta przy logowaniu do TableDev. `dev_me` zostaje (starsze TableDev): prawda tylko z własnym hasłem.
create or replace function public.dev_account()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'member', d.user_id is not null,
    'must_change_password', coalesce(d.must_change_password, false),
    'expired', coalesce(d.must_change_password and d.temp_password_until < now(), false),
    'valid_until', d.temp_password_until
  )
  from (select 1) as one
  left join private.table_devs d on d.user_id = (select auth.uid())
$$;

-- Po zmianie hasła w TableDev (`auth.updateUser`): zdejmuje wymóg zmiany, jeśli hasło w `auth.users` jest już inne
-- niż tymczasowe.
create or replace function public.dev_password_changed()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_dev   private.table_devs%rowtype;
  v_hash  text;
begin
  select * into v_dev from private.table_devs where user_id = (select auth.uid());
  if not found then
    raise exception 'To konto nie należy do zespołu Table.';
  end if;
  if not v_dev.must_change_password then
    return;
  end if;
  if v_dev.temp_password_until < now() then
    raise exception 'Hasło tymczasowe wygasło. Poproś kogoś z zespołu Table o nowe.';
  end if;
  select u.encrypted_password into v_hash from auth.users u where u.id = v_dev.user_id;
  if v_hash is not distinct from v_dev.temp_password_hash then
    raise exception 'Najpierw ustaw nowe hasło.';
  end if;
  update private.table_devs
  set must_change_password = false, temp_password_hash = null, temp_password_until = null
  where user_id = v_dev.user_id;
end;
$$;

-- Lista zespołu do zakładki „Pracownicy”.
create or replace function public.dev_team()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'user_id', d.user_id,
        'email', lower(u.email),
        'added_at', d.added_at,
        'added_by', private.dev_user_email(d.added_by),
        'last_sign_in_at', u.last_sign_in_at,
        'must_change_password', d.must_change_password,
        'valid_until', d.temp_password_until,
        'me', d.user_id = (select auth.uid())
      )
      order by d.added_at, lower(u.email)
    )
    from private.table_devs d
    join auth.users u on u.id = d.user_id
  ), '[]'::jsonb);
end;
$$;

-- Odbiera dostęp do TableDev (konto Table zostaje). Siebie usunąć nie można, więc w zespole zawsze ktoś zostaje.
create or replace function public.dev_team_remove(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  if p_user_id = (select auth.uid()) then
    raise exception 'Nie możesz usunąć siebie z zespołu.';
  end if;
  delete from private.table_devs where user_id = p_user_id;
  if not found then
    raise exception 'Tej osoby nie ma już w zespole.';
  end if;
  update private.dev_remote_sessions set ended_at = now() where user_id = p_user_id and ended_at is null;
end;
$$;

-- Dla funkcji Edge `tabledev-team` (tylko rola serwisowa): konto po e-mailu albo id.
-- `has_password`: konto ma hasło (logowanie samym kodem albo SMS-em go nie ma), `signed_in`: ktoś się już logował.
create or replace function public.dev_team_lookup(p_email text default null, p_user_id uuid default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (
      select jsonb_build_object(
        'exists', true,
        'user_id', u.id,
        'email', lower(u.email),
        'member', d.user_id is not null,
        'pending', coalesce(d.must_change_password, false),
        'has_password', coalesce(u.encrypted_password, '') <> '',
        'signed_in', u.last_sign_in_at is not null
      )
      from auth.users u
      left join private.table_devs d on d.user_id = u.id
      where case
        when p_user_id is not null then u.id = p_user_id
        else lower(u.email) = lower(trim(p_email))
      end
      limit 1
    ),
    jsonb_build_object('exists', false, 'member', false)
  )
$$;

-- Dla funkcji Edge `tabledev-team` (tylko rola serwisowa): dopisuje konto do zespołu. Z hasłem tymczasowym
-- zapamiętuje jego odcisk i datę ważności (7 dni); ponowne nadanie hasła je odświeża.
create or replace function public.dev_team_register(p_user_id uuid, p_added_by uuid, p_temporary boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_until  timestamptz := case when p_temporary then now() + interval '7 days' end;
begin
  insert into private.table_devs (user_id, added_by, must_change_password, temp_password_hash, temp_password_until)
  select u.id, p_added_by, p_temporary, case when p_temporary then u.encrypted_password end, v_until
  from auth.users u
  where u.id = p_user_id
  on conflict (user_id) do update
    set must_change_password = excluded.must_change_password,
        temp_password_hash = excluded.temp_password_hash,
        temp_password_until = excluded.temp_password_until;
  if not found then
    raise exception 'Nie ma takiego konta.';
  end if;
  return jsonb_build_object('user_id', p_user_id, 'valid_until', v_until);
end;
$$;

-- ---------------------------------------------------------------
-- Zdalne sterowanie
-- ---------------------------------------------------------------

create table if not exists private.dev_remote_sessions (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users (id) on delete cascade,
  restaurant_id  uuid not null references public.restaurants (id) on delete cascade,
  started_at     timestamptz not null default now(),
  expires_at     timestamptz not null,
  ended_at       timestamptz
);

create index if not exists dev_remote_sessions_active
  on private.dev_remote_sessions (user_id, restaurant_id) where ended_at is null;
create index if not exists dev_remote_sessions_restaurant
  on private.dev_remote_sessions (restaurant_id, started_at desc);

alter table private.dev_remote_sessions enable row level security;

-- Czy zalogowana osoba z zespołu steruje teraz panelem tego lokalu.
create or replace function private.dev_remote(p_restaurant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from private.dev_remote_sessions s
    join private.table_devs d on d.user_id = s.user_id and not d.must_change_password
    where s.user_id = (select auth.uid())
      and s.restaurant_id = p_restaurant_id
      and s.ended_at is null
      and s.expires_at > now()
  )
$$;

revoke all on function private.dev_remote(uuid) from public, anon, authenticated;

create or replace function private.has_staff_role(p_restaurant_id uuid, p_min public.staff_role default 'staff')
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.restaurant_staff s
    where s.restaurant_id = p_restaurant_id
      and s.user_id = (select auth.uid())
      and case p_min
            when 'staff' then true
            when 'manager' then s.role in ('owner', 'manager')
            else s.role = 'owner'
          end
  )
  -- Zdalne sterowanie z TableDev (0118): osoba z zespołu w otwartej sesji ma w tym lokalu prawa właściciela.
  or private.dev_remote(p_restaurant_id)
$$;

-- Lokal w kształcie `panel_my_restaurants` z rolą właściciela, dla panelu w zdalnym sterowaniu.
create or replace function private.dev_remote_restaurant_json(p_restaurant_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'id', r.id,
           'name', r.name,
           'city', r.city,
           'plan', r.plan,
           'role', 'owner',
           'timezone', r.timezone,
           'logo_url', r.logo_url,
           'listed', r.listed,
           'day_close', to_char(r.day_close, 'HH24:MI'),
           'removed_extensions', r.removed_extensions
         )
  from public.restaurants r
  where r.id = p_restaurant_id
$$;

revoke all on function private.dev_remote_restaurant_json(uuid) from public, anon, authenticated;

-- Otwiera zdalne sterowanie: sesja na 30 minut i lokal w kształcie `panel_my_restaurants` (rola właściciela).
create or replace function public.dev_remote_start(p_restaurant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_restaurant  jsonb := private.dev_remote_restaurant_json(p_restaurant_id);
  v_id          uuid;
  v_expires     timestamptz := now() + interval '30 minutes';
begin
  perform private.require_table_dev();
  if v_restaurant is null then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  -- Ten sam lokal otwarty drugi raz: poprzednia sesja tej osoby się kończy.
  update private.dev_remote_sessions set ended_at = now()
  where user_id = (select auth.uid()) and restaurant_id = p_restaurant_id and ended_at is null;
  insert into private.dev_remote_sessions (user_id, restaurant_id, expires_at)
  values ((select auth.uid()), p_restaurant_id, v_expires)
  returning id into v_id;
  return jsonb_build_object('session_id', v_id, 'expires_at', v_expires, 'restaurant', v_restaurant);
end;
$$;

-- Lokal na nowo w otwartej sesji: panel wczytuje go po zmianie ustawień (np. rozszerzeń, zamknięcia dnia).
create or replace function public.dev_remote_restaurant(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  if not private.dev_remote(p_restaurant_id) then
    raise exception 'Zdalne sterowanie się skończyło. Otwórz je jeszcze raz.';
  end if;
  return private.dev_remote_restaurant_json(p_restaurant_id);
end;
$$;

-- Sygnał z otwartego panelu w TableDev (co 5 minut): sesja trwa kolejne 30 minut.
create or replace function public.dev_remote_keepalive(p_session_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expires  timestamptz;
begin
  perform private.require_table_dev();
  update private.dev_remote_sessions
  set expires_at = now() + interval '30 minutes'
  where id = p_session_id
    and user_id = (select auth.uid())
    and ended_at is null
    and expires_at > now()
  returning expires_at into v_expires;
  if v_expires is null then
    raise exception 'Zdalne sterowanie się skończyło. Otwórz je jeszcze raz.';
  end if;
  return v_expires;
end;
$$;

-- Wyjście z panelu. Działa też dla osoby, którą w międzyczasie usunięto z zespołu.
create or replace function public.dev_remote_end(p_session_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.dev_remote_sessions
  set ended_at = now()
  where id = p_session_id and user_id = (select auth.uid()) and ended_at is null
$$;

-- Ostatnie sesje zdalnego sterowania lokalu: kto, od kiedy, do kiedy (sesja bez wyjścia kończy się z ważnością).
create or replace function public.dev_remote_history(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return coalesce((
    select jsonb_agg(to_jsonb(x) order by x.started_at desc)
    from (
      select private.dev_user_email(s.user_id) as email,
             s.started_at,
             coalesce(s.ended_at, case when s.expires_at <= now() then s.expires_at end) as ended_at,
             s.ended_at is null and s.expires_at > now() as active
      from private.dev_remote_sessions s
      where s.restaurant_id = p_restaurant_id
      order by s.started_at desc
      limit 20
    ) as x
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.dev_account() from public, anon;
revoke all on function public.dev_password_changed() from public, anon;
revoke all on function public.dev_team() from public, anon;
revoke all on function public.dev_team_remove(uuid) from public, anon;
revoke all on function public.dev_remote_start(uuid) from public, anon;
revoke all on function public.dev_remote_keepalive(uuid) from public, anon;
revoke all on function public.dev_remote_end(uuid) from public, anon;
revoke all on function public.dev_remote_history(uuid) from public, anon;
revoke all on function public.dev_remote_restaurant(uuid) from public, anon;
grant execute on function public.dev_account() to authenticated;
grant execute on function public.dev_password_changed() to authenticated;
grant execute on function public.dev_team() to authenticated;
grant execute on function public.dev_team_remove(uuid) to authenticated;
grant execute on function public.dev_remote_start(uuid) to authenticated;
grant execute on function public.dev_remote_keepalive(uuid) to authenticated;
grant execute on function public.dev_remote_end(uuid) to authenticated;
grant execute on function public.dev_remote_history(uuid) to authenticated;
grant execute on function public.dev_remote_restaurant(uuid) to authenticated;

revoke all on function public.dev_team_lookup(text, uuid) from public, anon, authenticated;
revoke all on function public.dev_team_register(uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.dev_team_lookup(text, uuid) to service_role;
grant execute on function public.dev_team_register(uuid, uuid, boolean) to service_role;
