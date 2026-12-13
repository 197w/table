-- Kody rabatowe w zamówieniach z dostawą i na wynos (13.12.2026, prośba użytkownika: „nie ma kodów rabatowych przy
-- składaniu zamówień na wynos”).
--
-- Gość wpisuje kod w koszyku (`guest_place_order(…, p_discount_code)`): kod lokalu z „Kody rabatowe” albo własny kod
-- osobisty z Konto → Kody (T-XXXXXX, aktywny przez 15 minut). Rabat liczy się od dań, nie od opłaty za dostawę,
-- i zostaje przy zamówieniu (`orders.discount_*`), więc kwota do zapłaty jest ta sama u gościa, dostawcy, w panelu,
-- na paragonie, w rozliczeniach i w podsumowaniu dnia.
--
-- Użycie kodu liczy się, gdy zamówienie trafi do lokalu (przy karcie online po zapłacie), a wraca po odwołaniu,
-- odrzuceniu albo anulowaniu. Limit na jednego gościa liczy rezerwacje i zamówienia razem.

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

-- Czy zamówienie na wynos trafiło do lokalu i nie zostało odwołane (wtedy zajmuje kod).
create or replace function private.takeaway_counts(p_fulfillment text)
returns boolean
language sql
immutable
set search_path to ''
as $$
  select coalesce(p_fulfillment, 'draft') not in ('draft', 'awaiting_payment', 'cancelled', 'rejected');
$$;

-- Limit kodu na jednego gościa: rezerwacje i zamówienia na wynos z aplikacji, bez odwołanych.
create or replace function private.check_guest_discount(p_code public.discount_codes, p_user uuid,
  p_exclude uuid default null)
returns void
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_used integer;
begin
  if p_code.max_uses_per_guest is null or p_user is null then
    return;
  end if;
  select
    (select count(*)
     from public.reservations r
     where r.discount_code_id = p_code.id
       and r.user_id = p_user
       and r.status <> 'cancelled'
       and (p_exclude is null or r.id <> p_exclude))
    + (select count(*)
       from public.orders o
       where o.discount_code_id = p_code.id
         and o.guest_id = p_user
         and o.kind <> 'dine_in'
         and private.takeaway_counts(o.fulfillment)
         and (p_exclude is null or o.id <> p_exclude))
  into v_used;
  if v_used >= p_code.max_uses_per_guest then
    if p_code.max_uses_per_guest = 1 then
      raise exception 'Ten kod można użyć tylko raz, a już go użyłeś.';
    end if;
    raise exception 'Ten kod można użyć najwyżej % razy na osobę.', p_code.max_uses_per_guest;
  end if;
end;
$$;

-- Kod osobisty (T-XXXXXX) wpisany jak kod lokalu, np. przy rezerwacji: mówimy, gdzie on działa.
create or replace function private.valid_discount(p_restaurant_id uuid, p_code text, p_day date)
returns public.discount_codes
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_code public.discount_codes;
begin
  select * into v_code from public.discount_codes
  where restaurant_id = p_restaurant_id and code = upper(btrim(p_code));
  if not found and exists (
    select 1 from public.guest_codes g where g.restaurant_id = p_restaurant_id and g.code = upper(btrim(p_code))
  ) then
    raise exception 'To kod osobisty z Konto → Kody. Pokaż go kelnerowi przy rachunku albo wpisz w zamówieniu na wynos.';
  end if;
  if not found or not coalesce(v_code.active, false) then
    raise exception 'Ten kod rabatowy nie działa w tym lokalu.';
  end if;
  if v_code.valid_from is not null and p_day < v_code.valid_from then
    raise exception 'Kod działa od %.', to_char(v_code.valid_from, 'DD.MM.YYYY');
  end if;
  if v_code.valid_until is not null and p_day > v_code.valid_until then
    raise exception 'Kod był ważny do %.', to_char(v_code.valid_until, 'DD.MM.YYYY');
  end if;
  if v_code.max_uses is not null and v_code.uses >= v_code.max_uses then
    raise exception 'Ten kod został już wykorzystany.';
  end if;
  return v_code;
end;
$$;

-- Własny kod osobisty gościa do zamówienia na wynos. Pusty wiersz: to nie jest kod osobisty tego gościa.
create or replace function private.own_guest_code(p_restaurant_id uuid, p_code text, p_user uuid)
returns public.guest_codes
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v public.guest_codes;
begin
  select * into v from public.guest_codes
  where restaurant_id = p_restaurant_id and code = upper(btrim(p_code)) and user_id = p_user;
  if not found then
    return null;
  end if;
  if v.used_at is not null then
    raise exception 'Ten kod został już wykorzystany.';
  end if;
  if v.active_until is null or v.active_until <= now() then
    raise exception 'Kod wygasł. Aktywuj go jeszcze raz w Konto → Kody.';
  end if;
  return v;
end;
$$;

revoke execute on function private.takeaway_counts(text) from public, anon;
revoke execute on function private.own_guest_code(uuid, text, uuid) from public, anon, authenticated;

-- Sprawdzenie kodu przed rezerwacją albo (p_takeaway) przed zamówieniem na wynos. p_starts_at: dzień wizyty albo
-- godzina zamówienia, null = dziś.
drop function public.guest_check_discount(uuid, text, timestamptz);
create function public.guest_check_discount(p_restaurant_id uuid, p_code text, p_starts_at timestamptz default null,
  p_takeaway boolean default false)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_code  discount_codes;
  v_guest guest_codes;
  v_tz    text;
begin
  if auth.uid() is null then
    raise exception 'Zaloguj się, żeby użyć kodu rabatowego.';
  end if;
  if p_takeaway then
    v_guest := private.own_guest_code(p_restaurant_id, p_code, auth.uid());
    if v_guest.id is not null then
      return jsonb_build_object('code', v_guest.code, 'kind', v_guest.kind, 'value', v_guest.value,
        'min_total', v_guest.min_total_grosze);
    end if;
  end if;
  select coalesce(timezone, 'Europe/Warsaw') into v_tz from restaurants where id = p_restaurant_id;
  v_code := private.valid_discount(p_restaurant_id, p_code, (coalesce(p_starts_at, now()) at time zone v_tz)::date);
  perform private.check_guest_discount(v_code, auth.uid());
  return jsonb_build_object(
    'code', v_code.code,
    'kind', v_code.kind,
    'value', v_code.value,
    'min_total', v_code.min_total_grosze
  );
end;
$$;
revoke all on function public.guest_check_discount(uuid, text, timestamptz, boolean) from public, anon;
grant execute on function public.guest_check_discount(uuid, text, timestamptz, boolean) to authenticated;

-- Kod w nowym zamówieniu na wynos: sprawdza go, zapisuje przy zamówieniu i zwraca rabat w groszach.
-- p_total: suma dań bez opłaty za dostawę.
create or replace function private.takeaway_apply_code(p_order_id uuid, p_code text, p_total integer)
returns integer
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_order public.orders;
  v_code  public.discount_codes;
  v_guest public.guest_codes;
  v_tz    text;
  v_disc  record;
begin
  if nullif(btrim(p_code), '') is null then
    return 0;
  end if;
  select * into v_order from public.orders where id = p_order_id;
  v_guest := private.own_guest_code(v_order.restaurant_id, p_code, v_order.guest_id);
  if v_guest.id is not null then
    v_order.guest_code_id := v_guest.id;
    v_order.discount_code := v_guest.code;
    v_order.discount_kind := v_guest.kind;
    v_order.discount_value := v_guest.value;
    v_order.discount_min_grosze := v_guest.min_total_grosze;
  else
    select coalesce(timezone, 'Europe/Warsaw') into v_tz from public.restaurants where id = v_order.restaurant_id;
    v_code := private.valid_discount(v_order.restaurant_id, p_code,
      (coalesce(v_order.scheduled_for, now()) at time zone v_tz)::date);
    perform private.check_guest_discount(v_code, v_order.guest_id, v_order.id);
    v_order.discount_code_id := v_code.id;
    v_order.discount_code := v_code.code;
    v_order.discount_kind := v_code.kind;
    v_order.discount_value := v_code.value;
    v_order.discount_min_grosze := v_code.min_total_grosze;
  end if;
  v_disc := private.bill_discount(v_order, p_total);
  if v_disc.min_missing is not null then
    raise exception 'Kod % działa od % zł za dania. Brakuje % zł.', v_order.discount_code,
      replace(to_char(v_disc.min_total / 100.0, 'FM999990.00'), '.', ','),
      replace(to_char(v_disc.min_missing / 100.0, 'FM999990.00'), '.', ',');
  end if;
  update public.orders
  set discount_code_id = v_order.discount_code_id, guest_code_id = v_order.guest_code_id,
      discount_code = v_order.discount_code, discount_kind = v_order.discount_kind,
      discount_value = v_order.discount_value, discount_min_grosze = v_order.discount_min_grosze,
      discount_grosze = v_disc.amount, discount_label = v_disc.label
  where id = p_order_id;
  return v_disc.amount;
end;
$$;
revoke execute on function private.takeaway_apply_code(uuid, text, integer) from public, anon, authenticated;

-- Użycie kodu: zajęte, gdy zamówienie na wynos trafia do lokalu, oddane po odwołaniu, odrzuceniu albo anulowaniu.
create or replace function private.takeaway_code_usage()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_now    boolean := (new.discount_code_id is not null or new.guest_code_id is not null)
                      and private.takeaway_counts(new.fulfillment);
  v_before boolean := false;
  v_code   public.discount_codes;
begin
  if tg_op = 'UPDATE' then
    v_before := (old.discount_code_id is not null or old.guest_code_id is not null)
                and private.takeaway_counts(old.fulfillment);
  end if;
  if v_now and not v_before then
    if new.discount_code_id is not null then
      update public.discount_codes set uses = uses + 1
      where id = new.discount_code_id and (max_uses is null or uses < max_uses)
      returning * into v_code;
      if not found then
        raise exception 'Ten kod został już wykorzystany.';
      end if;
      perform private.check_guest_discount(v_code, new.guest_id, new.id);
    else
      update public.guest_codes set used_at = now(), used_order_id = new.id
      where id = new.guest_code_id and used_at is null;
      if not found then
        raise exception 'Ten kod został już wykorzystany.';
      end if;
    end if;
  elsif v_before and not v_now then
    if old.discount_code_id is not null then
      update public.discount_codes set uses = greatest(uses - 1, 0) where id = old.discount_code_id;
    else
      update public.guest_codes set used_at = null, used_order_id = null
      where id = old.guest_code_id and used_order_id = old.id;
    end if;
  end if;
  return new;
end;
$$;
revoke execute on function private.takeaway_code_usage() from public, anon, authenticated;

drop trigger if exists orders_takeaway_code_usage on public.orders;
create trigger orders_takeaway_code_usage
  after insert or update of fulfillment, discount_code_id, guest_code_id on public.orders
  for each row when (new.kind <> 'dine_in')
  execute function private.takeaway_code_usage();

-- Anulowana albo zmieniona pozycja zamówienia na wynos: rabat liczy się od nowa od tego, co zostało. Minimalnej kwoty
-- już nie sprawdzamy: gość ją spełnił, a pozycję zabrał lokal.
create or replace function private.takeaway_discount_recalc()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_order public.orders;
  v_total integer;
  v_disc  record;
begin
  select * into v_order from public.orders
  where id = case when tg_op = 'DELETE' then old.order_id else new.order_id end
    and kind <> 'dine_in' and status = 'open' and discount_kind is not null;
  if not found then
    return null;
  end if;
  select coalesce(sum(i.unit_price_grosze * i.quantity), 0) into v_total
  from public.order_items i where i.order_id = v_order.id and i.status <> 'cancelled';
  v_disc := private.bill_discount(v_order, v_total, 2147483647);
  if v_disc.amount <> v_order.discount_grosze then
    update public.orders set discount_grosze = v_disc.amount where id = v_order.id;
  end if;
  return null;
end;
$$;
revoke execute on function private.takeaway_discount_recalc() from public, anon, authenticated;

drop trigger if exists order_items_takeaway_discount on public.order_items;
create trigger order_items_takeaway_discount
  after insert or delete or update of status, quantity, unit_price_grosze on public.order_items
  for each row execute function private.takeaway_discount_recalc();

-- Zamówienie z aplikacji Table: kod rabatowy jako nowy parametr na końcu (starsza aplikacja go nie wysyła).
do $$
declare
  v text := pg_get_functiondef(
    'public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text, double precision, double precision)'::regprocedure
  );
begin
  v := pg_temp.rep(v,
    'p_lng double precision DEFAULT NULL::double precision)',
    'p_lng double precision DEFAULT NULL::double precision, p_discount_code text DEFAULT NULL::text)');
  v := pg_temp.rep(v,
    '  v_dist     integer;
begin',
    '  v_dist     integer;
  v_discount integer;
begin');
  v := pg_temp.rep(v,
    '  return jsonb_build_object(''id'', v_order, ''number'', v_number, ''total_grosze'', v_total + v_fee);',
    '  v_discount := private.takeaway_apply_code(v_order, p_discount_code, v_total);

  return jsonb_build_object(''id'', v_order, ''number'', v_number, ''total_grosze'', v_total + v_fee - v_discount,
    ''discount_grosze'', v_discount);');
  drop function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text,
    double precision, double precision);
  execute v;
end;
$$;

revoke all on function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text,
  double precision, double precision, text) from public, anon;
grant execute on function public.guest_place_order(uuid, text, jsonb, text, text, text, text, text, timestamptz, text,
  double precision, double precision, text) to authenticated;

-- Kwoty zamówień na wynos liczone z pozycji i dostawy: po rabacie (dostawca, rozliczenia, klienci, logi, ryzyko).
-- Podsumowanie dnia, eksport, statystyki zespołu i „wcześniejsze zamówienia” odejmowały rabat już wcześniej.
do $$
begin
  execute pg_temp.rep(pg_get_functiondef('private.course_json(public.orders)'::regprocedure),
    'p_order.delivery_fee_grosze + coalesce((',
    'p_order.delivery_fee_grosze - p_order.discount_grosze + coalesce((');
  execute pg_temp.rep(pg_get_functiondef('public.panel_courier_settlements(uuid, date, date)'::regprocedure),
    'o.delivery_fee_grosze + coalesce((',
    'o.delivery_fee_grosze - o.discount_grosze + coalesce((');
  execute pg_temp.rep(pg_get_functiondef('public.panel_customer_history(uuid, text)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
  execute pg_temp.rep(pg_get_functiondef('public.panel_customers(uuid)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
  execute pg_temp.rep(pg_get_functiondef('public.panel_order_risks(uuid, timestamptz)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
  execute pg_temp.rep(pg_get_functiondef('public.panel_activity(uuid, timestamptz, timestamptz, uuid)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
  execute pg_temp.rep(pg_get_functiondef('public.panel_time_machine(uuid, timestamptz)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
  execute pg_temp.rep(
    pg_get_functiondef('public.panel_time_machine_day(uuid, timestamptz, timestamptz)'::regprocedure),
    '+ o.delivery_fee_grosze', '+ o.delivery_fee_grosze - o.discount_grosze');
end;
$$;
