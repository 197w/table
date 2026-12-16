-- 0119: TableDev: stanowiska zespołu Table z uprawnieniami.
--
-- 16.12.2026, prośba użytkownika: „wygląd »Pracownicy« w TableDev ma być podobny jak w Table, przy okazji dodaj
-- stanowiska”. Jak stanowiska w panelu lokalu: stanowisko ma nazwę i uprawnienia do części TableDev, każda osoba
-- z zespołu ma jedno stanowisko. „Administrator” (systemowe, jak ALL w panelu) ma zawsze wszystkie uprawnienia,
-- także dodane w przyszłości; nie da się go zmienić ani usunąć. Wszyscy z zespołu sprzed tej migracji
-- są Administratorami, tak samo wpis dodany ręcznie w SQL bez stanowiska.
--
-- Uprawnienia (klucz, nazwa w TableDev):
--   restaurants    Lokale: wyszukiwarka, strona lokalu i statystyki
--   owner_details  Dane właściciela: zmiana na stronie lokalu
--   requests       Zgłoszenia ze strony: weryfikacja lokali i zamówienia Pro (z nimi też strona lokalu)
--   remote         Zdalne sterowanie panelem lokalu
--   reports        Błędy i problemy (z nimi zrzuty ekranu w Storage)
--   integrations   Integracje: webhooki i tokeny API
--   team           Pracownicy: dodawanie, hasła tymczasowe, stanowisko osoby, usuwanie
--   positions      Stanowiska: tworzenie, zmiana uprawnień, usuwanie
--
-- Bez eskalacji: nadać, zmienić albo odebrać można tylko to, co się samemu ma. Stanowisko z uprawnieniami, których
-- osoba nie ma, jest dla niej tylko do odczytu, tak samo jak osoby na takim stanowisku. Własnego stanowiska nie
-- zmienia się samemu (ani przypisania, ani uprawnień), więc ostatni Administrator zawsze zostaje.
--
-- Funkcje `dev_*` z 0111–0118 sprawdzały tylko członkostwo (`private.require_table_dev()`); blok na końcu migracji
-- podmienia to wywołanie na `private.require_dev_permission('{…}')` w ich obecnej treści (`pg_get_functiondef`),
-- bez przepisywania ich tutaj. Zdalne sterowanie, liczby w pasku TableDev i zrzuty zgłoszeń dostały sprawdzenie
-- w treści niżej.

-- ---------------------------------------------------------------
-- Stanowiska
-- ---------------------------------------------------------------

create table if not exists private.dev_positions (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (char_length(btrim(name)) between 1 and 40),
  permissions  text[] not null default '{}',
  system_key   text unique,
  created_at   timestamptz not null default now(),
  created_by   uuid references auth.users (id) on delete set null
);

create unique index if not exists dev_positions_name on private.dev_positions (lower(btrim(name)));

alter table private.dev_positions enable row level security;

insert into private.dev_positions (name, system_key)
values ('Administrator', 'admin')
on conflict (system_key) do nothing;

-- Bez stanowiska (wpis sprzed 0119 albo dodany ręcznie) = Administrator.
alter table private.table_devs
  add column if not exists position_id uuid references private.dev_positions (id) on delete restrict;

update private.table_devs
set position_id = (select id from private.dev_positions where system_key = 'admin')
where position_id is null;

-- Wszystkie uprawnienia TableDev. Nowe dopisujemy tu i w `DevPermission` w apps/dev/lib/data.dart.
create or replace function private.dev_all_permissions()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array['restaurants', 'owner_details', 'requests', 'remote', 'reports', 'integrations', 'team', 'positions']
$$;

create or replace function private.dev_permission_label(p_permission text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_permission
    when 'restaurants' then 'Lokale'
    when 'owner_details' then 'Dane właściciela'
    when 'requests' then 'Zgłoszenia ze strony'
    when 'remote' then 'Zdalne sterowanie'
    when 'reports' then 'Błędy i problemy'
    when 'integrations' then 'Integracje'
    when 'team' then 'Pracownicy'
    when 'positions' then 'Stanowiska'
    else p_permission
  end
$$;

-- Uprawnienia stanowiska: Administrator i brak stanowiska = wszystkie, inne tylko znane klucze.
create or replace function private.dev_position_permissions(p_position_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (
      select case
        when p.system_key = 'admin' then private.dev_all_permissions()
        else array(select x from unnest(p.permissions) x where x = any(private.dev_all_permissions()) order by x)
      end
      from private.dev_positions p
      where p.id = p_position_id
    ),
    case when p_position_id is null then private.dev_all_permissions() end
  )
$$;

-- Uprawnienia osoby z zespołu; null, gdy nie jest w zespole albo ma jeszcze hasło tymczasowe.
create or replace function private.dev_permissions(p_user_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select private.dev_position_permissions(d.position_id)
  from private.table_devs d
  where d.user_id = p_user_id and not d.must_change_password
$$;

-- Czy zalogowana osoba ma którekolwiek z uprawnień (też w zasadach Storage).
create or replace function private.dev_can(p_any text[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.dev_permissions((select auth.uid())) && p_any, false)
$$;

create or replace function private.require_dev_permission(p_any text[])
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  if not private.dev_can(p_any) then
    raise exception 'Twoje stanowisko w zespole Table nie ma uprawnienia %.',
      (select string_agg('„' || private.dev_permission_label(x) || '”', ' ani ') from unnest(p_any) x);
  end if;
end;
$$;

revoke all on function private.dev_all_permissions() from public, anon, authenticated;
revoke all on function private.dev_permission_label(text) from public, anon, authenticated;
revoke all on function private.dev_position_permissions(uuid) from public, anon, authenticated;
revoke all on function private.dev_permissions(uuid) from public, anon, authenticated;
revoke all on function private.require_dev_permission(text[]) from public, anon, authenticated;
revoke all on function private.dev_can(text[]) from public, anon;
grant execute on function private.dev_can(text[]) to authenticated;

-- ---------------------------------------------------------------
-- Konto, zespół i stanowiska
-- ---------------------------------------------------------------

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
    'valid_until', d.temp_password_until,
    'position_id', d.position_id,
    'position', p.name,
    'permissions', to_jsonb(coalesce(private.dev_permissions(d.user_id), '{}'::text[]))
  )
  from (select 1) as one
  left join private.table_devs d on d.user_id = (select auth.uid())
  left join private.dev_positions p on p.id = d.position_id
$$;

create or replace function public.dev_team()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_dev_permission('{team,positions}');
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
        'position_id', d.position_id,
        'me', d.user_id = (select auth.uid())
      )
      order by d.added_at, lower(u.email)
    )
    from private.table_devs d
    join auth.users u on u.id = d.user_id
  ), '[]'::jsonb);
end;
$$;

create or replace function public.dev_positions()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_mine  uuid := (select d.position_id from private.table_devs d where d.user_id = (select auth.uid()));
begin
  perform private.require_dev_permission('{team,positions}');
  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'system', p.system_key is not null,
        'permissions', to_jsonb(private.dev_position_permissions(p.id)),
        'members', (select count(*) from private.table_devs d where d.position_id = p.id),
        'mine', p.id = v_mine
      )
      order by p.system_key is null, lower(p.name)
    )
    from private.dev_positions p
  ), '[]'::jsonb);
end;
$$;

-- Nowe stanowisko (p_id null) albo zmiana nazwy i uprawnień. Zwraca id.
create or replace function public.dev_save_position(p_id uuid, p_name text, p_permissions text[])
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_my     text[];
  v_name   text := btrim(coalesce(p_name, ''));
  v_perms  text[];
  v_pos    private.dev_positions%rowtype;
  v_id     uuid;
begin
  perform private.require_dev_permission('{positions}');
  v_my := private.dev_permissions((select auth.uid()));
  if v_name = '' then
    raise exception 'Wpisz nazwę stanowiska.';
  end if;
  if char_length(v_name) > 40 then
    raise exception 'Nazwa stanowiska może mieć najwyżej 40 znaków.';
  end if;
  if exists (select 1 from unnest(coalesce(p_permissions, '{}')) x where not x = any(private.dev_all_permissions())) then
    raise exception 'Nieznane uprawnienie.';
  end if;
  v_perms := array(select distinct x from unnest(coalesce(p_permissions, '{}')) x order by x);
  if not v_perms <@ v_my then
    raise exception 'Nie możesz nadać uprawnień, których sam nie masz.';
  end if;
  if exists (
    select 1 from private.dev_positions p where lower(btrim(p.name)) = lower(v_name) and p.id is distinct from p_id
  ) then
    raise exception 'Stanowisko „%” już jest.', v_name;
  end if;

  if p_id is null then
    insert into private.dev_positions (name, permissions, created_by)
    values (v_name, v_perms, (select auth.uid()))
    returning id into v_id;
    return v_id;
  end if;

  select * into v_pos from private.dev_positions where id = p_id for update;
  if not found then
    raise exception 'Tego stanowiska już nie ma.';
  end if;
  if v_pos.system_key is not null then
    raise exception 'Stanowiska „%” nie da się zmienić.', v_pos.name;
  end if;
  if exists (select 1 from private.table_devs d where d.user_id = (select auth.uid()) and d.position_id = p_id) then
    raise exception 'To Twoje stanowisko. Zmienić je może ktoś inny z uprawnieniem „Stanowiska”.';
  end if;
  if not private.dev_position_permissions(p_id) <@ v_my then
    raise exception 'To stanowisko ma uprawnienia, których nie masz, więc nie możesz go zmienić.';
  end if;
  update private.dev_positions set name = v_name, permissions = v_perms where id = p_id;
  return p_id;
end;
$$;

create or replace function public.dev_delete_position(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pos     private.dev_positions%rowtype;
  v_people  integer;
begin
  perform private.require_dev_permission('{positions}');
  select * into v_pos from private.dev_positions where id = p_id for update;
  if not found then
    raise exception 'Tego stanowiska już nie ma.';
  end if;
  if v_pos.system_key is not null then
    raise exception 'Stanowiska „%” nie da się usunąć.', v_pos.name;
  end if;
  if not private.dev_position_permissions(p_id) <@ private.dev_permissions((select auth.uid())) then
    raise exception 'To stanowisko ma uprawnienia, których nie masz, więc nie możesz go usunąć.';
  end if;
  select count(*) into v_people from private.table_devs d where d.position_id = p_id;
  if v_people > 0 then
    raise exception 'Na tym stanowisku są osoby z zespołu (%). Najpierw przenieś je na inne stanowisko.', v_people;
  end if;
  delete from private.dev_positions where id = p_id;
end;
$$;

-- Stanowisko osoby z zespołu. Własnego zmienić nie można; obecne i nowe stanowisko muszą mieścić się
-- w uprawnieniach zmieniającego.
create or replace function public.dev_team_set_position(p_user_id uuid, p_position_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_my       text[];
  v_current  uuid;
begin
  perform private.require_dev_permission('{team}');
  v_my := private.dev_permissions((select auth.uid()));
  if p_user_id = (select auth.uid()) then
    raise exception 'Nie możesz zmienić własnego stanowiska.';
  end if;
  select d.position_id into v_current from private.table_devs d where d.user_id = p_user_id for update;
  if not found then
    raise exception 'Tej osoby nie ma już w zespole.';
  end if;
  if not exists (select 1 from private.dev_positions p where p.id = p_position_id) then
    raise exception 'Tego stanowiska już nie ma.';
  end if;
  if not private.dev_position_permissions(v_current) <@ v_my then
    raise exception 'Ta osoba ma uprawnienia, których nie masz, więc nie możesz zmienić jej stanowiska.';
  end if;
  if not private.dev_position_permissions(p_position_id) <@ v_my then
    raise exception 'Nie możesz nadać stanowiska z uprawnieniami, których sam nie masz.';
  end if;
  update private.table_devs set position_id = p_position_id where user_id = p_user_id;
end;
$$;

create or replace function public.dev_team_remove(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_position  uuid;
begin
  perform private.require_dev_permission('{team}');
  if p_user_id = (select auth.uid()) then
    raise exception 'Nie możesz usunąć siebie z zespołu.';
  end if;
  select d.position_id into v_position from private.table_devs d where d.user_id = p_user_id for update;
  if not found then
    raise exception 'Tej osoby nie ma już w zespole.';
  end if;
  if not private.dev_position_permissions(v_position) <@ private.dev_permissions((select auth.uid())) then
    raise exception 'Ta osoba ma uprawnienia, których nie masz, więc nie możesz jej usunąć.';
  end if;
  delete from private.table_devs where user_id = p_user_id;
  update private.dev_remote_sessions set ended_at = now() where user_id = p_user_id and ended_at is null;
end;
$$;

-- Dla funkcji Edge `tabledev-team` (tylko rola serwisowa), przed założeniem konta albo nadaniem hasła: czy
-- p_added_by może dodać osobę na stanowisku p_position_id albo nadać hasło tymczasowe osobie p_user_id z zespołu.
create or replace function public.dev_team_check(p_added_by uuid, p_position_id uuid default null, p_user_id uuid default null)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_my       text[] := private.dev_permissions(p_added_by);
  v_current  uuid;
begin
  if v_my is null or not 'team' = any(v_my) then
    raise exception 'Twoje stanowisko w zespole Table nie ma uprawnienia „Pracownicy”.';
  end if;
  if p_position_id is not null then
    if not exists (select 1 from private.dev_positions p where p.id = p_position_id) then
      raise exception 'Tego stanowiska już nie ma.';
    end if;
    if not private.dev_position_permissions(p_position_id) <@ v_my then
      raise exception 'Nie możesz nadać stanowiska z uprawnieniami, których sam nie masz.';
    end if;
    return;
  end if;
  select d.position_id into v_current from private.table_devs d where d.user_id = p_user_id;
  if not found then
    raise exception 'Wybierz stanowisko.';
  end if;
  if not private.dev_position_permissions(v_current) <@ v_my then
    raise exception 'Ta osoba ma uprawnienia, których nie masz, więc nie możesz nadać jej hasła.';
  end if;
end;
$$;

-- Jak w 0118, ze stanowiskiem: nowa osoba dostaje p_position_id, nowe hasło dla osoby z zespołu zostawia jej
-- stanowisko (p_position_id null).
drop function if exists public.dev_team_register(uuid, uuid, boolean);

create or replace function public.dev_team_register(
  p_user_id uuid, p_added_by uuid, p_temporary boolean, p_position_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_until  timestamptz := case when p_temporary then now() + interval '7 days' end;
begin
  perform public.dev_team_check(p_added_by, p_position_id, case when p_position_id is null then p_user_id end);
  insert into private.table_devs
    (user_id, added_by, must_change_password, temp_password_hash, temp_password_until, position_id)
  select u.id, p_added_by, p_temporary, case when p_temporary then u.encrypted_password end, v_until, p_position_id
  from auth.users u
  where u.id = p_user_id
  on conflict (user_id) do update
    set must_change_password = excluded.must_change_password,
        temp_password_hash = excluded.temp_password_hash,
        temp_password_until = excluded.temp_password_until,
        position_id = coalesce(excluded.position_id, private.table_devs.position_id);
  if not found then
    raise exception 'Nie ma takiego konta.';
  end if;
  return jsonb_build_object('user_id', p_user_id, 'valid_until', v_until);
end;
$$;

revoke all on function public.dev_positions() from public, anon;
revoke all on function public.dev_save_position(uuid, text, text[]) from public, anon;
revoke all on function public.dev_delete_position(uuid) from public, anon;
revoke all on function public.dev_team_set_position(uuid, uuid) from public, anon;
grant execute on function public.dev_positions() to authenticated;
grant execute on function public.dev_save_position(uuid, text, text[]) to authenticated;
grant execute on function public.dev_delete_position(uuid) to authenticated;
grant execute on function public.dev_team_set_position(uuid, uuid) to authenticated;

revoke all on function public.dev_team_check(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function public.dev_team_register(uuid, uuid, boolean, uuid) from public, anon, authenticated;
grant execute on function public.dev_team_check(uuid, uuid, uuid) to service_role;
grant execute on function public.dev_team_register(uuid, uuid, boolean, uuid) to service_role;

-- ---------------------------------------------------------------
-- Zdalne sterowanie, liczby w pasku i zrzuty zgłoszeń
-- ---------------------------------------------------------------

-- Jak w 0118 i do tego uprawnienie „Zdalne sterowanie”: odebrane w trakcie sesji od razu odbiera prawa w lokalu.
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
      and 'remote' = any(private.dev_position_permissions(d.position_id))
  )
$$;

revoke all on function private.dev_remote(uuid) from public, anon, authenticated;

-- Kropki w pasku TableDev: tylko z części, do których stanowisko ma dostęp.
create or replace function public.dev_badges()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_my  text[];
begin
  perform private.require_table_dev();
  v_my := private.dev_permissions((select auth.uid()));
  return jsonb_build_object(
    'reports_new', case when 'reports' = any(v_my)
      then (select count(*) from public.bug_reports b where b.status = 'new') else 0 end,
    'restaurants_pending', case when 'requests' = any(v_my) then (
      select count(*) from public.restaurants r
      where r.first_listed_at is null
        and not exists (
          select 1 from private.restaurant_verifications v where v.restaurant_id = r.id and v.status = 'rejected'
        )
    ) else 0 end,
    'pro_pending', case when 'requests' = any(v_my)
      then (select count(*) from private.pro_orders po where po.status = 'pending') else 0 end
  );
end;
$$;

alter policy "Zespół Table widzi zrzuty zgłoszeń" on storage.objects
  using (bucket_id = 'app-reports' and (select private.dev_can('{reports}')));
alter policy "Zespół Table usuwa zrzuty zgłoszeń" on storage.objects
  using (bucket_id = 'app-reports' and (select private.dev_can('{reports}')));

-- ---------------------------------------------------------------
-- Uprawnienia w pozostałych funkcjach `dev_*`
-- ---------------------------------------------------------------

do $$
declare
  r      record;
  v_def  text;
  v_done integer := 0;
begin
  for r in
    select p.oid, m.perms, n.nspname || '.' || p.proname as fn
    from (values
      ('public', 'dev_search_restaurants', '{restaurants}'),
      ('public', 'dev_restaurants_home', '{restaurants}'),
      ('public', 'dev_remember_restaurant', '{restaurants,requests}'),
      ('public', 'dev_restaurant', '{restaurants,requests}'),
      ('private', 'dev_view_start', '{restaurants,requests}'),
      ('public', 'dev_set_owner_details', '{owner_details}'),
      ('public', 'dev_site_requests', '{requests}'),
      ('public', 'dev_verify_restaurant', '{requests}'),
      ('public', 'dev_reject_restaurant', '{requests}'),
      ('public', 'dev_activate_pro', '{requests}'),
      ('public', 'dev_reject_pro', '{requests}'),
      ('public', 'dev_remote_start', '{remote}'),
      ('public', 'dev_remote_history', '{remote}'),
      ('public', 'dev_reports', '{reports}'),
      ('public', 'dev_report', '{reports}'),
      ('public', 'dev_set_report', '{reports}'),
      ('public', 'dev_report_counts', '{reports}'),
      ('public', 'dev_webhooks', '{integrations}'),
      ('public', 'dev_save_webhook', '{integrations}'),
      ('public', 'dev_delete_webhook', '{integrations}'),
      ('public', 'dev_test_webhook', '{integrations}'),
      ('public', 'dev_api_tokens', '{integrations}'),
      ('public', 'dev_create_api_token', '{integrations}'),
      ('public', 'dev_revoke_api_token', '{integrations}')
    ) as m (schema_name, fn_name, perms)
    join pg_namespace n on n.nspname = m.schema_name
    join pg_proc p on p.pronamespace = n.oid and p.proname = m.fn_name
  loop
    v_def := pg_get_functiondef(r.oid);
    if (char_length(v_def) - char_length(replace(v_def, 'private.require_table_dev()', '')))
       / char_length('private.require_table_dev()') <> 1 then
      raise exception 'Funkcja % nie ma dokładnie jednego private.require_table_dev().', r.fn;
    end if;
    execute replace(v_def, 'private.require_table_dev()', format('private.require_dev_permission(%L)', r.perms));
    v_done := v_done + 1;
  end loop;
  if v_done <> 24 then
    raise exception 'Uprawnienia dostały % funkcje zamiast 24.', v_done;
  end if;
end;
$$;
