-- Tryb offline panelu, 30.12.2026, prośba użytkownika: „w momencie kiedy system Table w restauracji jest offline, wszystkie
-- rzeczy mają się zapisywać w plikach tymczasowych, kiedy system w restauracji ponownie będzie online, wszystko ma
-- pojawić się w bazie”.
-- W bazie są to dwie migracje: `offline_queue` i `offline_queue_op_time` (dziewięć funkcji z godziną zmiany, na końcu).
--
-- Panel zapisuje każdą zmianę w pliku na komputerze i wysyła je po kolei, gdy wróci internet. Baza robi trzy rzeczy:
-- 1. `panel_apply` wykonuje funkcję panelu dokładnie raz (klucz zmiany w `private.client_ops`). Panel woła ją też
--    z internetem: gdy połączenie padnie w połowie zapisu, powtórka nie doda dania ani płatności drugi raz.
-- 2. Rachunek i pozycja dostają numer (id) nadany przez panel, więc otwarty ekran po powrocie internetu działa dalej.
-- 3. Godziny (otwarcie, kuchnia, zapłata, zmiana pracownika) są z chwili, w której to się stało, a nie z chwili wysłania.

-- ── Zmiany z panelu ─────────────────────────────────────────────────────────────────────────────────────────────
create table private.client_ops (
  key        uuid primary key,
  user_id    uuid not null,
  fn         text not null,
  result     jsonb,
  offline    boolean not null default false,
  created_at timestamptz not null default now()
);
create index client_ops_created_idx on private.client_ops (created_at);
alter table private.client_ops enable row level security;
revoke all on private.client_ops from public, anon, authenticated;
comment on table private.client_ops is 'Wykonane zmiany z panelu (klucz i wynik), żeby powtórka po zerwanym połączeniu nie zapisała ich drugi raz.';

-- Czy trwa wysyłanie zmiany zapisanej bez internetu, i kiedy ona się stała.
create function private.client_offline()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(current_setting('table.client_at', true), '') <> ''
$$;

create function private.op_time()
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select coalesce(nullif(current_setting('table.client_at', true), '')::timestamptz, now())
$$;

-- Numer nowego wiersza nadany przez panel (tylko pierwszy wiersz tabeli w tej zmianie), inaczej losowy.
create function private.client_id(p_table text)
returns uuid
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_value text := current_setting('table.client_id', true);
begin
  if v_value is null or v_value not like p_table || ':%' then
    return gen_random_uuid();
  end if;
  perform set_config('table.client_id', '', true);
  return split_part(v_value, ':', 2)::uuid;
end;
$$;

grant execute on function private.client_offline(), private.op_time(), private.client_id(text) to anon, authenticated, service_role;

alter table public.orders alter column id set default private.client_id('orders');
alter table public.order_items alter column id set default private.client_id('order_items');

-- Zapisuje klucz zmiany. Null: pierwszy raz. Inaczej {"result": …}: zmiana już jest w bazie.
create function private.client_op_begin(p_key uuid, p_fn text, p_offline boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_op private.client_ops%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Zaloguj się do panelu restauracji.';
  end if;
  insert into private.client_ops (key, user_id, fn, offline)
  values (p_key, auth.uid(), p_fn, p_offline)
  on conflict (key) do nothing;
  if found then
    return null;
  end if;
  select * into v_op from private.client_ops where key = p_key;
  if v_op.user_id <> auth.uid() or v_op.fn <> p_fn then
    raise exception 'Nieprawidłowy numer zmiany.';
  end if;
  return jsonb_build_object('result', v_op.result);
end;
$$;

create function private.client_op_end(p_key uuid, p_result jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.client_ops set result = p_result where key = p_key and user_id = auth.uid()
$$;

-- Godziny z chwili [p_at] zamiast z chwili wysłania. Zmienia tylko pola ustawione w tej samej transakcji (równe
-- now()), w rachunkach, zmianach pracowników i rezerwacjach, których numery są w zmianie albo w jej wyniku.
create function private.client_op_backdate(p_key uuid, p_args jsonb, p_result jsonb, p_at timestamptz)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids         uuid[];
  v_orders      uuid[];
  v_restaurants uuid[];
begin
  select array_agg(distinct m[1]::uuid) into v_ids
  from regexp_matches(
    p_key::text || ' ' || coalesce(p_args::text, '') || ' ' || coalesce(p_result::text, ''),
    '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', 'g'
  ) m;

  select array_agg(distinct x.id) into v_orders
  from (
    select o.id from public.orders o where o.id = any (v_ids)
    union
    select i.order_id from public.order_items i where i.id = any (v_ids)
    union
    select s.id from public.orders o join public.orders s on s.course_id = o.course_id where o.id = any (v_ids)
  ) x;
  select array_agg(distinct o.restaurant_id) into v_restaurants from public.orders o where o.id = any (v_orders);

  if v_orders is not null then
    update public.orders o
    set opened_at = case when o.opened_at = now() then p_at else o.opened_at end,
        closed_at = case when o.closed_at = now() then p_at else o.closed_at end,
        accepted_at = case when o.accepted_at = now() then p_at else o.accepted_at end,
        ready_at = case when o.ready_at = now() then p_at else o.ready_at end,
        picked_up_at = case when o.picked_up_at = now() then p_at else o.picked_up_at end,
        delivered_at = case when o.delivered_at = now() then p_at else o.delivered_at end,
        courier_assigned_at = case when o.courier_assigned_at = now() then p_at else o.courier_assigned_at end,
        courier_returned_at = case when o.courier_returned_at = now() then p_at else o.courier_returned_at end,
        editing_since = case when o.editing_since = now() then p_at else o.editing_since end
    where (o.id = any (v_orders) or o.restaurant_id = any (v_restaurants) and o.courier_returned_at = now())
      and now() in (o.opened_at, o.closed_at, o.accepted_at, o.ready_at, o.picked_up_at, o.delivered_at,
                    o.courier_assigned_at, o.courier_returned_at, o.editing_since);

    update public.order_items i
    set created_at = case when i.created_at = now() then p_at else i.created_at end,
        sent_at = case when i.sent_at = now() then p_at else i.sent_at end,
        ready_at = case when i.ready_at = now() then p_at else i.ready_at end,
        recalled_at = case when i.recalled_at = now() then p_at else i.recalled_at end,
        served_at = case when i.served_at = now() then p_at else i.served_at end,
        cancelled_at = case when i.cancelled_at = now() then p_at else i.cancelled_at end
    where i.order_id = any (v_orders)
      and now() in (i.created_at, i.sent_at, i.ready_at, i.recalled_at, i.served_at, i.cancelled_at);

    update public.order_payments p set created_at = p_at where p.order_id = any (v_orders) and p.created_at = now();
    update public.inventory_movements m set created_at = p_at
    from public.order_items i
    where i.id = m.order_item_id and i.order_id = any (v_orders) and m.created_at = now();
    update public.fiscal_receipts f
    set claimed_at = case when f.claimed_at = now() then p_at else f.claimed_at end,
        printed_at = case when f.printed_at = now() then p_at else f.printed_at end
    where f.order_id = any (v_orders) and now() in (f.claimed_at, f.printed_at);
    update public.staff_members s set courier_ready_at = p_at
    where s.restaurant_id = any (v_restaurants) and s.courier_ready_at = now();
  end if;

  update public.staff_shifts s set started_at = p_at, created_at = p_at
  where s.member_id = any (v_ids) and s.ended_at is null and s.started_at = now() and s.created_at = now();
  update public.staff_shifts s set ended_at = greatest(p_at, s.started_at + interval '1 second')
  where s.member_id = any (v_ids) and s.ended_at = now();
  update public.petty_cash c set created_at = p_at where c.id = any (v_ids) and c.created_at = now();
  update public.reservations r
  set created_at = case when r.created_at = now() then p_at else r.created_at end,
      seated_at = case when r.seated_at = now() then p_at else r.seated_at end
  where r.id = any (v_ids) and now() in (r.created_at, r.seated_at);
end;
$$;

revoke all on function private.client_op_begin(uuid, text, boolean), private.client_op_end(uuid, jsonb),
  private.client_op_backdate(uuid, jsonb, jsonb, timestamptz) from public, anon;
grant execute on function private.client_op_begin(uuid, text, boolean), private.client_op_end(uuid, jsonb),
  private.client_op_backdate(uuid, jsonb, jsonb, timestamptz) to authenticated;

-- Wykonuje funkcję panelu [p_fn] z argumentami [p_args] dokładnie raz dla klucza [p_key]. Działa z uprawnieniami
-- wołającego, więc wykona tylko to, co i tak wolno mu zawołać wprost. [p_at]: kiedy zmiana się stała (bez internetu),
-- [p_number]: numer zamówienia na wynos z tego komputera.
create function public.panel_apply(
  p_key uuid,
  p_fn text,
  p_args jsonb default '{}'::jsonb,
  p_at timestamptz default null,
  p_number integer default null
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_fn      record;
  v_at      timestamptz;
  v_seen    jsonb;
  v_unknown text;
  v_call    text;
  v_columns text;
  v_from    text;
  v_result  jsonb;
begin
  if p_key is null then
    raise exception 'Brakuje numeru zmiany.';
  end if;
  select p.oid, p.proname, p.pronargs, p.proargnames, p.proargtypes, p.prorettype into v_fn
  from pg_catalog.pg_proc p
  where p.pronamespace = 'public'::regnamespace
    and p.proname = p_fn
    and p.proname like 'panel\_%'
    and p.proname <> 'panel_apply'
    and p.prokind = 'f'
    and p.provolatile = 'v'
    and not p.proretset;
  if not found then
    raise exception 'Nie ma takiej zmiany: %.', p_fn;
  end if;

  v_seen := private.client_op_begin(p_key, p_fn, p_at is not null);
  if v_seen is not null then
    return v_seen -> 'result';
  end if;

  select string_agg(k, ', ') into v_unknown
  from jsonb_object_keys(coalesce(p_args, '{}'::jsonb)) k
  where k <> all (v_fn.proargnames[1:v_fn.pronargs]);
  if v_unknown is not null then
    raise exception 'Nieznane pola zmiany %: %.', p_fn, v_unknown;
  end if;
  select string_agg(format('%1$I => r.%1$I', a.name), ', '),
         string_agg(format('%I %s', a.name, format_type(a.type, null)), ', ')
  into v_call, v_columns
  from unnest(v_fn.proargnames[1:v_fn.pronargs], v_fn.proargtypes::oid[]) as a(name, type)
  where coalesce(p_args, '{}'::jsonb) ? a.name;

  if p_at is not null then
    v_at := greatest(least(p_at, now()), now() - interval '30 days');
    perform set_config('table.client_at', v_at::text, true);
  end if;
  perform set_config('table.client_number', coalesce(p_number::text, ''), true);
  perform set_config('table.client_id', case
    when p_fn in ('panel_open_order', 'panel_takeaway_create', 'panel_pay_items') then 'orders:' || p_key
    when p_fn = 'panel_add_order_item' then 'order_items:' || p_key
    else ''
  end, true);

  v_call := format('public.%I(%s)', p_fn, coalesce(v_call, ''));
  v_from := case when v_columns is null then '' else format(' from jsonb_to_record($1) as r(%s)', v_columns) end;
  if v_fn.prorettype = 'void'::regtype then
    execute 'select ' || v_call || v_from using p_args;
  else
    execute 'select to_jsonb(' || v_call || ')' || v_from into v_result using p_args;
  end if;

  perform set_config('table.client_id', '', true);
  if v_at is not null then
    perform private.client_op_backdate(p_key, p_args, v_result, v_at);
  end if;
  perform private.client_op_end(p_key, v_result);
  return v_result;
end;
$$;
revoke all on function public.panel_apply(uuid, text, jsonb, timestamptz, integer) from public, anon;
grant execute on function public.panel_apply(uuid, text, jsonb, timestamptz, integer) to authenticated;

-- Początek albo koniec zmiany pracownika zapisany bez internetu (kod sprawdził panel na podstawie wcześniejszego
-- logowania na tym komputerze). Działa tylko wewnątrz `panel_apply` z godziną zmiany.
create function public.panel_offline_shift(p_restaurant_id uuid, p_member_id uuid, p_end boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_staff(p_restaurant_id);
  if not private.client_offline() then
    raise exception 'Zmianę zaczyna się i kończy kodem pracownika.';
  end if;
  if not exists (select 1 from public.staff_members m where m.id = p_member_id and m.restaurant_id = p_restaurant_id) then
    raise exception 'Nie znaleziono pracownika.';
  end if;
  if p_end then
    update public.staff_shifts set ended_at = now() where member_id = p_member_id and ended_at is null;
  else
    insert into public.staff_shifts (restaurant_id, member_id, source)
    values (p_restaurant_id, p_member_id, 'station')
    on conflict do nothing;
  end if;
end;
$$;
revoke all on function public.panel_offline_shift(uuid, uuid, boolean) from public, anon;
grant execute on function public.panel_offline_shift(uuid, uuid, boolean) to authenticated;

-- Klucze zmian: z internetem przez tydzień, zapisane bez internetu przez 30 dni.
select cron.schedule('table_client_ops_cleanup', '20 4 * * *', $$
  delete from private.client_ops where created_at < now() - case when offline then interval '30 days' else interval '7 days' end
$$);

-- ── Funkcje, które pytają o godzinę albo o trwającą zmianę ─────────────────────────────────────────────────────────
-- Te same definicje co dotąd, z godziną `private.op_time()` (bez wysyłania zaległych zmian to dalej now()).

create or replace function private.check_member(p_restaurant_id uuid, p_member_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_member_id is null then
    return;
  end if;
  -- Zmiana zapisana bez internetu: zmiana pracownika mogła się skończyć, zanim wrócił internet.
  if private.client_offline() then
    if not exists (select 1 from public.staff_members m where m.id = p_member_id and m.restaurant_id = p_restaurant_id) then
      raise exception 'Nie znaleziono pracownika.';
    end if;
    return;
  end if;
  if not exists (
    select 1 from public.staff_members m
    join public.staff_shifts s on s.member_id = m.id and s.ended_at is null
    where m.id = p_member_id and m.restaurant_id = p_restaurant_id and m.active
  ) then
    raise exception 'Zmiana pracownika się skończyła. Zeskanuj kod z panelu jeszcze raz.';
  end if;
end;
$$;

create or replace function private.check_scheduled(p_restaurant_id uuid, p_kind text, p_when timestamp with time zone, p_guest boolean)
returns timestamp with time zone
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_r      public.restaurants%rowtype;
  v_when   timestamptz := date_trunc('minute', p_when);
  v_min    timestamptz;
  v_local  timestamp;
begin
  if p_when is null then
    return null;
  end if;
  if p_kind not in ('delivery', 'pickup') then
    raise exception 'Na godzinę można zamówić tylko na wynos albo z dostawą.';
  end if;
  select * into v_r from public.restaurants where id = p_restaurant_id;
  if v_when > private.op_time() + interval '7 days' then
    raise exception 'Na godzinę można zamówić najwyżej 7 dni naprzód.';
  end if;
  if not p_guest then
    if v_when <= private.op_time() then
      raise exception 'Wybierz godzinę, która jeszcze nie minęła.';
    end if;
    return v_when;
  end if;

  v_min := private.op_time() + make_interval(mins => greatest(15,
    case when p_kind = 'delivery' then v_r.kitchen_lead_delivery_min else v_r.kitchen_lead_pickup_min end));
  if v_when < v_min then
    raise exception 'Na tę godzinę lokal nie zdąży. Najwcześniej na %.',
      to_char(v_min at time zone coalesce(v_r.timezone, 'Europe/Warsaw'), 'HH24:MI');
  end if;
  v_local := v_when at time zone coalesce(v_r.timezone, 'Europe/Warsaw');
  if exists (select 1 from public.opening_hours where restaurant_id = p_restaurant_id)
     and not exists (
       select 1
       from (
         select * from private.open_window(p_restaurant_id, v_local::date)
         union all
         select * from private.open_window(p_restaurant_id, v_local::date - 1)
       ) w
       where v_local between w.starts and w.ends
     ) then
    raise exception 'Lokal jest wtedy zamknięty. Wybierz godzinę otwarcia.';
  end if;
  return v_when;
end;
$$;

create or replace function private.takeaway_plan(p_order_id uuid, p_minutes integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order  public.orders%rowtype;
  v_lead   integer;
  v_at     timestamptz;
begin
  select * into v_order from public.orders where id = p_order_id;
  select case when v_order.kind = 'delivery' then r.kitchen_lead_delivery_min else r.kitchen_lead_pickup_min end
  into v_lead
  from public.restaurants r where r.id = v_order.restaurant_id;
  if v_order.scheduled_for is not null and v_order.scheduled_for - make_interval(mins => v_lead) > private.op_time() then
    v_at := v_order.scheduled_for - make_interval(mins => v_lead);
  end if;

  update public.order_items i
  set status = case
        when i.status <> 'new' then i.status
        when coalesce((select m.show_in_kitchen from public.menu_items m where m.id = i.menu_item_id), true)
          then 'sent'::public.order_item_status
        else 'ready'::public.order_item_status
      end,
      sent_at = coalesce(v_at, private.op_time())
  where i.order_id = p_order_id
    and (i.status = 'new' or (v_order.kitchen_at is not null and i.status in ('sent', 'ready')));

  update public.orders
  set kitchen_at = v_at,
      promised_at = case
        when v_order.scheduled_for > private.op_time() then v_order.scheduled_for
        else private.op_time() + make_interval(mins => greatest(5, least(coalesce(p_minutes, 30), 240)))
      end
  where id = p_order_id;
end;
$$;

create or replace function private.event_menu_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  s record;
  v_at timestamptz;
begin
  if new.menu_item_id is null or new.status is distinct from 'new' then
    return new;
  end if;
  select sec.name, sec.season_from, sec.season_to, sec.season_yearly, e.title as event_title,
         e.starts_at, e.ends_at, r.timezone
    into s
  from public.menu_items mi
  join public.menu_sections sec on sec.id = mi.section_id
  join public.restaurants r on r.id = sec.restaurant_id
  left join public.calendar_events e on e.id = sec.event_id
  where mi.id = new.menu_item_id;
  if not found or (s.event_title is null and s.season_from is null) then
    return new;
  end if;
  select coalesce(o.scheduled_for, private.op_time()) into v_at from public.orders o where o.id = new.order_id;
  if s.event_title is not null and (v_at < s.starts_at or v_at >= s.ends_at) then
    raise exception 'To danie jest tylko na wydarzenie „%”.', s.event_title;
  end if;
  if s.season_from is not null
     and not private.season_active(s.season_from, s.season_to, s.season_yearly,
                                   (v_at at time zone coalesce(s.timezone, 'Europe/Warsaw'))::date) then
    raise exception 'Dział „%” jest w menu tylko w sezonie od % do %.', s.name,
      to_char(s.season_from, case when s.season_yearly then 'DD.MM' else 'DD.MM.YYYY' end),
      to_char(s.season_to, case when s.season_yearly then 'DD.MM' else 'DD.MM.YYYY' end);
  end if;
  return new;
end;
$$;

create or replace function public.panel_open_order(
  p_restaurant_id  uuid,
  p_table_id       uuid,
  p_member_id      uuid default null,
  p_guests         integer default null,
  p_skip_guests    boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id     uuid;
  v_res    uuid;
  v_party  integer;
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  perform private.check_member(p_restaurant_id, p_member_id);
  if p_guests is not null and p_guests not between 1 and 99 then
    raise exception 'Liczba gości od 1 do 99.';
  end if;

  if not exists (select 1 from dining_tables where id = p_table_id and restaurant_id = p_restaurant_id) then
    raise exception 'Nie znaleziono stolika.';
  end if;

  select id into v_id from orders where table_id = p_table_id and status = 'open';
  if found then
    if p_guests is not null then
      update orders set guests = p_guests, guests_skipped = false where id = v_id and guests is null;
    end if;
    return v_id;
  end if;

  select h.reservation_id, r.party_size into v_res, v_party
  from table_holds h
  join reservations r on r.id = h.reservation_id
  where h.table_id = p_table_id
    and h.active
    and r.status in ('seated', 'confirmed')
    and private.op_time() between lower(h.slot) - interval '30 minutes' and upper(h.slot)
  order by (r.status = 'seated') desc, lower(h.slot)
  limit 1;

  begin
    insert into orders (restaurant_id, table_id, reservation_id, opened_by, opened_by_member, guests, guests_skipped)
    values (p_restaurant_id, p_table_id, v_res, auth.uid(), p_member_id,
            coalesce(p_guests, case when v_party is null then null else least(v_party, 99) end),
            coalesce(p_skip_guests, false) and p_guests is null and v_party is null)
    returning id into v_id;
  exception
    when unique_violation then
      select id into v_id from orders where table_id = p_table_id and status = 'open';
  end;
  return v_id;
end;
$$;

create or replace function public.panel_add_order_item(
  p_order_id      uuid,
  p_menu_item_id  uuid,
  p_variant       text default null,
  p_addons        text[] default '{}',
  p_quantity      integer default 1,
  p_note          text default null,
  p_course        integer default 1,
  p_member_id     uuid default null,
  p_changes       jsonb default '[]'::jsonb,
  p_guest         smallint default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order    orders%rowtype;
  v_item     record;
  v_option   jsonb;
  v_price    integer;
  v_variant  text;
  v_addons   jsonb := '[]';
  v_name     text;
  v_id       uuid;
begin
  select * into v_order from orders where id = p_order_id;
  if not found then
    raise exception 'Nie znaleziono rachunku.';
  end if;
  perform private.require_permission(v_order.restaurant_id, 'orders');
  perform private.check_member(v_order.restaurant_id, p_member_id);
  if v_order.status <> 'open' then
    raise exception 'Ten rachunek jest już zamknięty.';
  end if;
  if p_guest is not null and p_guest not between 1 and 30 then
    raise exception 'Osoba od 1 do 30.';
  end if;

  select i.id, i.name, i.price_grosze, i.variants, i.addons, i.vat_rate, i.available, s.restaurant_id
  into v_item
  from menu_items i
  join menu_sections s on s.id = i.section_id
  where i.id = p_menu_item_id;
  if not found or v_item.restaurant_id <> v_order.restaurant_id then
    raise exception 'Nie znaleziono pozycji w menu.';
  end if;
  if not v_item.available and not private.client_offline() then
    raise exception 'Ta pozycja jest chwilowo niedostępna.';
  end if;
  if p_quantity is null or p_quantity not between 1 and 99 then
    raise exception 'Ilość od 1 do 99.';
  end if;

  if jsonb_array_length(v_item.variants) > 0 then
    select o into v_option from jsonb_array_elements(v_item.variants) o where o ->> 'name' = p_variant;
    if v_option is null then
      raise exception 'Wybierz wariant pozycji „%”.', v_item.name;
    end if;
    v_price := (v_option ->> 'price_grosze')::integer;
    v_variant := v_option ->> 'name';
  else
    v_price := v_item.price_grosze;
  end if;

  foreach v_name in array coalesce(p_addons, '{}') loop
    v_option := null;
    select o into v_option from jsonb_array_elements(v_item.addons) o where o ->> 'name' = v_name;
    if v_option is null then
      raise exception 'Pozycja „%” nie ma dodatku „%”.', v_item.name, v_name;
    end if;
    v_price := v_price + (v_option ->> 'price_grosze')::integer;
    v_addons := v_addons || jsonb_build_array(v_option);
  end loop;

  insert into order_items (
    order_id, restaurant_id, menu_item_id, name, variant, addons,
    unit_price_grosze, vat_rate, quantity, note, course, created_by, created_by_member, changes, guest_no
  )
  values (
    p_order_id, v_order.restaurant_id, v_item.id, v_item.name, v_variant, v_addons,
    v_price, v_item.vat_rate, p_quantity, nullif(btrim(p_note), ''),
    greatest(1, least(5, coalesce(p_course, 1))), auth.uid(), p_member_id,
    private.item_changes(v_item.id, p_changes), p_guest
  )
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.panel_takeaway_create(p_restaurant_id uuid, p_kind text, p_customer jsonb, p_member_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_r       restaurants%rowtype;
  v_c       record;
  v_number  integer;
  v_wanted  integer;
  v_id      uuid;
  v_when    timestamptz;
  v_fee     record;
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  perform private.check_member(p_restaurant_id, p_member_id);
  select * into v_r from restaurants where id = p_restaurant_id;
  if not found then
    raise exception 'Nie znaleziono lokalu.';
  end if;
  if v_r.plan <> 'pro' then
    raise exception 'Zamówienia na wynos są w planie Pro.';
  end if;
  if p_kind not in ('delivery', 'pickup') then
    raise exception 'Wybierz dostawę albo odbiór osobisty.';
  end if;
  select * into v_c from private.takeaway_customer(p_kind, p_customer);
  v_when := private.check_scheduled(p_restaurant_id, p_kind, nullif(p_customer ->> 'scheduled_for', '')::timestamptz, false);

  select * into v_fee from private.panel_delivery_fee(v_r, p_customer);

  perform pg_advisory_xact_lock(hashtext('order-number:' || p_restaurant_id::text));
  select coalesce(max(number), 0) + 1 into v_number
  from orders
  where restaurant_id = p_restaurant_id
    and kind <> 'dine_in'
    and (opened_at at time zone v_r.timezone)::date = (private.op_time() at time zone v_r.timezone)::date;
  -- Zamówienie zapisane bez internetu ma już numer na wydrukach. Zostaje, jeśli nikt go tego dnia nie użył.
  if private.client_offline() then
    v_wanted := nullif(current_setting('table.client_number', true), '')::integer;
    if v_wanted is not null and not exists (
      select 1 from orders
      where restaurant_id = p_restaurant_id
        and kind <> 'dine_in'
        and number = v_wanted
        and (opened_at at time zone v_r.timezone)::date = (private.op_time() at time zone v_r.timezone)::date
    ) then
      v_number := v_wanted;
    end if;
  end if;

  insert into orders (
    restaurant_id, kind, number, customer_name, customer_company, customer_nip, customer_phone,
    address_street, address_house, address_city, delivery_address, delivery_note, staff_note, address_note,
    delivery_fee_grosze, delivery_distance_m, payment_choice, payment_status, fulfillment, opened_by, opened_by_member, scheduled_for
  )
  values (
    p_restaurant_id, p_kind, v_number, left(coalesce(v_c.name, v_c.company), 80), v_c.company, v_c.nip, v_c.phone,
    v_c.street, v_c.house, v_c.city,
    case when p_kind = 'delivery' then left(v_c.street || ' ' || v_c.house || ', ' || v_c.city, 200) end,
    v_c.note, v_c.staff_note,
    case when p_kind = 'delivery' then left(nullif(btrim(p_customer ->> 'address_note'), ''), 300) end,
    case when p_kind = 'delivery' then v_fee.fee_grosze else 0 end,
    case when p_kind = 'delivery' then v_fee.distance_m end,
    case when v_c.paid then 'prepaid'
         when p_customer ->> 'payment' = 'card_on_delivery' then 'card_on_delivery'
         else 'cash' end,
    case when v_c.paid then 'paid' else 'unpaid' end,
    'draft', auth.uid(), p_member_id, v_when
  )
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'number', v_number);
end;
$$;

create or replace function public.panel_takeaway_submit(p_order_id uuid, p_minutes integer, p_member_id uuid default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order  orders%rowtype;
begin
  v_order := private.takeaway_order(p_order_id);
  perform private.check_member(v_order.restaurant_id, p_member_id);
  if v_order.fulfillment <> 'draft' then
    raise exception 'To zamówienie jest już przyjęte.';
  end if;
  if not exists (select 1 from order_items where order_id = p_order_id and status <> 'cancelled') then
    raise exception 'Dodaj dania z menu.';
  end if;
  if v_order.scheduled_for is not null and v_order.scheduled_for <= private.op_time() then
    raise exception 'Godzina zamówienia już minęła. Zmień ją w danych zamówienia.';
  end if;
  perform private.takeaway_plan(p_order_id, p_minutes);
  update orders
  set fulfillment = 'accepted',
      accepted_at = now(),
      opened_by_member = coalesce(opened_by_member, p_member_id)
  where id = p_order_id;
end;
$$;

create or replace function public.panel_takeaway_edit(p_order_id uuid, p_member_id uuid default null)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_order  orders%rowtype;
begin
  v_order := private.takeaway_order(p_order_id);
  perform private.check_member(v_order.restaurant_id, p_member_id);
  if v_order.kind <> 'delivery' or v_order.fulfillment not in ('accepted', 'ready', 'on_the_way') then
    raise exception 'Edytować można dostawę gotową albo w drodze.';
  end if;
  if v_order.fulfillment = 'accepted' then
    update orders set editing_since = coalesce(editing_since, now())
    where id = p_order_id
       or (v_order.course_id is not null and course_id = v_order.course_id and fulfillment = 'accepted');
    return;
  end if;
  if v_order.ready_at is null or private.op_time() - v_order.ready_at > interval '5 minutes' then
    raise exception 'Kurs można edytować tylko przez 5 minut od oznaczenia jako gotowy.';
  end if;
  update orders
  set edit_restore = jsonb_build_object(
        'fulfillment', fulfillment, 'picked_up_at', picked_up_at, 'courier', courier_member
      ),
      fulfillment = 'accepted', picked_up_at = null, editing_since = now()
  where id = p_order_id
     or (v_order.course_id is not null and course_id = v_order.course_id and fulfillment in ('ready', 'on_the_way'));
end;
$$;
