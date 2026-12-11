-- Zakończenie dnia i dzień fiskalny (11.12.2026, prośba użytkownika).
--
-- „»Zakończenie dnia« ma działać tak: lokal jest otwarty do 23, o 23 robisz podsumowanie dnia, po kliknięciu
-- »Zakończ dzień« nie można już nic edytować (dzień zostaje zapisany). Mimo że jest 10 grudnia godzina 23, po
-- zapisaniu przeskakujemy na dzień fiskalny 11 grudnia. W drugą stronę tak samo: jeśli lokal jest otwarty do 2 w nocy,
-- dalej mamy 10 grudnia, mimo że fizycznie jest 11 grudnia, do momentu zakończenia dnia w systemie (nie można
-- zakończyć dnia bez zamkniętych zamówień).”
--
-- Dzień lokalu (dzień fiskalny) wyznaczają teraz zakończenia dni (`day_reports.closed_at`):
-- * zakończony dzień D trwa od zakończenia poprzedniego dnia do własnego zakończenia,
-- * bieżący dzień (`private.open_day`) to następny po ostatnim zakończonym; trwa od tego zakończenia do teraz.
--   Gdy lokal był zamknięty kilka dni (święta), bieżący dzień dostaje datę pierwszego ruchu po zakończeniu
--   (zamówienie, petty cash, wpis w podsumowaniu), a bez ruchu dzisiejszą datę według zegara,
-- * dni sprzed pierwszego „Zakończ dzień” zostają jak dotąd: od godziny zamknięcia dnia (`restaurants.day_close`)
--   do tej samej godziny następnego dnia. Tylko bieżący dzień trwa do teraz, a noc po dniu, którego godziny otwarcia
--   sięgają po północy (i do 2 godzin po zamknięciu lokalu), należy jeszcze do niego: pierwsze „Zakończ dzień”
--   o 00:30 albo 02:00 kończy wczorajszy dzień, a nie dzisiejszy (inaczej każdy następny dzień miałby datę o jeden
--   do przodu, bo daty dni tylko rosną).
-- Na tym stoją `private.day_range` (podsumowanie dnia, historia tras dostawców, „dziś” w kuchni),
-- `private.business_day` (rozliczenia dostawców) i `private.month_range` (eksport, statystyki pracowników).
--
-- Do tego w podsumowaniu dnia: płatności online wpisane z raportu operatora (`online_grosze`), policzone nominały
-- (`cash_counts`), gotówka zostawiana w kasie na następny dzień (ustawienie lokalu `restaurant_day_settings`,
-- przy zakończeniu zapisana w raporcie) i kwota zamówień na wynos opłaconych online w aplikacji Table.

-- 1. Raport dnia ---------------------------------------------------------------------------------------------

alter table public.day_reports
  add column closed_at timestamptz,
  add column closed_by_member uuid references public.staff_members(id) on delete set null,
  add column closed_by_name text,
  add column online_grosze integer check (online_grosze between 0 and 100000000),
  add column cash_counts jsonb,
  add column cash_float_grosze integer check (cash_float_grosze between 0 and 100000000);

comment on column public.day_reports.closed_at is
  'Zakończenie dnia („Zakończ dzień”): od tej chwili dzień jest zamknięty do zmian, a sprzedaż liczy się do następnego.';
comment on column public.day_reports.online_grosze is 'Płatności online wpisane z raportu operatora płatności.';
comment on column public.day_reports.cash_counts is
  'Policzone nominały: {"20000": 3, "500": 12} (grosze nominału → liczba sztuk).';
comment on column public.day_reports.cash_float_grosze is
  'Gotówka zostawiona w kasie na następny dzień, zapisana przy zakończeniu dnia (ustawienie z tej chwili).';

create index day_reports_closed_idx on public.day_reports (restaurant_id, closed_at) where closed_at is not null;

-- 2. Ustawienia dnia lokalu ---------------------------------------------------------------------------------
-- Osobna tabela, bo kolumny `restaurants` czytają goście, a kwota gotówki w kasie na noc nie jest dla nich.

create table public.restaurant_day_settings (
  restaurant_id uuid primary key references public.restaurants(id) on delete cascade,
  cash_float_grosze integer not null default 0 check (cash_float_grosze between 0 and 100000000),
  updated_at timestamptz not null default now()
);

alter table public.restaurant_day_settings enable row level security;
revoke all on public.restaurant_day_settings from anon, authenticated;

comment on table public.restaurant_day_settings is
  'Ustawienia podsumowania dnia (0114). Tylko funkcje panel_day_settings i panel_set_cash_float.';

-- 3. Dzień lokalu --------------------------------------------------------------------------------------------

-- Dzień według zegara i godziny zamknięcia dnia (dawne `private.business_day` i `private.day_range`).
create or replace function private.clock_day(p_restaurant_id uuid, p_at timestamptz)
returns date
language sql
stable
set search_path = ''
as $$
  select ((p_at at time zone coalesce(r.timezone, 'Europe/Warsaw')) - (r.day_close - time '00:00'))::date
  from public.restaurants r
  where r.id = p_restaurant_id
$$;

create or replace function private.clock_range(p_restaurant_id uuid, p_day date, out starts timestamptz, out ends timestamptz)
returns record
language sql
stable
set search_path = ''
as $$
  select
    ((p_day + (r.day_close - time '00:00')) at time zone coalesce(r.timezone, 'Europe/Warsaw')),
    ((p_day + 1 + (r.day_close - time '00:00')) at time zone coalesce(r.timezone, 'Europe/Warsaw'))
  from public.restaurants r
  where r.id = p_restaurant_id
$$;

-- Bieżący (niezakończony) dzień lokalu.
create or replace function private.open_day(p_restaurant_id uuid)
returns date
language plpgsql
stable
set search_path = ''
as $$
declare
  v_last_day date;
  v_last_at  timestamptz;
  v_first    timestamptz;
  v_marked   date;
  v_day      date;
  v_tz       text;
begin
  select d.day, d.closed_at into v_last_day, v_last_at
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.closed_at is not null
  order by d.day desc
  limit 1;
  if v_last_day is null then
    -- Lokal jeszcze nie kończył dni: dziś według zegara, a w nocy po wczorajszych godzinach otwarcia (do 2 godzin
    -- po zamknięciu) jeszcze wczoraj.
    v_day := private.clock_day(p_restaurant_id, now());
    select coalesce(r.timezone, 'Europe/Warsaw') into v_tz from public.restaurants r where r.id = p_restaurant_id;
    if exists (
      select 1 from private.open_window(p_restaurant_id, v_day - 1) w
      where w.ends + interval '2 hours' > (now() at time zone v_tz)
    ) then
      return v_day - 1;
    end if;
    return v_day;
  end if;

  -- Pierwszy ruch po zakończeniu: zamówienie albo wpis w dniu (petty cash, podsumowanie).
  select min(o.opened_at) into v_first
  from public.orders o
  where o.restaurant_id = p_restaurant_id and o.opened_at >= v_last_at;
  select min(x.day) into v_marked
  from (
    select p.day from public.petty_cash p where p.restaurant_id = p_restaurant_id and p.day > v_last_day
    union all
    select d.day from public.day_reports d
    where d.restaurant_id = p_restaurant_id and d.day > v_last_day and d.closed_at is null
  ) x;

  return greatest(
    v_last_day + 1,
    least(private.clock_day(p_restaurant_id, coalesce(v_first, now())), coalesce(v_marked, 'infinity'::date))
  );
end;
$$;

-- Od kiedy do kiedy trwa dzień lokalu [p_day] (koniec bez tej chwili). Bieżący dzień kończy się w nieskończoności,
-- dzień pominięty (lokal zamknięty) i przyszły są puste.
create or replace function private.day_range(p_restaurant_id uuid, p_day date, out starts timestamptz, out ends timestamptz)
returns record
language plpgsql
stable
set search_path = ''
as $$
declare
  v_self timestamptz;
  v_prev timestamptz;
  v_open date;
begin
  select d.closed_at into v_self
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.day = p_day and d.closed_at is not null;
  select d.closed_at into v_prev
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.day < p_day and d.closed_at is not null
  order by d.day desc
  limit 1;

  if v_self is not null then
    ends := v_self;
    if v_prev is not null then
      starts := v_prev;
    else
      select least(c.starts, v_self) into starts from private.clock_range(p_restaurant_id, p_day) c;
    end if;
    return;
  end if;

  if v_prev is null then
    if not exists (
      select 1 from public.day_reports d where d.restaurant_id = p_restaurant_id and d.closed_at is not null
    ) then
      -- Lokal jeszcze nie kończył dni: według zegara, bieżący dzień do teraz, późniejsze puste.
      v_open := private.open_day(p_restaurant_id);
      if p_day > v_open then
        starts := 'infinity';
        ends := 'infinity';
        return;
      end if;
      select c.starts, c.ends into starts, ends from private.clock_range(p_restaurant_id, p_day) c;
      if p_day = v_open then
        ends := 'infinity';
      end if;
      return;
    end if;
    -- Przed pierwszym zakończonym dniem: według zegara.
    select c.starts, c.ends into starts, ends from private.clock_range(p_restaurant_id, p_day) c;
    return;
  end if;

  if exists (
    select 1 from public.day_reports d
    where d.restaurant_id = p_restaurant_id and d.day > p_day and d.closed_at is not null
  ) then
    -- Dzień pominięty między zakończonymi: sprzedaż należy do następnego zakończonego.
    starts := v_prev;
    ends := v_prev;
    return;
  end if;

  v_open := private.open_day(p_restaurant_id);
  if p_day = v_open then
    starts := v_prev;
    ends := 'infinity';
  elsif p_day < v_open then
    starts := v_prev;
    ends := v_prev;
  else
    starts := 'infinity';
    ends := 'infinity';
  end if;
end;
$$;

-- Dzień lokalu chwili [p_at] (zgodny z `private.day_range`).
create or replace function private.business_day(p_restaurant_id uuid, p_at timestamptz)
returns date
language plpgsql
stable
set search_path = ''
as $$
declare
  v_next date;
  v_has_prev boolean;
  v_clock date;
begin
  select d.day into v_next
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.closed_at > p_at
  order by d.closed_at
  limit 1;
  v_has_prev := exists (
    select 1 from public.day_reports d where d.restaurant_id = p_restaurant_id and d.closed_at <= p_at
  );
  if v_next is not null then
    if v_has_prev then
      return v_next;
    end if;
    return least(private.clock_day(p_restaurant_id, p_at), v_next);
  end if;
  if v_has_prev then
    return private.open_day(p_restaurant_id);
  end if;
  -- Bez zakończeń: według zegara, ale nie później niż bieżący dzień (noc po wczorajszych godzinach otwarcia).
  -- Bieżący dzień to dziś albo wczoraj według zegara, więc liczymy go tylko dla chwil z dzisiaj.
  v_clock := private.clock_day(p_restaurant_id, p_at);
  if v_clock < private.clock_day(p_restaurant_id, now()) then
    return v_clock;
  end if;
  return least(v_clock, private.open_day(p_restaurant_id));
end;
$$;

-- Miesiąc dni lokalu: od początku dnia 1. do początku dnia 1. następnego miesiąca.
create or replace function private.month_range(p_restaurant_id uuid, p_month date, out starts timestamptz, out ends timestamptz)
returns record
language plpgsql
stable
set search_path = ''
as $$
begin
  select r.starts into starts
  from private.day_range(p_restaurant_id, date_trunc('month', p_month::timestamp)::date) r;
  select r.starts into ends
  from private.day_range(p_restaurant_id, (date_trunc('month', p_month::timestamp) + interval '1 month')::date) r;
end;
$$;

-- Czy dzień [p_day] da się jeszcze zmieniać (raport, petty cash): niezakończony, nie przyszły, a po ostatnim
-- zakończonym tylko bieżący (wpis w pominiętym dniu przesunąłby bieżący dzień).
create or replace function private.require_editable_day(p_restaurant_id uuid, p_day date)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  v_last date;
  v_open date;
begin
  if p_day is null then
    raise exception 'Wybierz dzień.';
  end if;
  if exists (
    select 1 from public.day_reports d
    where d.restaurant_id = p_restaurant_id and d.day = p_day and d.closed_at is not null
  ) then
    raise exception 'Ten dzień jest zakończony. Nie można go już zmieniać.';
  end if;
  v_open := private.open_day(p_restaurant_id);
  if p_day > v_open then
    raise exception 'Nie można nic wpisać na przyszły dzień.';
  end if;
  select max(d.day) into v_last
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.closed_at is not null;
  if v_last is not null and p_day > v_last and p_day <> v_open then
    raise exception 'Lokal nie miał tego dnia. Wpisz to w bieżącym dniu (%).', to_char(v_open, 'DD.MM.YYYY');
  end if;
end;
$$;

-- Zamówienia, które blokują zakończenie dnia: otwarte, poza czekającymi na płatność kartą w aplikacji
-- i zamówieniami na późniejszą godzinę (należą do dnia, w którym się je zamknie).
create or replace function private.day_blocking_orders(p_restaurant_id uuid)
returns integer
language sql
stable
set search_path = ''
as $$
  select count(*)::integer
  from public.orders o
  where o.restaurant_id = p_restaurant_id
    and o.status = 'open'
    and coalesce(o.fulfillment::text, '') <> 'awaiting_payment'
    and (o.scheduled_for is null or o.scheduled_for <= now())
$$;

-- 4. Funkcje panelu -----------------------------------------------------------------------------------------

-- Dzień lokalu dla panelu: bieżący (bez [p_day]) albo wybrany, z początkiem, końcem i zakończeniem.
create or replace function public.panel_business_day(p_restaurant_id uuid, p_day date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_open      date;
  v_day       date;
  v_starts    timestamptz;
  v_ends      timestamptz;
  v_closed_at timestamptz;
  v_closed_by text;
begin
  perform private.require_staff(p_restaurant_id, 'staff');
  v_open := private.open_day(p_restaurant_id);
  v_day := coalesce(p_day, v_open);
  select r.starts, r.ends into v_starts, v_ends from private.day_range(p_restaurant_id, v_day) r;
  select d.closed_at, d.closed_by_name into v_closed_at, v_closed_by
  from public.day_reports d
  where d.restaurant_id = p_restaurant_id and d.day = v_day;
  return jsonb_build_object(
    'day', v_day,
    'open_day', v_open,
    'starts', case when isfinite(v_starts) then v_starts end,
    'ends', case when isfinite(v_ends) then v_ends end,
    'closed_at', v_closed_at,
    'closed_by_name', v_closed_by
  );
end;
$$;

revoke execute on function public.panel_business_day(uuid, date) from public, anon;
grant execute on function public.panel_business_day(uuid, date) to authenticated;

-- Gotówka na następny dzień: czyta Podsumowanie dnia i Ustawienia lokalu, zmienia kierownik albo właściciel.
create or replace function public.panel_day_settings(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (private.has_permission(p_restaurant_id, 'day_close') or private.has_staff_role(p_restaurant_id, 'manager')) then
    raise exception 'Nie masz uprawnień do tej części panelu.';
  end if;
  return jsonb_build_object(
    'cash_float_grosze',
    coalesce((select s.cash_float_grosze from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), 0)
  );
end;
$$;

create or replace function public.panel_set_cash_float(p_restaurant_id uuid, p_grosze integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'manager');
  if p_grosze is null or p_grosze < 0 or p_grosze > 100000000 then
    raise exception 'Wpisz kwotę od 0 do 1 000 000 zł.';
  end if;
  insert into public.restaurant_day_settings (restaurant_id, cash_float_grosze, updated_at)
  values (p_restaurant_id, p_grosze, now())
  on conflict (restaurant_id) do update set cash_float_grosze = excluded.cash_float_grosze, updated_at = now();
end;
$$;

revoke execute on function public.panel_day_settings(uuid) from public, anon;
grant execute on function public.panel_day_settings(uuid) to authenticated;
revoke execute on function public.panel_set_cash_float(uuid, integer) from public, anon;
grant execute on function public.panel_set_cash_float(uuid, integer) to authenticated;

-- Zakończenie bieżącego dnia: tylko bez otwartych zamówień. Raport zostaje, dzień jest zamknięty do zmian,
-- a dalsza sprzedaż liczy się do następnego dnia.
create or replace function public.panel_close_day(p_restaurant_id uuid, p_day date, p_member_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_open   date;
  v_count  integer;
  v_float  integer;
  v_author text;
  v_closed timestamptz;
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  perform private.check_inventory_member(p_restaurant_id, p_member_id);
  -- Jedno zakończenie naraz w lokalu (dwa komputery klikną w tej samej chwili).
  perform pg_advisory_xact_lock(hashtextextended('panel_close_day:' || p_restaurant_id::text, 0));

  v_open := private.open_day(p_restaurant_id);
  if p_day is distinct from v_open then
    raise exception 'Można zakończyć tylko bieżący dzień lokalu (%). Odśwież podsumowanie.', to_char(v_open, 'DD.MM.YYYY');
  end if;
  v_count := private.day_blocking_orders(p_restaurant_id);
  if v_count > 0 then
    raise exception 'Najpierw zamknij wszystkie zamówienia (otwarte: %). Są w Management → Niezamknięte zamówienia.', v_count;
  end if;

  select s.cash_float_grosze into v_float from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id;
  v_author := private.note_author(p_restaurant_id, p_member_id);
  insert into public.day_reports as d (restaurant_id, day, closed_at, closed_by_member, closed_by_name, cash_float_grosze,
                                       updated_at, updated_by_member, updated_by_name)
  values (p_restaurant_id, p_day, now(), p_member_id, v_author, coalesce(v_float, 0), now(), p_member_id, v_author)
  on conflict (restaurant_id, day) do update
    set closed_at = excluded.closed_at,
        closed_by_member = excluded.closed_by_member,
        closed_by_name = excluded.closed_by_name,
        cash_float_grosze = excluded.cash_float_grosze
    where d.closed_at is null
  returning d.closed_at into v_closed;
  if v_closed is null then
    raise exception 'Ten dzień jest już zakończony.';
  end if;

  return jsonb_build_object('day', p_day, 'closed_at', v_closed, 'next_day', private.open_day(p_restaurant_id));
end;
$$;

revoke execute on function public.panel_close_day(uuid, date, uuid) from public, anon;
grant execute on function public.panel_close_day(uuid, date, uuid) to authenticated;

-- Zapis raportu dnia (autozapis w panelu). Nowy parametr p_extra: {"online_grosze": …, "cash_counts": {…}};
-- starszy panel go nie wysyła i zostawia te dane bez zmian. Zakończonego dnia nie da się zmienić.
drop function if exists public.panel_save_day_report(uuid, date, integer, jsonb, integer, text, uuid, jsonb, integer);

create function public.panel_save_day_report(
  p_restaurant_id uuid,
  p_day date,
  p_fiscal integer,
  p_terminals jsonb,
  p_cash_counted integer,
  p_note text,
  p_member_id uuid default null,
  p_platforms jsonb default null,
  p_fiscal_net integer default null,
  p_extra jsonb default null
)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_terminals jsonb;
  v_platforms jsonb;
  v_online    integer;
  v_counts    jsonb;
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  perform private.check_inventory_member(p_restaurant_id, p_member_id);
  perform private.require_editable_day(p_restaurant_id, p_day);

  select coalesce(jsonb_agg(jsonb_build_object(
           'name', left(coalesce(nullif(trim(t->>'name'), ''), 'Terminal'), 60),
           'grosze', greatest(0, least((t->>'grosze')::integer, 100000000))
         )), '[]'::jsonb)
  into v_terminals
  from jsonb_array_elements(coalesce(p_terminals, '[]'::jsonb)) t
  where (t->>'grosze') is not null;

  if p_platforms is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
             'name', left(coalesce(nullif(trim(t->>'name'), ''), 'Platforma'), 40),
             'grosze', greatest(0, least((t->>'grosze')::integer, 100000000))
           )), '[]'::jsonb)
    into v_platforms
    from jsonb_array_elements(p_platforms) t
    where (t->>'grosze') is not null;
  end if;

  if p_extra is not null then
    if jsonb_typeof(p_extra->'online_grosze') = 'number' then
      v_online := greatest(0, least((p_extra->'online_grosze')::numeric, 100000000))::integer;
    end if;
    if jsonb_typeof(p_extra->'cash_counts') = 'object' then
      -- Liczba tylko z wartości liczbowych (warunek w WHERE nie chroni rzutowania: kolejność nie jest pewna).
      select jsonb_object_agg(c.key, least(round(c.n), 100000)::integer)
      into v_counts
      from (
        select e.key, case when jsonb_typeof(e.value) = 'number' then (e.value)::numeric end as n
        from jsonb_each(p_extra->'cash_counts') e
      ) c
      where c.key in ('50000', '20000', '10000', '5000', '2000', '1000', '500', '200', '100', '50', '20', '10', '5', '2', '1')
        and c.n >= 1;
    end if;
  end if;

  insert into day_reports (restaurant_id, day, fiscal_grosze, fiscal_net_grosze, terminals, cash_counted_grosze, note,
                           platforms, online_grosze, cash_counts, updated_at, updated_by_member, updated_by_name)
  values (p_restaurant_id, p_day, p_fiscal, p_fiscal_net, v_terminals, p_cash_counted, nullif(trim(p_note), ''),
          coalesce(v_platforms, '[]'::jsonb), v_online, v_counts, now(), p_member_id,
          private.note_author(p_restaurant_id, p_member_id))
  on conflict (restaurant_id, day) do update
    set fiscal_grosze = excluded.fiscal_grosze, fiscal_net_grosze = excluded.fiscal_net_grosze,
        terminals = excluded.terminals,
        cash_counted_grosze = excluded.cash_counted_grosze, note = excluded.note,
        platforms = coalesce(v_platforms, day_reports.platforms),
        online_grosze = case when p_extra is null then day_reports.online_grosze else excluded.online_grosze end,
        cash_counts = case when p_extra is null then day_reports.cash_counts else excluded.cash_counts end,
        updated_at = now(), updated_by_member = excluded.updated_by_member, updated_by_name = excluded.updated_by_name;
end;
$$;

revoke execute on function public.panel_save_day_report(uuid, date, integer, jsonb, integer, text, uuid, jsonb, integer, jsonb)
  from public, anon;
grant execute on function public.panel_save_day_report(uuid, date, integer, jsonb, integer, text, uuid, jsonb, integer, jsonb)
  to authenticated;

-- Petty cash tylko w dniu, który da się jeszcze zmieniać.
create or replace function public.panel_add_petty(p_restaurant_id uuid, p_day date, p_kind text, p_description text,
                                                  p_amount integer, p_member_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_id uuid;
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  perform private.check_inventory_member(p_restaurant_id, p_member_id);
  perform private.require_editable_day(p_restaurant_id, p_day);
  if coalesce(trim(p_description), '') = '' then
    raise exception 'Wpisz, na co poszły pieniądze.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Wpisz kwotę większą od zera.';
  end if;
  insert into petty_cash (restaurant_id, day, kind, description, amount_grosze, author_member, author_name)
  values (p_restaurant_id, p_day, coalesce(p_kind, 'out'), trim(p_description), p_amount, p_member_id,
          private.note_author(p_restaurant_id, p_member_id))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.panel_delete_petty(p_id uuid)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_row petty_cash%rowtype;
begin
  select * into v_row from petty_cash where id = p_id;
  if not found then
    raise exception 'Nie znaleziono wpisu.';
  end if;
  perform private.require_permission(v_row.restaurant_id, 'day_close');
  if exists (
    select 1 from day_reports d
    where d.restaurant_id = v_row.restaurant_id and d.day = v_row.day and d.closed_at is not null
  ) then
    raise exception 'Ten dzień jest zakończony. Nie można go już zmieniać.';
  end if;
  delete from petty_cash where id = p_id;
end;
$$;

-- Podsumowanie dnia: jak dotąd, a do tego bieżący dzień, gotówka na następny dzień, na wynos opłacone online
-- i nowe pola raportu (zakończenie, płatności online, nominały).
create or replace function public.panel_day_summary(p_restaurant_id uuid, p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_start timestamptz;
  v_end   timestamptz;
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  select starts, ends into v_start, v_end from private.day_range(p_restaurant_id, p_day);
  return (
    with paid as (
      select o.id, o.kind, o.payment_method, o.payment_choice, o.discount_grosze, o.tip_grosze, o.deposit_grosze,
             o.table_id, o.opened_at, coalesce(o.delivery_fee_grosze, 0) as fee, g.gross, g.net,
             g.gross + coalesce(o.delivery_fee_grosze, 0) - o.discount_grosze as total
      from orders o
      cross join lateral (
        select coalesce(sum(i.unit_price_grosze * i.quantity), 0) as gross,
               coalesce(sum(i.unit_price_grosze * i.quantity * 100.0 / (100 + i.vat_rate)), 0) as net
        from order_items i where i.order_id = o.id and i.status <> 'cancelled'
      ) g
      where o.restaurant_id = p_restaurant_id and o.status = 'paid'
        and o.closed_at >= v_start and o.closed_at < v_end
    ),
    methods as (
      select p.method, p.amount_grosze as amount, p.tip_grosze as tip, o.kind
      from order_payments p join paid o on o.id = p.order_id
      union all
      select 'card_online', o.deposit_grosze, 0, o.kind from paid o where o.deposit_grosze > 0
      union all
      select case
               when o.payment_choice = 'card_online' then 'card_online'
               when o.payment_method in ('cash', 'card') then o.payment_method
               else 'other'
             end,
             o.total, o.tip_grosze, o.kind
      from paid o
      where not exists (select 1 from order_payments p where p.order_id = o.id)
    ),
    kaucja as (
      select ii.deposit_grosze,
             round(case when ii.unit = 'szt' then -sum(m.amount) else -sum(m.amount) / nullif(ii.capacity, 0) end) as units
      from inventory_movements m
      join order_items oi on oi.id = m.order_item_id
      join paid o on o.id = oi.order_id
      join inventory_items ii on ii.id = m.item_id
      where m.kind = 'sale' and coalesce(ii.deposit_grosze, 0) > 0
      group by ii.id, ii.deposit_grosze, ii.unit, ii.capacity
    ),
    petty as (
      select * from petty_cash where restaurant_id = p_restaurant_id and day = p_day
    ),
    report as (
      select * from day_reports r where r.restaurant_id = p_restaurant_id and r.day = p_day
    )
    select jsonb_build_object(
      'day', p_day,
      'open_day', private.open_day(p_restaurant_id),
      'day_close', to_char((select r.day_close from restaurants r where r.id = p_restaurant_id), 'HH24:MI'),
      'revenue', coalesce((select sum(total) from paid), 0),
      'revenue_net', coalesce((
        select round(sum(case when gross + fee > 0 then (net + fee * 100.0 / 108) * total / (gross + fee) else 0 end))
        from paid
      ), 0),
      'orders', (select count(*) from paid),
      'orders_net', (
        select count(distinct o.kind || ':' || coalesce(o.table_id::text, o.id::text) || ':' || o.opened_at::text)
        from paid o where o.total > 0
      ),
      'dine_in', (select count(*) from paid where kind = 'dine_in'),
      'takeaway', (select count(*) from paid where kind <> 'dine_in'),
      'cash', coalesce((select sum(amount) from methods where method = 'cash'), 0),
      'card', coalesce((select sum(amount) from methods where method = 'card'), 0),
      'card_online', coalesce((select sum(amount) from methods where method = 'card_online'), 0),
      'other', coalesce((select sum(amount) from methods where method = 'other'), 0),
      'takeaway_online', coalesce((select sum(amount) from methods where method = 'card_online' and kind <> 'dine_in'), 0),
      'takeaway_online_count', (
        select count(*) from paid o where o.kind <> 'dine_in' and o.payment_choice = 'card_online'
      ),
      'tips', coalesce((select sum(tip) from methods), 0),
      'tips_cash', coalesce((select sum(tip) from methods where method = 'cash'), 0),
      'tips_card', coalesce((select sum(tip) from methods where method = 'card'), 0),
      'discounts', coalesce((select sum(discount_grosze) from paid), 0),
      'deposits', coalesce((select sum(deposit_grosze) from paid), 0),
      'kaucja_grosze', coalesce((select sum(units * deposit_grosze) from kaucja), 0),
      'kaucja_count', coalesce((select sum(units) from kaucja), 0),
      'cancelled', (select count(*) from orders o where o.restaurant_id = p_restaurant_id and o.status = 'cancelled'
                    and o.closed_at >= v_start and o.closed_at < v_end),
      'petty_out', coalesce((select sum(amount_grosze) from petty where kind = 'out'), 0),
      'petty_in', coalesce((select sum(amount_grosze) from petty where kind = 'in'), 0),
      'petty', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', id, 'kind', kind, 'description', description, 'amount_grosze', amount_grosze,
          'author_name', author_name, 'created_at', created_at
        ) order by created_at)
        from petty
      ), '[]'::jsonb),
      -- Gotówka na następny dzień: zapisana przy zakończeniu dnia, inaczej obecne ustawienie lokalu.
      'cash_float', coalesce(
        (select r.cash_float_grosze from report r where r.closed_at is not null),
        (select s.cash_float_grosze from restaurant_day_settings s where s.restaurant_id = p_restaurant_id),
        0
      ),
      'report', (
        select jsonb_build_object(
          'fiscal_grosze', r.fiscal_grosze, 'fiscal_net_grosze', r.fiscal_net_grosze, 'terminals', r.terminals,
          'cash_counted_grosze', r.cash_counted_grosze, 'note', r.note, 'platforms', r.platforms,
          'online_grosze', r.online_grosze, 'cash_counts', r.cash_counts,
          'updated_at', r.updated_at, 'updated_by_name', r.updated_by_name,
          'closed_at', r.closed_at, 'closed_by_name', r.closed_by_name
        )
        from report r
      )
    )
  );
end;
$$;
