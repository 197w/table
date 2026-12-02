-- 02.12.2026, prośby użytkownika:
-- 1. „Jak chcesz dodać składnik, niech też będzie możliwość zaznaczenia Normalnie, a nie tylko Podwójnie, Potrójnie”:
--    nowy rodzaj zmiany 'normal' (inny składnik w zwykłej ilości). W magazynie jak bez zmiany (1 porcja).
-- 2. „Dopóki nie masz wybranego auta, nie można brać kursów”: w lokalu z flotą (private.vehicle_check_required)
--    automatyczny przydział już pomijał dostawcę bez kontroli auta na tej zmianie (courier_queue.located), ale kurs
--    dawało się dostać ręcznie z panelu (przypisanie, łączenie w kurs), przez oddanie od innego dostawcy i odebrać.
--    Teraz wszystkie te drogi wymagają auta (private.vehicle_ready), a panel widzi, kto go nie ma (panel_couriers).

create or replace function private.item_changes(p_menu_item_id uuid, p_changes jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_c       jsonb;
  v_out     jsonb := '[]'::jsonb;
  v_name    text;
  v_item    uuid;
begin
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    return '[]'::jsonb;
  end if;
  if jsonb_array_length(p_changes) > 20 then
    raise exception 'Najwyżej 20 zmian składników w jednej pozycji.';
  end if;
  for v_c in select * from jsonb_array_elements(p_changes) loop
    v_name := nullif(btrim(v_c ->> 'name'), '');
    if v_name is null or char_length(v_name) > 40 then
      raise exception 'Nazwa składnika ma od 1 do 40 znaków.';
    end if;
    if coalesce(v_c ->> 'kind', '') not in ('normal', 'double', 'triple', 'without', 'extra') then
      raise exception 'Składnik może być normalnie, podwójnie albo potrójnie.';
    end if;
    v_item := null;
    if nullif(v_c ->> 'item_id', '') is not null then
      select r.item_id into v_item from public.menu_item_ingredients r
      where r.menu_item_id = p_menu_item_id and r.item_id = (v_c ->> 'item_id')::uuid;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('name', v_name, 'kind', v_c ->> 'kind', 'item_id', v_item));
  end loop;
  return v_out;
end;
$$;

-- Dostawcy na zmianie dla panelu, z informacją, czy mają auto (kontrolę auta na tej zmianie albo lokal bez floty).
drop function public.panel_couriers(uuid);
create function public.panel_couriers(p_restaurant_id uuid)
returns table(member_id uuid, name text, waiting_since timestamptz, busy boolean, has_vehicle boolean)
language plpgsql
stable
security definer
set search_path = 'public'
as $$
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  return query select q.member_id, q.name, q.waiting_since, q.busy, q.located from private.courier_queue(p_restaurant_id) q;
end;
$$;
revoke execute on function public.panel_couriers(uuid) from public, anon;
grant execute on function public.panel_couriers(uuid) to authenticated, service_role;

create or replace function public.panel_takeaway_assign(p_order_id uuid, p_courier uuid default null)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_order  orders%rowtype;
begin
  v_order := private.takeaway_order(p_order_id);
  if v_order.kind <> 'delivery' or v_order.fulfillment not in ('accepted', 'ready') then
    raise exception 'Dostawcę zmienia się, zanim zamówienie wyjedzie z lokalu.';
  end if;
  if p_courier is not null
     and not exists (select 1 from private.courier_queue(v_order.restaurant_id) q where q.member_id = p_courier) then
    raise exception 'Ten dostawca nie jest teraz na zmianie.';
  end if;
  if p_courier is not null and not coalesce(private.vehicle_ready(p_courier), true) then
    raise exception 'Ten dostawca nie wybrał jeszcze auta. Kursy dostanie po kontroli auta w Table for employees.';
  end if;
  update orders set courier_member = p_courier, courier_assigned_at = case when p_courier is null then null else now() end
  where id = p_order_id or id in (select private.course_waiting(v_order.course_id));
end;
$$;

create or replace function public.panel_takeaway_merge(p_order_ids uuid[], p_courier uuid default null, p_member_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_restaurant  uuid;
  v_count       integer;
  v_course      uuid;
  v_courier     uuid;
begin
  select count(distinct id), min(restaurant_id::text)::uuid into v_count, v_restaurant
  from orders where id = any (p_order_ids);
  if coalesce(array_length(p_order_ids, 1), 0) < 2 or v_count < 2 then
    raise exception 'Wybierz co najmniej dwa zamówienia.';
  end if;
  if (select count(distinct restaurant_id) from orders where id = any (p_order_ids)) <> 1 then
    raise exception 'Nie znaleziono zamówień.';
  end if;
  perform private.require_permission(v_restaurant, 'orders');
  perform private.check_member(v_restaurant, p_member_id);
  perform pg_advisory_xact_lock(hashtext('dispatch:' || v_restaurant::text));
  if exists (
    select 1 from orders
    where id = any (p_order_ids) and (kind <> 'delivery' or fulfillment not in ('accepted', 'ready'))
  ) then
    raise exception 'Połączyć można tylko przyjęte dostawy, które jeszcze nie wyjechały z lokalu.';
  end if;

  select o.course_id into v_course
  from orders o
  where o.id = any (p_order_ids) and o.course_id is not null
    and not exists (
      select 1 from orders x where x.course_id = o.course_id and x.fulfillment not in ('accepted', 'ready')
    )
  limit 1;
  v_course := coalesce(v_course, gen_random_uuid());

  if p_courier is not null then
    if not exists (select 1 from private.courier_queue(v_restaurant) q where q.member_id = p_courier) then
      raise exception 'Ten dostawca nie jest teraz na zmianie.';
    end if;
    if not coalesce(private.vehicle_ready(p_courier), true) then
      raise exception 'Ten dostawca nie wybrał jeszcze auta. Kursy dostanie po kontroli auta w Table for employees.';
    end if;
    v_courier := p_courier;
  else
    select courier_member into v_courier from orders
    where (id = any (p_order_ids) or id in (select private.course_waiting(v_course)))
      and courier_member is not null
    order by courier_assigned_at nulls last
    limit 1;
  end if;

  update orders
  set course_id = v_course,
      courier_member = v_courier,
      courier_assigned_at = case
        when v_courier is null then null
        when courier_member is distinct from v_courier then now()
        else courier_assigned_at
      end
  where id = any (p_order_ids) or id in (select private.course_waiting(v_course));

  perform private.dispatch_deliveries(v_restaurant);
  return v_course;
end;
$$;

create or replace function public.staff_delivery_handover(p_order_id uuid, p_member_id uuid, p_to_member uuid default null)
returns text
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_member  staff_members%rowtype;
  v_order   orders%rowtype;
  v_to      uuid;
begin
  v_member := private.my_member(p_member_id);
  select * into v_order from orders where id = p_order_id and courier_member = p_member_id for update;
  if not found then
    raise exception 'To nie jest Twój kurs.';
  end if;
  if v_order.fulfillment not in ('accepted', 'ready') then
    raise exception 'Kurs można oddać tylko przed odebraniem zamówienia z lokalu.';
  end if;
  if p_to_member is not null then
    if p_to_member = p_member_id then
      raise exception 'Wybierz innego dostawcę.';
    end if;
    select q.member_id into v_to from private.courier_queue(v_member.restaurant_id) q where q.member_id = p_to_member;
    if v_to is null then
      raise exception 'Ten dostawca nie jest teraz na zmianie.';
    end if;
    if not coalesce(private.vehicle_ready(v_to), true) then
      raise exception 'Ten dostawca nie wybrał jeszcze auta.';
    end if;
  else
    select q.member_id into v_to from private.courier_queue(v_member.restaurant_id) q
    where not q.busy and q.located and q.member_id <> p_member_id
    limit 1;
    if v_to is null then
      raise exception 'Nie ma teraz innego wolnego dostawcy. Oddaj kurs wybranej osobie albo zostaw go sobie.';
    end if;
  end if;
  update orders set courier_member = v_to, courier_assigned_at = now()
  where courier_member = p_member_id
    and (id = p_order_id or id in (select private.course_waiting(v_order.course_id)));
  update staff_members set courier_ready_at = now() where id = p_member_id;
  return (select name from staff_members where id = v_to);
end;
$$;

create or replace function public.staff_delivery_pickup(p_order_id uuid, p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_member  staff_members%rowtype;
  v_course  uuid;
begin
  v_member := private.my_member(p_member_id);
  perform private.check_member(v_member.restaurant_id, p_member_id);
  if not coalesce(private.vehicle_ready(p_member_id), true) then
    raise exception 'Najpierw wybierz auto: zrób kontrolę auta przed pierwszym kursem.';
  end if;
  select course_id into v_course from orders where id = p_order_id and courier_member = p_member_id;
  update orders set fulfillment = 'on_the_way', picked_up_at = now()
  where courier_member = p_member_id and fulfillment in ('accepted', 'ready')
    and (id = p_order_id or id in (select private.course_waiting(v_course)));
  if not found then
    raise exception 'Ten kurs nie czeka już na Ciebie w lokalu.';
  end if;
end;
$$;
