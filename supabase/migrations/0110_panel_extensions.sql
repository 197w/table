-- Rozszerzenia panelu (10.12.2026, prośba użytkownika: „wszystkie zakładki które są w górnym panelu mają dostać
-- możliwość pobrania w Ustawienia, czyli np. restauracja wykupiła plan, ale nie potrzebują dostaw, więc mogą je
-- sobie odinstalować; te zakładki mają działać w stylu rozszerzeń. MANAGEMENT NIE DA SIĘ ODINSTALOWAĆ”).
--
-- Grupy z górnego paska panelu to rozszerzenia: reservations (Rezerwacje), orders (Zamówienia: rachunki, historia,
-- kompletowanie, odbiór), kitchen (Kuchnia), deliveries (Dostawy: dostawy, mapa, flota), staff (Pracownicy),
-- customers (Baza klientów). Management jest wbudowany. Każdy lokal ma wszystkie, dopóki ich nie odinstaluje
-- (`removed_extensions`, nowe rozszerzenia w przyszłości są od razu u wszystkich).
--
-- Skutki poza panelem (żeby goście nie trafiali w coś, czego lokal nie obsługuje):
-- - bez Dostaw: dostawa wyłączona (`delivery_enabled`), aplikacja gościa jej nie pokazuje;
-- - bez Zamówień: odbiór osobisty wyłączony (`pickup_enabled`), bo zakładka Odbiór jest w Zamówieniach;
-- - bez Rezerwacji: gość nie zarezerwuje stolika ani nie zapisze się na listę oczekujących w aplikacji;
-- - bez Kuchni: danie wysłane na kuchnię jest od razu gotowe do wydania (jak napoje z `show_in_kitchen = false`).
-- Odinstalowanie nie przejdzie, gdy zostawiłoby coś w toku bez zakładki (trwające dostawy, otwarte rachunki,
-- nadchodzące rezerwacje).

alter table public.restaurants
  add column removed_extensions text[] not null default '{}'
  constraint restaurants_removed_extensions_known
    check (removed_extensions <@ array['reservations', 'orders', 'kitchen', 'deliveries', 'staff', 'customers']);

create or replace function private.extension_removed(p_restaurant_id uuid, p_key text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select p_key = any (r.removed_extensions) from public.restaurants r where r.id = p_restaurant_id), false)
$$;

-- Wyłączone rozszerzenie wyłącza to, co goście widzą w aplikacji, i nie da się tego włączyć z Ustawień.
create or replace function private.restaurants_extensions_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if 'deliveries' = any (new.removed_extensions) then
    new.delivery_enabled := false;
  end if;
  if 'orders' = any (new.removed_extensions) then
    new.pickup_enabled := false;
  end if;
  return new;
end;
$$;

create trigger restaurants_extensions_guard
  before insert or update of removed_extensions, delivery_enabled, pickup_enabled on public.restaurants
  for each row execute function private.restaurants_extensions_guard();

-- Bez Kuchni wysłane danie jest od razu gotowe do wydania.
create or replace function private.order_item_without_kitchen()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'sent'
     and (tg_op = 'INSERT' or old.status is distinct from 'sent')
     and private.extension_removed(new.restaurant_id, 'kitchen') then
    new.status := 'ready';
    new.ready_at := coalesce(new.ready_at, now());
  end if;
  return new;
end;
$$;

create trigger order_items_without_kitchen
  before insert or update of status on public.order_items
  for each row execute function private.order_item_without_kitchen();

-- Bez Rezerwacji gość nie rezerwuje w aplikacji (rezerwacje z panelu są w zakładce, której wtedy nie ma).
create or replace function private.reservations_extension_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.source = 'app' and private.extension_removed(new.restaurant_id, 'reservations') then
    raise exception 'Ten lokal nie przyjmuje teraz rezerwacji w aplikacji. Zadzwoń do lokalu.';
  end if;
  return new;
end;
$$;

create trigger reservations_extension_check
  before insert on public.reservations
  for each row execute function private.reservations_extension_check();

create or replace function private.waitlist_extension_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.extension_removed(new.restaurant_id, 'reservations') then
    raise exception 'Ten lokal nie przyjmuje teraz rezerwacji w aplikacji. Zadzwoń do lokalu.';
  end if;
  return new;
end;
$$;

create trigger waitlist_extension_check
  before insert on public.waitlist_entries
  for each row execute function private.waitlist_extension_check();

revoke all on function private.extension_removed(uuid, text) from public, anon, authenticated;
revoke all on function private.restaurants_extensions_guard() from public, anon, authenticated;
revoke all on function private.order_item_without_kitchen() from public, anon, authenticated;
revoke all on function private.reservations_extension_check() from public, anon, authenticated;
revoke all on function private.waitlist_extension_check() from public, anon, authenticated;

-- Instalowanie i odinstalowanie rozszerzenia (kierownik albo właściciel). Zwraca odinstalowane po zmianie.
create or replace function public.panel_set_extension(p_restaurant_id uuid, p_key text, p_installed boolean)
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count    integer;
  v_removed  text[];
begin
  if not private.has_staff_role(p_restaurant_id, 'manager') then
    raise exception 'Rozszerzenia instaluje i odinstalowuje kierownik albo właściciel.';
  end if;
  if p_key = 'management' then
    raise exception 'Management jest wbudowany w panel i nie da się go odinstalować.';
  end if;
  if p_key is null or p_key not in ('reservations', 'orders', 'kitchen', 'deliveries', 'staff', 'customers') then
    raise exception 'Nie ma takiego rozszerzenia.';
  end if;

  if not p_installed then
    if p_key = 'deliveries' then
      select count(*) into v_count from orders
      where restaurant_id = p_restaurant_id and kind = 'delivery'
        and fulfillment in ('placed', 'accepted', 'ready', 'on_the_way');
      if v_count > 0 then
        raise exception 'Najpierw zakończ albo anuluj trwające dostawy (%). Bez rozszerzenia nie będzie ich widać.', v_count;
      end if;
    elsif p_key = 'orders' then
      select count(*) into v_count from orders
      where restaurant_id = p_restaurant_id
        and ((kind = 'dine_in' and status = 'open')
          or (kind = 'pickup' and fulfillment in ('draft', 'placed', 'accepted', 'ready')));
      if v_count > 0 then
        raise exception 'Najpierw zamknij otwarte rachunki i zamówienia na odbiór (%). Bez rozszerzenia nie będzie ich widać.', v_count;
      end if;
    elsif p_key = 'reservations' then
      select count(*) into v_count from reservations
      where restaurant_id = p_restaurant_id and status in ('confirmed', 'seated') and ends_at > now()
        and source <> 'block';
      if v_count > 0 then
        raise exception 'Lokal ma nadchodzące rezerwacje (%). Odwołaj je albo poczekaj, aż miną, i spróbuj ponownie.', v_count;
      end if;
    end if;
  end if;

  update restaurants
  set removed_extensions = case
    when p_installed then array_remove(removed_extensions, p_key)
    else (select coalesce(array_agg(distinct x order by x), '{}') from unnest(removed_extensions || p_key) as x)
  end
  where id = p_restaurant_id
  returning removed_extensions into v_removed;

  -- Bez Kuchni to, co czeka na kuchni, od razu jest do wydania.
  if not p_installed and p_key = 'kitchen' then
    update order_items set status = 'ready', ready_at = coalesce(ready_at, now())
    where restaurant_id = p_restaurant_id and status = 'sent';
  end if;
  return v_removed;
end;
$$;

revoke all on function public.panel_set_extension(uuid, text, boolean) from public, anon;
grant execute on function public.panel_set_extension(uuid, text, boolean) to authenticated;

-- Lokale konta panelu: doszły odinstalowane rozszerzenia (zmiana zwracanych kolumn wymaga nowej funkcji).
drop function public.panel_my_restaurants();

create function public.panel_my_restaurants()
returns table (
  id uuid, name text, city text, plan restaurant_plan, role staff_role, timezone text, logo_url text, listed boolean,
  day_close text, removed_extensions text[]
)
language sql
stable
security definer
set search_path = 'public'
as $$
  select r.id, r.name, r.city, r.plan, s.role, r.timezone, r.logo_url, r.listed, to_char(r.day_close, 'HH24:MI'),
         r.removed_extensions
  from restaurant_staff s
  join restaurants r on r.id = s.restaurant_id
  where s.user_id = auth.uid()
  order by r.name
$$;

revoke all on function public.panel_my_restaurants() from public, anon;
grant execute on function public.panel_my_restaurants() to authenticated;
