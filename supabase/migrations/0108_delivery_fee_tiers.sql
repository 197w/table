-- Opłata za dostawę zależna od odległości (08.12.2026, prośba użytkownika: „dodaj możliwość ustawienia innej ceny
-- dostawy w zależności od KM”).
--
-- Lokal ustawia w panelu („Ustawienia” → „Dostawy” → „Opłata za dostawę”) strefy: do ilu km jaka opłata, np.
-- do 3 km 5 zł, do 6 km 8 zł, do 10 km 12 zł. Odległość to linia prosta od położenia lokalu
-- (`restaurants.location`) do adresu dostawy. Dalej niż ostatnia strefa lokal nie dowozi. Bez stref zostaje jedna
-- opłata `delivery_fee_grosze` jak dotąd.
--
-- Położenie adresu daje aplikacja (Table: Mapbox Geocoding z publicznym kluczem; panel: ten sam klient co mapa
-- dostawców). Baza liczy z niego odległość i opłatę. Zapisuje tylko odległość (`orders.delivery_distance_m`), nie
-- współrzędne: tymczasowych wyników Mapbox nie wolno trzymać w bazie.

alter table public.restaurants
  add column if not exists delivery_fee_tiers jsonb not null default '[]'::jsonb;
alter table public.orders
  add column if not exists delivery_distance_m integer check (delivery_distance_m >= 0);

-- Strefy: tablica do 10 obiektów {"km": 3, "fee_grosze": 500}, km od 0,1 do 100 z jednym miejscem po przecinku,
-- rosnąco, opłata 0–1000 zł.
create or replace function private.delivery_fee_tiers_ok(p jsonb)
returns boolean
language sql
immutable
as $$
  select jsonb_typeof(p) = 'array'
    and jsonb_array_length(p) <= 10
    and not exists (
      select 1
      from jsonb_array_elements(p) with ordinality e(t, i)
      where jsonb_typeof(t) <> 'object'
        or coalesce(jsonb_typeof(t -> 'km'), '') <> 'number'
        or coalesce(jsonb_typeof(t -> 'fee_grosze'), '') <> 'number'
        or (t ->> 'km')::numeric <= 0
        or (t ->> 'km')::numeric > 100
        or (t ->> 'km')::numeric <> round((t ->> 'km')::numeric, 1)
        or (t ->> 'fee_grosze')::numeric <> trunc((t ->> 'fee_grosze')::numeric)
        or (t ->> 'fee_grosze')::numeric not between 0 and 100000
        or (i > 1 and (t ->> 'km')::numeric <= (p -> (i::int - 2) ->> 'km')::numeric)
    );
$$;

alter table public.restaurants drop constraint if exists restaurants_delivery_fee_tiers_check;
alter table public.restaurants add constraint restaurants_delivery_fee_tiers_check
  check (private.delivery_fee_tiers_ok(delivery_fee_tiers));

grant update (delivery_fee_tiers) on public.restaurants to authenticated;

-- Odległość w metrach w linii prostej od lokalu do punktu. Null: brak punktu albo lokal bez położenia.
create or replace function private.delivery_distance_m(p_restaurant public.restaurants, p_lat double precision,
  p_lng double precision)
returns integer
language sql
stable
set search_path = public, extensions
as $$
  select case
    when p_lat is null or p_lng is null or p_restaurant.location is null then null
    when p_lat not between -90 and 90 or p_lng not between -180 and 180 then null
    else round(extensions.st_distance(
      p_restaurant.location,
      extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography
    ))::integer
  end;
$$;

-- Opłata za dostawę na tę odległość. Bez stref: jedna opłata lokalu. Ze strefami: pierwsza strefa, do której
-- odległość się mieści; null, gdy adres jest dalej niż ostatnia strefa albo odległość nie jest znana.
create or replace function private.delivery_fee_at(p_restaurant public.restaurants, p_distance_m integer)
returns integer
language sql
stable
as $$
  select case
    when jsonb_array_length(p_restaurant.delivery_fee_tiers) = 0 then p_restaurant.delivery_fee_grosze
    when p_distance_m is null then null
    else (
      select (t ->> 'fee_grosze')::integer
      from jsonb_array_elements(p_restaurant.delivery_fee_tiers) with ordinality e(t, i)
      where p_distance_m <= (t ->> 'km')::numeric * 1000
      order by i
      limit 1
    )
  end;
$$;

-- Najdalsza strefa w km (null bez stref).
create or replace function private.delivery_max_km(p_restaurant public.restaurants)
returns numeric
language sql
stable
as $$
  select max((t ->> 'km')::numeric) from jsonb_array_elements(p_restaurant.delivery_fee_tiers) t;
$$;

revoke execute on function private.delivery_fee_tiers_ok(jsonb) from public, anon;
revoke execute on function private.delivery_distance_m(public.restaurants, double precision, double precision) from public, anon;
revoke execute on function private.delivery_fee_at(public.restaurants, integer) from public, anon;
revoke execute on function private.delivery_max_km(public.restaurants) from public, anon;
grant execute on function private.delivery_fee_tiers_ok(jsonb) to authenticated;
grant execute on function private.delivery_distance_m(public.restaurants, double precision, double precision) to authenticated;
grant execute on function private.delivery_fee_at(public.restaurants, integer) to authenticated;
grant execute on function private.delivery_max_km(public.restaurants) to authenticated;

-- Wycena dostawy pod adres (koszyk w Table, „Nowe zamówienie” w panelu): odległość, opłata, czy adres jest
-- w obszarze dostawy i najdalsza strefa. Te same funkcje liczą opłatę przy składaniu zamówienia.
create or replace function public.delivery_quote(p_restaurant_id uuid, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_r    restaurants%rowtype;
  v_d    integer;
  v_fee  integer;
begin
  select * into v_r from restaurants where id = p_restaurant_id;
  if not found then
    raise exception 'Nie znaleziono lokalu.';
  end if;
  v_d := private.delivery_distance_m(v_r, p_lat, p_lng);
  v_fee := private.delivery_fee_at(v_r, v_d);
  return jsonb_build_object(
    'distance_m', v_d,
    'fee_grosze', v_fee,
    'in_area', v_fee is not null,
    'tiers', jsonb_array_length(v_r.delivery_fee_tiers) > 0,
    'max_km', private.delivery_max_km(v_r)
  );
end;
$$;

revoke all on function public.delivery_quote(uuid, double precision, double precision) from public;
grant execute on function public.delivery_quote(uuid, double precision, double precision) to anon, authenticated;

-- Zamiana tekstu w definicji funkcji; brak dopasowania przerywa migrację.
create function pg_temp.rep(p_src text, p_old text, p_new text)
returns text
language plpgsql
as $f$
begin
  if position(p_old in p_src) = 0 then
    raise exception 'Nie znaleziono w funkcji: %', left(p_old, 160);
  end if;
  return replace(p_src, p_old, p_new);
end;
$f$;

-- Zamówienie z aplikacji Table: położenie adresu dostawy (nowe parametry na końcu, z domyślnym null). Lokal ze
-- strefami nie przyjmie dostawy bez położenia albo spoza stref; bez stref opłata jak dotąd.
do $$
declare
  v text := pg_get_functiondef(
    'public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text)'::regprocedure
  );
begin
  v := pg_temp.rep(v,
    'p_address_note text DEFAULT NULL::text)',
    'p_address_note text DEFAULT NULL::text, p_lat double precision DEFAULT NULL::double precision, '
      || 'p_lng double precision DEFAULT NULL::double precision)');
  v := pg_temp.rep(v,
    '  v_when     timestamptz;
begin',
    '  v_when     timestamptz;
  v_dist     integer;
begin');
  v := pg_temp.rep(v,
    '  v_fee := case when p_kind = ''delivery'' then v_r.delivery_fee_grosze else 0 end;',
    '  if p_kind = ''delivery'' then
    v_dist := private.delivery_distance_m(v_r, p_lat, p_lng);
    if jsonb_array_length(v_r.delivery_fee_tiers) > 0 then
      if p_lat is null or p_lng is null then
        raise exception ''Nie znaleźliśmy adresu dostawy na mapie. Sprawdź ulicę, numer i miasto. Jeśli to nie pomoże, zaktualizuj aplikację Table.'';
      end if;
      if v_dist is null then
        raise exception ''Lokal nie ma jeszcze położenia na mapie, więc nie policzymy opłaty za dostawę. Zadzwoń do lokalu.'';
      end if;
    end if;
    v_fee := private.delivery_fee_at(v_r, v_dist);
    if v_fee is null then
      raise exception ''Ten adres jest poza obszarem dostawy lokalu (do % km).'',
        replace(trim_scale(private.delivery_max_km(v_r))::text, ''.'', '','');
    end if;
  else
    v_fee := 0;
  end if;');
  v := pg_temp.rep(v,
    'delivery_address, delivery_note, address_note,
    delivery_fee_grosze, payment_choice',
    'delivery_address, delivery_note, address_note,
    delivery_fee_grosze, delivery_distance_m, payment_choice');
  v := pg_temp.rep(v,
    '    v_fee, p_payment,',
    '    v_fee, v_dist, p_payment,');
  drop function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text);
  execute v;
end;
$$;

revoke all on function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text,
  double precision, double precision) from public, anon;
grant execute on function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text,
  double precision, double precision) to authenticated;

-- Opłata za dostawę zamówienia z panelu: z położenia w `p_customer` (`lat`, `lng`). Panel nie odmawia: adres poza
-- strefami dostaje opłatę najdalszej strefy, a nieznalezione położenie opłatę pierwszej (panel to pokazuje przed
-- zapisem).
create or replace function private.panel_delivery_fee(p_restaurant public.restaurants, p_customer jsonb)
returns table (fee_grosze integer, distance_m integer)
language plpgsql
stable
as $$
declare
  v_d integer := private.delivery_distance_m(
    p_restaurant,
    nullif(p_customer ->> 'lat', '')::double precision,
    nullif(p_customer ->> 'lng', '')::double precision
  );
  v_fee integer := private.delivery_fee_at(p_restaurant, v_d);
begin
  if v_fee is null then
    select (t ->> 'fee_grosze')::integer into v_fee
    from jsonb_array_elements(p_restaurant.delivery_fee_tiers) with ordinality e(t, i)
    order by case when v_d is null then i else -i end
    limit 1;
  end if;
  return query select coalesce(v_fee, p_restaurant.delivery_fee_grosze), v_d;
end;
$$;

revoke execute on function private.panel_delivery_fee(public.restaurants, jsonb) from public, anon;
grant execute on function private.panel_delivery_fee(public.restaurants, jsonb) to authenticated;

do $$
declare
  v text := pg_get_functiondef('public.panel_takeaway_create(uuid, text, jsonb, uuid)'::regprocedure);
begin
  v := pg_temp.rep(v,
    '  v_when    timestamptz;
begin',
    '  v_when    timestamptz;
  v_fee     record;
begin');
  v := pg_temp.rep(v,
    '  perform pg_advisory_xact_lock(hashtext(''order-number:'' || p_restaurant_id::text));',
    '  select * into v_fee from private.panel_delivery_fee(v_r, p_customer);

  perform pg_advisory_xact_lock(hashtext(''order-number:'' || p_restaurant_id::text));');
  v := pg_temp.rep(v,
    'delivery_fee_grosze, payment_choice, payment_status, fulfillment, opened_by, opened_by_member, scheduled_for',
    'delivery_fee_grosze, delivery_distance_m, payment_choice, payment_status, fulfillment, opened_by, opened_by_member, scheduled_for');
  v := pg_temp.rep(v,
    '    case when p_kind = ''delivery'' then v_r.delivery_fee_grosze else 0 end,',
    '    case when p_kind = ''delivery'' then v_fee.fee_grosze else 0 end,
    case when p_kind = ''delivery'' then v_fee.distance_m end,');
  execute v;
end;
$$;

-- Zmiana danych zamówienia z panelu: nowy adres z położeniem liczy opłatę od nowa. Starsza wersja panelu nie wysyła
-- położenia (brak klucza `lat`): opłata zostaje.
do $$
declare
  v text := pg_get_functiondef('public.panel_takeaway_update(uuid, jsonb, uuid)'::regprocedure);
begin
  v := pg_temp.rep(v,
    '  v_when   timestamptz;
begin',
    '  v_when   timestamptz;
  v_r      restaurants%rowtype;
  v_fee    record;
begin');
  v := pg_temp.rep(v,
    '  if p_customer ? ''scheduled_for'' then',
    '  if v_order.kind = ''delivery'' and p_customer ? ''lat'' then
    select * into v_r from restaurants where id = v_order.restaurant_id;
    select * into v_fee from private.panel_delivery_fee(v_r, p_customer);
    update orders
    set delivery_fee_grosze = v_fee.fee_grosze,
        delivery_distance_m = v_fee.distance_m
    where id = p_order_id;
  end if;

  if p_customer ? ''scheduled_for'' then');
  execute v;
end;
$$;
