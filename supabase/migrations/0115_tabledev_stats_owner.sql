-- Table · migracja 0115 (11.12.2026)
-- TableDev (prośby użytkownika: „w TableDev daj możliwość wpisywania »Dane właściciela«” i „dodaj możliwość
-- podpatrzenia wszystkich statystyk restauracji w danej restauracji”).
--
-- 1. Podgląd statystyk lokalu przez zespół Table, tylko do odczytu. Funkcje `dev_*` poniżej sprawdzają, czy konto jest
--    w `private.table_devs`, zapisują na czas transakcji, który lokal jest oglądany (`tabledev.view_restaurant`),
--    i wołają te same funkcje co panel (`panel_stats`, `panel_occasion_stats`, `panel_sales_stats`,
--    `panel_inventory_usage`, `panel_team_stats`, `panel_team_summary`, `panel_business_day`). Sprawdzenia panelu
--    (`private.has_permission`, `private.require_staff` na poziomie obsługi) przepuszczają wtedy osobę z zespołu, ale
--    tylko dla tego lokalu i tylko w tej transakcji. Nic tu nie zapisuje: znacznik ustawiają wyłącznie te funkcje
--    odczytu i zdejmują go przed końcem.
-- 2. Dane właściciela (`restaurant_owner_details`, 0043) zmienia zespół Table: `dev_set_owner_details` z tymi samymi
--    sprawdzeniami co `panel_set_owner_details` (ta zostaje tylko dla roli serwisowej, 0044).

-- Czy osoba z zespołu Table ogląda teraz ten lokal przez funkcję `dev_*`. Bez znacznika od razu „nie” (bez
-- zapytania o zespół), bo `has_permission` i `require_staff` wołają to przy każdym sprawdzeniu w panelu.
create or replace function private.dev_viewing(p_restaurant_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if coalesce(current_setting('tabledev.view_restaurant', true), '') <> p_restaurant_id::text then
    return false;
  end if;
  return private.is_table_dev();
end;
$$;

revoke all on function private.dev_viewing(uuid) from public, anon, authenticated;

create or replace function private.has_permission(p_restaurant_id uuid, p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.has_staff_role(p_restaurant_id, 'manager')
    or (
      private.has_staff_role(p_restaurant_id)
      and exists (
        select 1
        from public.staff_members m
        where m.restaurant_id = p_restaurant_id
          and m.user_id = (select auth.uid())
          and m.active
          and p_permission = any (private.member_permissions(m.id))
      )
    )
    -- Podgląd statystyk w TableDev (0115).
    or private.dev_viewing(p_restaurant_id)
$$;

create or replace function private.require_staff(p_restaurant_id uuid, p_min public.staff_role default 'staff')
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'Zaloguj się do panelu restauracji.';
  end if;
  if not private.has_staff_role(p_restaurant_id, p_min)
     -- Podgląd statystyk w TableDev (0115): tylko poziom obsługi, nigdy kierownika ani właściciela.
     and not (p_min = 'staff' and private.dev_viewing(p_restaurant_id)) then
    raise exception 'Nie masz uprawnień do tej operacji w tym lokalu.';
  end if;
end;
$$;

-- Każda funkcja podglądu: sprawdzenie zespołu i lokalu, znacznik, wynik funkcji panelu, zdjęcie znacznika.
create or replace function private.dev_view_start(p_restaurant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  if not exists (select 1 from public.restaurants r where r.id = p_restaurant_id) then
    raise exception 'Nie ma takiego lokalu.';
  end if;
end;
$$;

revoke all on function private.dev_view_start(uuid) from public, anon, authenticated;

create or replace function public.dev_stats(p_restaurant_id uuid, p_days integer default 30)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  select coalesce(jsonb_agg(to_jsonb(s) order by s.day), '[]'::jsonb) into v
  from public.panel_stats(p_restaurant_id, p_days) s;
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_occasion_stats(p_restaurant_id uuid, p_days integer default 30)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  select coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) into v
  from public.panel_occasion_stats(p_restaurant_id, p_days) s;
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_sales_stats(
  p_restaurant_id uuid,
  p_days integer,
  p_kinds text[] default null,
  p_members text[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  v := public.panel_sales_stats(p_restaurant_id, p_days, p_kinds, p_members);
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_inventory_usage(p_restaurant_id uuid, p_days integer default 30)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  v := public.panel_inventory_usage(p_restaurant_id, p_days);
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_team_stats(
  p_restaurant_id uuid,
  p_days integer default 30,
  p_month date default null,
  p_from timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  select coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) into v
  from public.panel_team_stats(p_restaurant_id, p_days, p_month, p_from) s;
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_team_summary(
  p_restaurant_id uuid,
  p_days integer default 30,
  p_month date default null,
  p_from timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  v := public.panel_team_summary(p_restaurant_id, p_days, p_month, p_from);
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

create or replace function public.dev_business_day(p_restaurant_id uuid, p_day date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.dev_view_start(p_restaurant_id);
  perform set_config('tabledev.view_restaurant', p_restaurant_id::text, true);
  v := public.panel_business_day(p_restaurant_id, p_day);
  perform set_config('tabledev.view_restaurant', '', true);
  return v;
end;
$$;

-- Dane właściciela z TableDev. Te same zasady co w panelu: NIP 10 cyfr, poprawny e-mail, telefon od 9 cyfr,
-- puste pola czyszczą wartość.
create or replace function public.dev_set_owner_details(
  p_restaurant_id uuid,
  p_owner_name text,
  p_owner_phone text,
  p_owner_email text,
  p_company_name text,
  p_nip text,
  p_company_address text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_nip    text := nullif(regexp_replace(coalesce(p_nip, ''), '[^0-9]', '', 'g'), '');
  v_email  text := nullif(lower(btrim(coalesce(p_owner_email, ''))), '');
  v_phone  text := nullif(regexp_replace(coalesce(p_owner_phone, ''), '[^0-9+]', '', 'g'), '');
begin
  perform private.require_table_dev();
  if not exists (select 1 from public.restaurants r where r.id = p_restaurant_id) then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  if v_nip is not null and length(v_nip) <> 10 then
    raise exception 'NIP ma 10 cyfr.';
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Sprawdź adres e-mail właściciela.';
  end if;
  if v_phone is not null and length(regexp_replace(v_phone, '[^0-9]', '', 'g')) < 9 then
    raise exception 'Telefon właściciela ma co najmniej 9 cyfr.';
  end if;

  insert into public.restaurant_owner_details as d (
    restaurant_id, owner_name, owner_phone, owner_email, company_name, nip, company_address, updated_at, updated_by
  )
  values (
    p_restaurant_id,
    nullif(btrim(coalesce(p_owner_name, '')), ''),
    v_phone,
    v_email,
    nullif(btrim(coalesce(p_company_name, '')), ''),
    v_nip,
    nullif(btrim(coalesce(p_company_address, '')), ''),
    now(),
    (select auth.uid())
  )
  on conflict (restaurant_id) do update
  set owner_name = excluded.owner_name,
      owner_phone = excluded.owner_phone,
      owner_email = excluded.owner_email,
      company_name = excluded.company_name,
      nip = excluded.nip,
      company_address = excluded.company_address,
      updated_at = excluded.updated_at,
      updated_by = excluded.updated_by;
end;
$$;

revoke all on function public.dev_stats(uuid, integer) from public, anon;
revoke all on function public.dev_occasion_stats(uuid, integer) from public, anon;
revoke all on function public.dev_sales_stats(uuid, integer, text[], text[]) from public, anon;
revoke all on function public.dev_inventory_usage(uuid, integer) from public, anon;
revoke all on function public.dev_team_stats(uuid, integer, date, timestamptz) from public, anon;
revoke all on function public.dev_team_summary(uuid, integer, date, timestamptz) from public, anon;
revoke all on function public.dev_business_day(uuid, date) from public, anon;
revoke all on function public.dev_set_owner_details(uuid, text, text, text, text, text, text) from public, anon;
grant execute on function public.dev_stats(uuid, integer) to authenticated;
grant execute on function public.dev_occasion_stats(uuid, integer) to authenticated;
grant execute on function public.dev_sales_stats(uuid, integer, text[], text[]) to authenticated;
grant execute on function public.dev_inventory_usage(uuid, integer) to authenticated;
grant execute on function public.dev_team_stats(uuid, integer, date, timestamptz) to authenticated;
grant execute on function public.dev_team_summary(uuid, integer, date, timestamptz) to authenticated;
grant execute on function public.dev_business_day(uuid, date) to authenticated;
grant execute on function public.dev_set_owner_details(uuid, text, text, text, text, text, text) to authenticated;
