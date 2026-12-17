-- TableDev: CEO, imię i nazwisko w zespole, odświeżanie panelu przy zdalnym sterowaniu i Statystyki (17.12.2026,
-- prośba użytkownika):
--   „stanowisko »Administrator« zmień na »CEO«”,
--   „dodaj możliwość wpisania imienia i nazwiska przy dodawaniu pracownika”,
--   „»Zdalne sterowanie« w TableDev nie działa, nie zmienia nic a ma zmieniać”,
--   „dodaj nową zakładkę »Statystyki« – główne statystyki mają opierać się na całym Table, czyli bardzo obszerne
--    informacje na temat pieniędzy, które wydajemy albo otrzymujemy, jakieś średnie itd., druga zakładka będzie
--    natomiast o lokalach: ile dzisiaj wszystkie lokale zarobiły, ile ich jest itd.”
--
-- Zdalne sterowanie zapisywało zmiany (np. 16.12 wyłączenie dania w REVE), ale otwarty w lokalu panel ich nie
-- pobierał: menu i większość danych panel czyta raz i odświeża dopiero po ponownym wejściu albo wcale. Teraz TableDev
-- po każdej zmianie w zdalnym panelu wysyła sygnał na prywatny kanał Realtime `panel-sync:<lokal>`, a panel lokalu
-- (od nowej wersji) pobiera wtedy od nowa to, co ma na ekranie. Kanał czytają i piszą tylko osoby obsługi lokalu
-- i TableDev w otwartej sesji zdalnego sterowania (`private.has_staff_role`, które ją uwzględnia od 0118).
-- Które funkcje coś zmieniają, TableDev bierze z bazy (`dev_panel_write_functions`: funkcje `panel_*` bez
-- STABLE), więc samo czytanie nie odświeża panelu w lokalu.
--
-- Statystyki: pieniędzy Table baza dotąd nie znała, więc doszła księga przychodów i kosztów wpisywanych ręcznie
-- (`private.dev_finance_entries`, także stałe co miesiąc). Przychód z planu Pro liczy się sam z lokali z Pro
-- (1000 zł netto miesięcznie, decyzja z 3.12.2026). Lokale: liczby lokali i obrót wszystkich lokali z zamówień
-- (jak „Obrót” w statystykach panelu). Nowe uprawnienia: `finances` (Finanse Table) i `stats` (Statystyki lokali);
-- CEO ma je jak każde uprawnienie.

-- ---------------------------------------------------------------
-- CEO
-- ---------------------------------------------------------------

update private.dev_positions set name = 'CEO' where system_key = 'admin';

-- ---------------------------------------------------------------
-- Uprawnienia
-- ---------------------------------------------------------------

create or replace function private.dev_all_permissions()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array['restaurants', 'owner_details', 'requests', 'remote', 'reports', 'integrations', 'team', 'positions',
               'finances', 'stats']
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
    when 'finances' then 'Finanse Table'
    when 'stats' then 'Statystyki lokali'
    else p_permission
  end
$$;

-- ---------------------------------------------------------------
-- Imię i nazwisko
-- ---------------------------------------------------------------

alter table private.table_devs add column if not exists full_name text
  check (full_name is null or char_length(btrim(full_name)) between 1 and 80);

create or replace function private.dev_clean_name(p_name text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_name  text := nullif(regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'), '');
begin
  if v_name is not null and char_length(v_name) > 80 then
    raise exception 'Imię i nazwisko może mieć najwyżej 80 znaków.';
  end if;
  return v_name;
end;
$$;

revoke all on function private.dev_clean_name(text) from public, anon, authenticated;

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
    'full_name', d.full_name,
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
        'full_name', d.full_name,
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

-- Imię i nazwisko osoby z zespołu: swoje zmienia każdy, cudze osoba z uprawnieniem „Pracownicy”. Puste usuwa.
create or replace function public.dev_team_set_name(p_user_id uuid, p_full_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name  text := private.dev_clean_name(p_full_name);
begin
  if p_user_id is distinct from (select auth.uid()) then
    perform private.require_dev_permission('{team}');
  elsif not private.is_table_dev() then
    raise exception 'To konto nie należy do zespołu Table.';
  end if;
  update private.table_devs set full_name = v_name where user_id = p_user_id;
  if not found then
    raise exception 'Tej osoby nie ma już w zespole.';
  end if;
end;
$$;

revoke all on function public.dev_team_set_name(uuid, text) from public, anon;
grant execute on function public.dev_team_set_name(uuid, text) to authenticated;

-- Jak w 0119, z imieniem i nazwiskiem (p_full_name null zostawia zapisane). Starsza funkcja Edge woła ją bez
-- p_full_name i dalej działa.
drop function if exists public.dev_team_register(uuid, uuid, boolean, uuid);

create or replace function public.dev_team_register(
  p_user_id uuid, p_added_by uuid, p_temporary boolean, p_position_id uuid default null, p_full_name text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_until  timestamptz := case when p_temporary then now() + interval '7 days' end;
  v_name   text := private.dev_clean_name(p_full_name);
begin
  perform public.dev_team_check(p_added_by, p_position_id, case when p_position_id is null then p_user_id end);
  insert into private.table_devs
    (user_id, added_by, must_change_password, temp_password_hash, temp_password_until, position_id, full_name)
  select u.id, p_added_by, p_temporary, case when p_temporary then u.encrypted_password end, v_until, p_position_id,
         v_name
  from auth.users u
  where u.id = p_user_id
  on conflict (user_id) do update
    set must_change_password = excluded.must_change_password,
        temp_password_hash = excluded.temp_password_hash,
        temp_password_until = excluded.temp_password_until,
        position_id = coalesce(excluded.position_id, private.table_devs.position_id),
        full_name = coalesce(excluded.full_name, private.table_devs.full_name);
  if not found then
    raise exception 'Nie ma takiego konta.';
  end if;
  return jsonb_build_object('user_id', p_user_id, 'valid_until', v_until);
end;
$$;

revoke all on function public.dev_team_register(uuid, uuid, boolean, uuid, text) from public, anon, authenticated;
grant execute on function public.dev_team_register(uuid, uuid, boolean, uuid, text) to service_role;

-- ---------------------------------------------------------------
-- Zdalne sterowanie: odświeżanie panelu w lokalu
-- ---------------------------------------------------------------

-- Kanał `panel-sync:<id lokalu>`: tylko obsługa lokalu i TableDev w otwartej sesji zdalnego sterowania.
create or replace function private.panel_sync_allowed(p_topic text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_topic is null
     or p_topic !~ '^panel-sync:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  return private.has_staff_role(substring(p_topic from 12)::uuid, 'staff');
end;
$$;

revoke all on function private.panel_sync_allowed(text) from public, anon;
grant execute on function private.panel_sync_allowed(text) to authenticated;

drop policy if exists panel_sync_receive on realtime.messages;
create policy panel_sync_receive on realtime.messages
  for select to authenticated
  using (realtime.messages.extension = 'broadcast' and private.panel_sync_allowed((select realtime.topic())));

drop policy if exists panel_sync_send on realtime.messages;
create policy panel_sync_send on realtime.messages
  for insert to authenticated
  with check (realtime.messages.extension = 'broadcast' and private.panel_sync_allowed((select realtime.topic())));

-- Funkcje panelu, które coś zmieniają (bez STABLE). TableDev odświeża panel w lokalu tylko po nich.
create or replace function public.dev_panel_write_functions()
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_dev_permission('{remote}');
  return coalesce((
    select array_agg(p.proname::text order by p.proname)
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'panel\_%' and p.provolatile = 'v'
  ), '{}'::text[]);
end;
$$;

revoke all on function public.dev_panel_write_functions() from public, anon;
grant execute on function public.dev_panel_write_functions() to authenticated;

-- ---------------------------------------------------------------
-- Finanse Table
-- ---------------------------------------------------------------

-- Przychody i koszty Table wpisywane w TableDev. Kwota netto w groszach, VAT osobno (null: bez VAT albo zw.).
-- Stały wpis (`recurring`) powtarza się co miesiąc od `occurred_on` do `ends_on` (null: do dziś), np. serwery albo
-- wynagrodzenia. `restaurant_id`: wpis dotyczy lokalu (np. wpłata za Pro).
create table if not exists private.dev_finance_entries (
  id             uuid primary key default gen_random_uuid(),
  kind           text not null check (kind in ('income', 'expense')),
  category       text not null check (char_length(btrim(category)) between 1 and 40),
  title          text not null check (char_length(btrim(title)) between 1 and 120),
  amount_grosze  bigint not null check (amount_grosze between 1 and 100000000000),
  vat_rate       smallint check (vat_rate in (0, 5, 8, 23)),
  occurred_on    date not null,
  recurring      boolean not null default false,
  ends_on        date,
  restaurant_id  uuid references public.restaurants (id) on delete set null,
  note           text check (note is null or char_length(note) <= 500),
  created_by     uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  check (ends_on is null or (recurring and ends_on >= occurred_on))
);

create index if not exists dev_finance_entries_day on private.dev_finance_entries (occurred_on);

alter table private.dev_finance_entries enable row level security;

-- Wystąpienia wpisów do dnia p_until włącznie: zwykły wpis raz, stały co miesiąc (31. w krótszym miesiącu to
-- ostatni dzień miesiąca).
create or replace function private.dev_finance_occurrences(p_until date)
returns table (entry_id uuid, kind text, category text, amount_grosze bigint, vat_grosze bigint, on_day date)
language sql
stable
set search_path = ''
as $$
  select e.id, e.kind, e.category, e.amount_grosze,
         coalesce(round(e.amount_grosze * e.vat_rate / 100.0)::bigint, 0), e.occurred_on
  from private.dev_finance_entries e
  where not e.recurring and e.occurred_on <= p_until
  union all
  select e.id, e.kind, e.category, e.amount_grosze,
         coalesce(round(e.amount_grosze * e.vat_rate / 100.0)::bigint, 0),
         (e.occurred_on + make_interval(months => g.n))::date
  from private.dev_finance_entries e
  cross join lateral generate_series(
    0,
    (extract(year from age(least(coalesce(e.ends_on, p_until), p_until), e.occurred_on)) * 12
     + extract(month from age(least(coalesce(e.ends_on, p_until), p_until), e.occurred_on)))::integer
  ) as g(n)
  where e.recurring and e.occurred_on <= least(coalesce(e.ends_on, p_until), p_until)
$$;

revoke all on function private.dev_finance_occurrences(date) from public, anon, authenticated;

-- Finanse w okresie od p_from do p_to (stałe wpisy liczą się najwyżej do dziś): sumy, VAT, kategorie, 12 miesięcy
-- do miesiąca p_to, stałe miesięczne kwoty, wpisy z okresu i plan Pro.
create or replace function public.dev_finances(p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today  date := (now() at time zone 'Europe/Warsaw')::date;
  v_until  date;
  v_month  date;
begin
  perform private.require_dev_permission('{finances}');
  if p_from is null or p_to is null or p_to < p_from then
    raise exception 'Wybierz poprawny okres.';
  end if;
  if p_to - p_from > 3700 then
    raise exception 'Okres może mieć najwyżej 10 lat.';
  end if;
  v_until := greatest(p_to, v_today);
  v_month := date_trunc('month', p_to)::date;

  return (
    with occ as (
      select o.* from private.dev_finance_occurrences(v_until) o
      join private.dev_finance_entries e on e.id = o.entry_id
      where not e.recurring or o.on_day <= v_today
    ),
    cur as (select * from occ where on_day between p_from and p_to),
    pro as (
      select count(*) filter (where r.plan = 'pro' and not r.is_example) as paying,
             count(*) filter (where not r.is_example) as restaurants
      from public.restaurants r
    ),
    pending as (
      select count(*) as orders, coalesce(sum(po.price_net_grosze), 0) as value
      from private.pro_orders po
      where po.status = 'pending'
    )
    select jsonb_build_object(
      'from', p_from,
      'to', p_to,
      'income', coalesce((select sum(amount_grosze) from cur where kind = 'income'), 0),
      'expense', coalesce((select sum(amount_grosze) from cur where kind = 'expense'), 0),
      'income_count', (select count(*) from cur where kind = 'income'),
      'expense_count', (select count(*) from cur where kind = 'expense'),
      'vat_income', coalesce((select sum(vat_grosze) from cur where kind = 'income'), 0),
      'vat_expense', coalesce((select sum(vat_grosze) from cur where kind = 'expense'), 0),
      'categories', (
        select coalesce(jsonb_agg(jsonb_build_object('kind', x.kind, 'category', x.category, 'total', x.total,
                                                     'count', x.n) order by x.total desc), '[]'::jsonb)
        from (select kind, category, sum(amount_grosze) as total, count(*) as n from cur group by 1, 2) x
      ),
      'monthly', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'month', m.month,
          'income', coalesce((select sum(o.amount_grosze) from occ o
                              where o.kind = 'income' and date_trunc('month', o.on_day) = m.month), 0),
          'expense', coalesce((select sum(o.amount_grosze) from occ o
                               where o.kind = 'expense' and date_trunc('month', o.on_day) = m.month), 0)
        ) order by m.month), '[]'::jsonb)
        from (select (v_month - make_interval(months => g))::date as month from generate_series(0, 11) g) m
      ),
      'recurring_income', coalesce((
        select sum(e.amount_grosze) from private.dev_finance_entries e
        where e.recurring and e.kind = 'income' and e.occurred_on <= v_today
          and (e.ends_on is null or e.ends_on >= v_today)
      ), 0),
      'recurring_expense', coalesce((
        select sum(e.amount_grosze) from private.dev_finance_entries e
        where e.recurring and e.kind = 'expense' and e.occurred_on <= v_today
          and (e.ends_on is null or e.ends_on >= v_today)
      ), 0),
      'entries', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'id', e.id,
          'kind', e.kind,
          'category', e.category,
          'title', e.title,
          'amount', e.amount_grosze,
          'vat_rate', e.vat_rate,
          'occurred_on', e.occurred_on,
          'recurring', e.recurring,
          'ends_on', e.ends_on,
          'restaurant_id', e.restaurant_id,
          'restaurant', r.name,
          'note', e.note,
          'added_by', private.dev_user_email(e.created_by),
          'times', c.n,
          'total', c.total,
          'last_on', c.last_on
        ) order by c.last_on desc, e.created_at desc), '[]'::jsonb)
        from private.dev_finance_entries e
        join (select entry_id, count(*) as n, sum(amount_grosze) as total, max(on_day) as last_on
              from cur group by entry_id) c on c.entry_id = e.id
        left join public.restaurants r on r.id = e.restaurant_id
      ),
      'category_names', (
        select coalesce(jsonb_agg(distinct e.category), '[]'::jsonb) from private.dev_finance_entries e
      ),
      'pro_price', 100000,
      'pro_restaurants', (select paying from pro),
      'restaurants', (select restaurants from pro),
      'pro_pending', (select orders from pending),
      'pro_pending_value', (select value from pending)
    )
  );
end;
$$;

-- Nowy wpis (p_id null) albo zmiana. Zwraca id.
create or replace function public.dev_save_finance_entry(
  p_id uuid,
  p_kind text,
  p_category text,
  p_title text,
  p_amount_grosze bigint,
  p_vat_rate smallint,
  p_occurred_on date,
  p_recurring boolean,
  p_ends_on date,
  p_restaurant_id uuid,
  p_note text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_category  text := btrim(coalesce(p_category, ''));
  v_title     text := btrim(coalesce(p_title, ''));
  v_note      text := nullif(btrim(coalesce(p_note, '')), '');
  v_id        uuid;
begin
  perform private.require_dev_permission('{finances}');
  if p_kind is null or p_kind not in ('income', 'expense') then
    raise exception 'Wybierz przychód albo koszt.';
  end if;
  if v_title = '' then
    raise exception 'Wpisz nazwę.';
  end if;
  if char_length(v_title) > 120 then
    raise exception 'Nazwa może mieć najwyżej 120 znaków.';
  end if;
  if v_category = '' then
    raise exception 'Wpisz kategorię.';
  end if;
  if char_length(v_category) > 40 then
    raise exception 'Kategoria może mieć najwyżej 40 znaków.';
  end if;
  if p_amount_grosze is null or p_amount_grosze < 1 or p_amount_grosze > 100000000000 then
    raise exception 'Wpisz kwotę większą od zera.';
  end if;
  if p_vat_rate is not null and p_vat_rate not in (0, 5, 8, 23) then
    raise exception 'Stawka VAT może być 0, 5, 8 albo 23%%.';
  end if;
  if p_occurred_on is null then
    raise exception 'Wybierz dzień.';
  end if;
  if p_ends_on is not null and (not coalesce(p_recurring, false) or p_ends_on < p_occurred_on) then
    raise exception 'Koniec stałego wpisu musi być po jego początku.';
  end if;
  if char_length(coalesce(v_note, '')) > 500 then
    raise exception 'Notatka może mieć najwyżej 500 znaków.';
  end if;
  if p_restaurant_id is not null and not exists (select 1 from public.restaurants r where r.id = p_restaurant_id) then
    raise exception 'Tego lokalu już nie ma.';
  end if;

  if p_id is null then
    insert into private.dev_finance_entries
      (kind, category, title, amount_grosze, vat_rate, occurred_on, recurring, ends_on, restaurant_id, note, created_by)
    values
      (p_kind, v_category, v_title, p_amount_grosze, p_vat_rate, p_occurred_on, coalesce(p_recurring, false),
       p_ends_on, p_restaurant_id, v_note, (select auth.uid()))
    returning id into v_id;
    return v_id;
  end if;

  update private.dev_finance_entries
  set kind = p_kind, category = v_category, title = v_title, amount_grosze = p_amount_grosze, vat_rate = p_vat_rate,
      occurred_on = p_occurred_on, recurring = coalesce(p_recurring, false), ends_on = p_ends_on,
      restaurant_id = p_restaurant_id, note = v_note, updated_at = now()
  where id = p_id;
  if not found then
    raise exception 'Tego wpisu już nie ma.';
  end if;
  return p_id;
end;
$$;

create or replace function public.dev_delete_finance_entry(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_dev_permission('{finances}');
  delete from private.dev_finance_entries where id = p_id;
  if not found then
    raise exception 'Tego wpisu już nie ma.';
  end if;
end;
$$;

revoke all on function public.dev_finances(date, date) from public, anon;
revoke all on function public.dev_save_finance_entry(uuid, text, text, text, bigint, smallint, date, boolean, date, uuid, text)
  from public, anon;
revoke all on function public.dev_delete_finance_entry(uuid) from public, anon;
grant execute on function public.dev_finances(date, date) to authenticated;
grant execute on function public.dev_save_finance_entry(uuid, text, text, text, bigint, smallint, date, boolean, date, uuid, text)
  to authenticated;
grant execute on function public.dev_delete_finance_entry(uuid) to authenticated;

-- ---------------------------------------------------------------
-- Statystyki lokali
-- ---------------------------------------------------------------

-- Wszystkie lokale razem w ostatnich p_days dniach (1 = dziś) według kalendarza w Polsce. Obrót jak „Obrót”
-- w statystykach panelu: opłacone zamówienia, pozycje bez anulowanych. Lokale przykładowe (dane testowe) tylko
-- z p_examples.
create or replace function public.dev_restaurant_stats(p_days integer, p_examples boolean default false)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_days   integer := greatest(1, least(coalesce(p_days, 30), 366));
  v_chart  integer;
  v_today  date := (now() at time zone 'Europe/Warsaw')::date;
  v_start  timestamptz;
  v_day0   timestamptz;
begin
  perform private.require_dev_permission('{stats}');
  v_chart := greatest(v_days, 7);
  v_start := (v_today - (v_days - 1))::timestamp at time zone 'Europe/Warsaw';
  v_day0 := v_today::timestamp at time zone 'Europe/Warsaw';

  return (
    with rs as (
      select r.* from public.restaurants r where coalesce(p_examples, false) or not r.is_example
    ),
    paid as (
      select o.id, o.restaurant_id, o.kind, o.closed_at, o.payment_choice, o.payment_status,
             (select coalesce(sum(i.unit_price_grosze * i.quantity), 0)
              from public.order_items i where i.order_id = o.id and i.status <> 'cancelled') as total
      from public.orders o
      join rs on rs.id = o.restaurant_id
      where o.status = 'paid'
        and o.closed_at >= least(v_start, (v_today - (v_chart - 1))::timestamp at time zone 'Europe/Warsaw')
    ),
    cur as (select * from paid where closed_at >= v_start),
    res as (
      select v.* from public.reservations v join rs on rs.id = v.restaurant_id where v.created_at >= v_start
    )
    select jsonb_build_object(
      'days', v_days,
      'restaurants', (select count(*) from rs),
      'listed', (select count(*) from rs where listed),
      'verified', (select count(*) from rs where first_listed_at is not null),
      'waiting', (select count(*) from rs where first_listed_at is null and not listed),
      'hidden', (select count(*) from rs where first_listed_at is not null and not listed),
      'pro', (select count(*) from rs where plan = 'pro'),
      'free', (select count(*) from rs where plan is distinct from 'pro'),
      'new', (select count(*) from rs where created_at >= v_start),
      'delivery', (select count(*) from rs where delivery_enabled),
      'pickup', (select count(*) from rs where pickup_enabled),
      'cities', (select count(distinct lower(btrim(city))) from rs where coalesce(btrim(city), '') <> ''),
      'examples', (select count(*) from public.restaurants where is_example),
      'pro_pending', (
        select count(*) from private.pro_orders po join rs on rs.id = po.restaurant_id where po.status = 'pending'
      ),
      'revenue', coalesce((select sum(total) from cur), 0),
      'orders', (select count(*) from cur),
      'today_revenue', coalesce((select sum(total) from paid where closed_at >= v_day0), 0),
      'today_orders', (select count(*) from paid where closed_at >= v_day0),
      'dine_in', coalesce((select sum(total) from cur where kind is distinct from 'delivery' and kind is distinct from 'pickup'), 0),
      'dine_in_orders', (select count(*) from cur where kind is distinct from 'delivery' and kind is distinct from 'pickup'),
      'delivery_revenue', coalesce((select sum(total) from cur where kind = 'delivery'), 0),
      'delivery_orders', (select count(*) from cur where kind = 'delivery'),
      'pickup_revenue', coalesce((select sum(total) from cur where kind = 'pickup'), 0),
      'pickup_orders', (select count(*) from cur where kind = 'pickup'),
      'online', coalesce((select sum(total) from cur where payment_choice = 'card_online'), 0),
      'online_orders', (select count(*) from cur where payment_choice = 'card_online'),
      'tips', coalesce((
        select sum(p.tip_grosze) from public.order_payments p join cur c on c.id = p.order_id
      ), 0),
      'cancelled', (
        select count(*) from public.orders o join rs on rs.id = o.restaurant_id
        where o.status = 'cancelled' and o.closed_at >= v_start
      ),
      'reservations', (select count(*) from res where status <> 'cancelled'),
      'reservation_guests', coalesce((select sum(party_size) from res where status <> 'cancelled'), 0),
      'reservations_cancelled', (select count(*) from res where status = 'cancelled'),
      'reservations_today', (
        select count(*) from public.reservations v join rs on rs.id = v.restaurant_id
        where v.status <> 'cancelled' and v.starts_at >= v_day0 and v.starts_at < v_day0 + interval '1 day'
      ),
      'reviews', (
        select count(*) from public.reviews w join rs on rs.id = w.restaurant_id where w.created_at >= v_start
      ),
      'rating', (
        select round(avg(w.food)::numeric, 2) from public.reviews w join rs on rs.id = w.restaurant_id
        where w.created_at >= v_start
      ),
      'daily', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'day', d.day,
          'revenue', coalesce((select sum(p.total) from paid p
                               where (p.closed_at at time zone 'Europe/Warsaw')::date = d.day), 0),
          'orders', (select count(*) from paid p where (p.closed_at at time zone 'Europe/Warsaw')::date = d.day)
        ) order by d.day), '[]'::jsonb)
        from (select (v_today - g)::date as day from generate_series(0, v_chart - 1) g) d
      ),
      'top', (
        select coalesce(jsonb_agg(x order by (x ->> 'revenue')::bigint desc, x ->> 'name'), '[]'::jsonb)
        from (
          select jsonb_build_object('id', r.id, 'name', r.name, 'city', r.city, 'plan', r.plan,
                                    'revenue', sum(c.total), 'orders', count(*)) as x
          from cur c join rs r on r.id = c.restaurant_id
          group by r.id, r.name, r.city, r.plan
          order by sum(c.total) desc
          limit 10
        ) t
      ),
      'by_city', (
        select coalesce(jsonb_agg(jsonb_build_object('city', y.city, 'restaurants', y.n, 'revenue', y.revenue)
                                  order by y.n desc, y.city), '[]'::jsonb)
        from (
          select coalesce(nullif(btrim(r.city), ''), 'Bez miasta') as city, count(*) as n,
                 coalesce(sum((select sum(c.total) from cur c where c.restaurant_id = r.id)), 0) as revenue
          from rs r
          group by 1
        ) y
      )
    )
  );
end;
$$;

revoke all on function public.dev_restaurant_stats(integer, boolean) from public, anon;
grant execute on function public.dev_restaurant_stats(integer, boolean) to authenticated;
