-- Dostawy, 30.12.2026, prośby użytkownika:
-- 1. „W momencie kiedy kurs jest w »Gotowe i w drodze«, ale klikniesz edytuj, kurs cofa się do »Oczekujące«, po
--    zaakceptowaniu edycji wraca na »Gotowe i w drodze«”: panel_takeaway_edit pamięta, skąd cofnęła kurs, a „Gotowe”
--    w edycji odsyła cały kurs. Kurs, który był w drodze z tym samym kierowcą, wraca „w drodze” z tą samą godziną.
-- 2. „Dodaj nowy status w dostawach »Bez zdjęć«, jeśli pracownik ma taki status, to możesz przydzielić go do kursu”:
--    dostawca na zmianie z autem na dziś, ale bez kontroli ze zdjęciami. Kursy daje mu człowiek, kolejka nadal czeka
--    na kontrolę auta (private.vehicle_ready).
-- 3. „Powód anulacji zamówienia” w Table for employees: dostawca w drodze zaznacza, dlaczego nie dostarczył. Zamówienie
--    jest anulowane (bez obrotu), a kierowca wraca do lokalu jak po dostawie.

alter table public.orders add column edit_restore jsonb;
comment on column public.orders.edit_restore is
  'Kurs cofnięty do edycji: skąd ({fulfillment, picked_up_at, courier}). Znika po zatwierdzeniu edycji.';

-- ── Auto na dziś ────────────────────────────────────────────────────────────────────────────────────────────────
-- Dostawca może wziąć kurs: kontrola auta zrobiona albo auto przypisane na dziś (po północy: na dzień, w którym
-- zaczął zmianę). Lokal bez floty: zawsze.
create or replace function private.vehicle_assigned(p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.vehicle_ready(m.id), true)
         or exists (
           select 1
           from public.vehicle_days d
           join public.vehicles v on v.id = d.vehicle_id and v.active
           where d.member_id = m.id
             and (d.day = (now() at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date
                  or d.day in (
                    select (s.started_at at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date
                    from public.staff_shifts s
                    where s.member_id = m.id and s.ended_at is null
                  ))
         )
  from public.staff_members m
  join public.restaurants r on r.id = m.restaurant_id
  where m.id = p_member_id
$$;
revoke all on function private.vehicle_assigned(uuid) from public, anon, authenticated;

-- has_vehicle: można dać kurs, photos: kontrola auta ze zdjęciami zrobiona na tej zmianie.
drop function public.panel_couriers(uuid);
create function public.panel_couriers(p_restaurant_id uuid)
returns table(
  member_id uuid, name text, waiting_since timestamptz, busy boolean, has_vehicle boolean, on_shift boolean, photos boolean
)
language plpgsql
stable
security definer
set search_path = 'public'
as $$
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  return query
    select q.member_id, q.name, q.waiting_since, q.busy, private.vehicle_assigned(q.member_id), true, q.located
    from private.courier_queue(p_restaurant_id) q;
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
  if p_courier is not null and not coalesce(private.vehicle_assigned(p_courier), true) then
    raise exception 'Ten dostawca nie ma jeszcze auta. Wybierz mu auto na dziś.';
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
    if not coalesce(private.vehicle_assigned(p_courier), true) then
      raise exception 'Ten dostawca nie ma jeszcze auta. Wybierz mu auto na dziś.';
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
    if not coalesce(private.vehicle_assigned(v_to), true) then
      raise exception 'Ten dostawca nie ma jeszcze auta.';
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
  if not coalesce(private.vehicle_assigned(p_member_id), true) then
    raise exception 'Najpierw wybierz auto.';
  end if;
  select course_id into v_course from orders where id = p_order_id and courier_member = p_member_id;
  update orders set fulfillment = 'on_the_way', picked_up_at = now(), editing_since = null, edit_restore = null
  where courier_member = p_member_id and fulfillment in ('accepted', 'ready')
    and (id = p_order_id or id in (select private.course_waiting(v_course)));
  if not found then
    raise exception 'Ten kurs nie czeka już na Ciebie w lokalu.';
  end if;
end;
$$;

-- can_take: mogę brać kursy (kontrola auta zrobiona albo auto na dziś).
create or replace function public.staff_vehicle_status(p_member_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_member  staff_members%rowtype;
  v_shift   staff_shifts%rowtype;
  v_tz      text;
  v_day     date;
  v_vehicle uuid;
begin
  v_member := private.my_member(p_member_id);
  select coalesce(timezone, 'Europe/Warsaw') into v_tz from restaurants where id = v_member.restaurant_id;
  v_day := (now() at time zone v_tz)::date;
  select * into v_shift from staff_shifts where member_id = p_member_id and ended_at is null
  order by started_at desc limit 1;
  select vehicle_id into v_vehicle from vehicle_days where member_id = p_member_id and day = v_day;
  return jsonb_build_object(
    'required', private.courier_today(p_member_id) and private.vehicle_check_required(v_member.restaurant_id),
    'on_shift', v_shift.id is not null,
    'can_take', coalesce(private.vehicle_assigned(p_member_id), true),
    'vehicle_id', v_vehicle,
    'start', (select jsonb_build_object('vehicle_id', c.vehicle_id, 'odometer_km', c.odometer_km, 'at', c.created_at)
              from vehicle_checks c where c.shift_id = v_shift.id and c.kind = 'start'
              order by c.created_at desc limit 1),
    'end', (select jsonb_build_object('vehicle_id', c.vehicle_id, 'odometer_km', c.odometer_km, 'at', c.created_at)
            from vehicle_checks c where c.shift_id = v_shift.id and c.kind = 'end'
            order by c.created_at desc limit 1),
    'vehicles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', v.id, 'name', v.name, 'plate', v.plate, 'kind', v.kind,
        'last_km', (select c.odometer_km from vehicle_checks c
                    where c.vehicle_id = v.id and c.odometer_km is not null
                    order by c.created_at desc limit 1),
        'taken_by', (select m.name from vehicle_days d join staff_members m on m.id = d.member_id
                     where d.vehicle_id = v.id and d.day = v_day and d.member_id <> p_member_id)
      ) order by v.name)
      from vehicles v where v.restaurant_id = v_member.restaurant_id and v.active
    ), '[]'::jsonb)
  );
end;
$$;

-- ── Edycja kursu ────────────────────────────────────────────────────────────────────────────────────────────────
-- Gałąź „accepted” zostaje dla panelu 0.66.1 (tam „Edytuj” odblokowuje wybór kierowcy).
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
  if v_order.ready_at is null or now() - v_order.ready_at > interval '5 minutes' then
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

-- „Gotowe”. W edycji: zatwierdza cały kurs (dostawy z kursu, które kuchnia już zbiła).
create or replace function public.panel_takeaway_ready(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_order  orders%rowtype;
begin
  v_order := private.takeaway_order(p_order_id);
  if v_order.fulfillment <> 'accepted' then
    raise exception 'Zamówienie nie czeka na oznaczenie jako gotowe.';
  end if;
  if v_order.kind = 'delivery' and v_order.courier_member is null then
    raise exception 'Najpierw wybierz kierowcę. Bez kierowcy dostawa nie może być gotowa.';
  end if;
  update orders o
  set fulfillment = case when x.on_the_way then 'on_the_way' else 'ready' end,
      picked_up_at = case when x.on_the_way then (o.edit_restore ->> 'picked_up_at')::timestamptz end,
      ready_at = now(),
      editing_since = null,
      edit_restore = null
  from (
    select i.id,
           coalesce(i.edit_restore ->> 'fulfillment' = 'on_the_way'
                    and (i.edit_restore ->> 'courier')::uuid = i.courier_member, false) as on_the_way
    from orders i
    where i.id = p_order_id
       or (v_order.editing_since is not null and v_order.course_id is not null and i.course_id = v_order.course_id
           and i.fulfillment = 'accepted'
           and not exists (select 1 from order_items oi where oi.order_id = i.id and oi.status in ('new', 'sent')))
  ) x
  where o.id = x.id;
end;
$$;

-- ── Niedostarczone ──────────────────────────────────────────────────────────────────────────────────────────────
alter table public.delivery_problems drop constraint delivery_problems_reason_check;
alter table public.delivery_problems add constraint delivery_problems_reason_check check (reason in (
  'no_contact', 'no_open', 'address', 'no_entry', 'refused', 'payment', 'damaged', 'accident', 'vehicle', 'delay', 'other'
));
alter table public.delivery_problems drop constraint delivery_problems_resolved_how_check;
alter table public.delivery_problems add constraint delivery_problems_resolved_how_check
  check (resolved_how in ('panel', 'courier', 'closed', 'undelivered'));

-- Powód słowami, tak jak widzi go gość w swoim zamówieniu. Null: nieznany klucz.
create or replace function private.delivery_reason_label(p_reason text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_reason
    when 'no_contact' then 'brak kontaktu z klientem'
    when 'no_open' then 'klient nie otworzył drzwi'
    when 'address' then 'nie udało się znaleźć adresu'
    when 'no_entry' then 'brak wejścia do budynku'
    when 'refused' then 'klient odmówił przyjęcia'
    when 'payment' then 'problem z płatnością'
    when 'damaged' then 'zamówienie uszkodzone'
    when 'accident' then 'wypadek'
    when 'vehicle' then 'awaria auta'
    when 'delay' then 'duże opóźnienie'
    when 'other' then 'inny powód'
  end
$$;
revoke all on function private.delivery_reason_label(text) from public, anon, authenticated;

create or replace function public.staff_delivery_problem(
  p_order_id uuid,
  p_member_id uuid,
  p_reason text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member  staff_members%rowtype;
  v_order   orders%rowtype;
  v_note    text := nullif(btrim(coalesce(p_note, '')), '');
begin
  v_member := private.my_member(p_member_id);
  select * into v_order from orders where id = p_order_id and courier_member = p_member_id for update;
  if not found then
    raise exception 'To nie jest Twój kurs.';
  end if;
  if v_order.fulfillment <> 'on_the_way' then
    raise exception 'Problem zgłosisz, gdy jesteś w drodze z zamówieniem.';
  end if;
  if private.delivery_reason_label(p_reason) is null then
    raise exception 'Wybierz powód z listy.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Opisz problem w kilku słowach.';
  end if;
  if char_length(v_note) > 300 then
    raise exception 'Opis może mieć najwyżej 300 znaków.';
  end if;

  insert into delivery_problems (order_id, restaurant_id, member_id, reason, note)
  values (p_order_id, v_order.restaurant_id, v_member.id, p_reason, v_note);
  update orders set problem_at = now() where id = p_order_id;
end;
$$;

-- „Powód anulacji zamówienia”: dostawca w drodze nie dostarczył. Dania zostają na rachunku (jedzenie zrobione,
-- składniki zużyte), ale anulowany rachunek nie wchodzi do obrotu ani do pobranych pieniędzy. Dostawca zostaje przy
-- zamówieniu i jest zajęty, dopóki w lokalu nie zaznaczą „w lokalu” (panel_courier_returned).
create or replace function public.staff_delivery_cancel(
  p_order_id uuid,
  p_member_id uuid,
  p_reason text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member  staff_members%rowtype;
  v_order   orders%rowtype;
  v_note    text := nullif(btrim(coalesce(p_note, '')), '');
begin
  v_member := private.my_member(p_member_id);
  select * into v_order from orders where id = p_order_id and courier_member = p_member_id for update;
  if not found then
    raise exception 'To nie jest Twój kurs.';
  end if;
  if v_order.fulfillment <> 'on_the_way' or v_order.status <> 'open' then
    raise exception 'Anulować możesz tylko zamówienie, z którym jesteś w drodze.';
  end if;
  if p_reason = 'delay' or private.delivery_reason_label(p_reason) is null then
    raise exception 'Wybierz powód z listy.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Opisz powód w kilku słowach.';
  end if;
  if char_length(v_note) > 300 then
    raise exception 'Opis może mieć najwyżej 300 znaków.';
  end if;

  update order_items set status = 'served' where order_id = p_order_id and status in ('new', 'sent', 'ready');
  update orders
  set fulfillment = 'cancelled',
      status = 'cancelled',
      closed_at = now(),
      closed_by = auth.uid(),
      closed_by_member = p_member_id,
      reject_reason = 'Nie dostarczono: ' || private.delivery_reason_label(p_reason)
  where id = p_order_id;
  insert into delivery_problems (
    order_id, restaurant_id, member_id, reason, note, resolved_at, resolved_by_member, resolved_how
  )
  values (p_order_id, v_order.restaurant_id, v_member.id, p_reason, v_note, now(), v_member.id, 'undelivered');
end;
$$;
revoke all on function public.staff_delivery_cancel(uuid, uuid, text, text) from public, anon;
grant execute on function public.staff_delivery_cancel(uuid, uuid, text, text) to authenticated;

-- Dostawca wraca do lokalu: po dostarczeniu albo z niedostarczonym zamówieniem (0129).
create or replace function private.courier_queue(p_restaurant_id uuid)
returns table(member_id uuid, name text, waiting_since timestamptz, busy boolean, located boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id,
         m.name,
         greatest(s.started_at, coalesce(m.courier_ready_at, s.started_at)),
         exists (
           select 1 from public.orders o
           where o.courier_member = m.id
             and (o.fulfillment in ('accepted', 'ready', 'on_the_way')
                  or (o.kind = 'delivery' and o.courier_returned_at is null
                      and ((o.fulfillment = 'delivered' and o.delivered_at >= s.started_at)
                           or (o.fulfillment = 'cancelled' and o.closed_at >= s.started_at))))
         ),
         coalesce(private.vehicle_ready(m.id), true)
  from public.staff_members m
  join public.staff_shifts s on s.member_id = m.id and s.ended_at is null
  where m.restaurant_id = p_restaurant_id
    and m.active
    and private.courier_today(m.id)
  order by 4, 5 desc, 3, s.started_at
$$;

create or replace function public.panel_courier_returned(p_order_id uuid, p_member_id uuid default null)
returns integer
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_order  orders%rowtype;
  v_count  integer;
begin
  v_order := private.takeaway_order(p_order_id);
  perform private.check_member(v_order.restaurant_id, p_member_id);
  if v_order.kind <> 'delivery'
     or not (v_order.fulfillment = 'delivered'
             or (v_order.fulfillment = 'cancelled' and v_order.courier_member is not null)) then
    raise exception 'Zamówienie nie jest jeszcze dostarczone.';
  end if;
  if v_order.courier_returned_at is not null then
    raise exception 'Kierowca już wrócił, zamówienie jest zakończone.';
  end if;
  update orders set courier_returned_at = now()
  where restaurant_id = v_order.restaurant_id and kind = 'delivery' and fulfillment in ('delivered', 'cancelled')
    and courier_returned_at is null
    and (id = p_order_id or (v_order.courier_member is not null and courier_member = v_order.courier_member));
  get diagnostics v_count = row_count;
  if v_order.courier_member is not null then
    update staff_members set courier_ready_at = now() where id = v_order.courier_member;
  end if;
  perform private.dispatch_deliveries(v_order.restaurant_id);
  return v_count;
end;
$$;

create or replace function public.panel_takeaway_finish(p_order_id uuid, p_method text default 'cash', p_member_id uuid default null)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_order   orders%rowtype;
  v_method  text;
begin
  v_order := private.takeaway_order(p_order_id);
  perform private.require_permission(v_order.restaurant_id, 'orders_close');
  perform private.check_member(v_order.restaurant_id, p_member_id);
  if v_order.status <> 'open' or v_order.fulfillment in ('delivered', 'rejected', 'cancelled') then
    raise exception 'To zamówienie jest już zamknięte.';
  end if;
  if v_order.fulfillment in ('draft', 'awaiting_payment') then
    raise exception 'To zamówienie nie zostało jeszcze przyjęte. Anuluj je albo dokończ w Zamówieniach.';
  end if;
  if p_method is null or p_method not in ('cash', 'card', 'other') then
    raise exception 'Wybierz formę płatności.';
  end if;
  v_method := case v_order.payment_choice
    when 'card_online' then 'card'
    when 'prepaid' then 'other'
    else p_method
  end;

  update order_items set status = 'served' where order_id = p_order_id and status in ('new', 'sent', 'ready');
  update orders
  set fulfillment = 'delivered',
      delivered_at = coalesce(delivered_at, now()),
      status = 'paid',
      payment_status = 'paid',
      payment_method = v_method,
      closed_at = now(),
      closed_by = auth.uid(),
      closed_by_member = p_member_id,
      courier_returned_at = case when kind = 'delivery' then now() else courier_returned_at end
  where id = p_order_id;

  if v_order.kind = 'delivery' and v_order.courier_member is not null then
    update orders set courier_returned_at = now()
    where courier_member = v_order.courier_member and kind = 'delivery' and fulfillment in ('delivered', 'cancelled')
      and courier_returned_at is null;
    update staff_members set courier_ready_at = now() where id = v_order.courier_member;
  end if;
  perform private.dispatch_deliveries(v_order.restaurant_id);
end;
$$;

create or replace function public.staff_deliveries(p_member_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_member  staff_members%rowtype;
  v_r       restaurants%rowtype;
  v_since   timestamptz;
begin
  v_member := private.my_member(p_member_id);
  select * into v_r from restaurants where id = v_member.restaurant_id;
  v_since := date_trunc('day', now() at time zone v_r.timezone) at time zone v_r.timezone;
  return jsonb_build_object(
    'restaurant_name', v_r.name,
    'restaurant_address', v_r.address || ', ' || v_r.city,
    'on_shift', exists (select 1 from staff_shifts where member_id = p_member_id and ended_at is null),
    'is_courier', private.courier_today(p_member_id),
    'tracking', v_r.courier_tracking,
    'located', private.located(p_member_id),
    'returning', exists (
      select 1 from orders o
      join staff_shifts s on s.member_id = p_member_id and s.ended_at is null
      where o.courier_member = p_member_id and o.kind = 'delivery' and o.courier_returned_at is null
        and ((o.fulfillment = 'delivered' and o.delivered_at >= s.started_at)
             or (o.fulfillment = 'cancelled' and o.closed_at >= s.started_at))
    ),
    'queue', coalesce((
      select jsonb_agg(jsonb_build_object(
        'member_id', q.member_id, 'name', q.name, 'busy', q.busy, 'since', q.waiting_since, 'located', q.located
      ))
      from private.courier_queue(v_member.restaurant_id) q
    ), '[]'::jsonb),
    'waiting', (
      select count(*) from orders
      where restaurant_id = v_member.restaurant_id and kind = 'delivery' and courier_member is null
        and kitchen_at is null and fulfillment in ('accepted', 'ready')
    ),
    'courses', coalesce((
      select jsonb_agg(private.course_json(o) order by o.courier_assigned_at)
      from orders o
      where o.courier_member = p_member_id and o.fulfillment in ('accepted', 'ready', 'on_the_way')
    ), '[]'::jsonb),
    'today_count', (
      select count(*) from orders
      where courier_member = p_member_id and fulfillment = 'delivered' and delivered_at >= v_since
    ),
    'today_cash_grosze', coalesce((
      select sum((private.course_json(o) ->> 'total_grosze')::integer) from orders o
      where o.courier_member = p_member_id and o.fulfillment = 'delivered' and o.delivered_at >= v_since
        and o.payment_choice = 'cash'
    ), 0)
  );
end;
$$;
