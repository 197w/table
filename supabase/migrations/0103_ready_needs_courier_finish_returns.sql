-- Dostawy, 02.12.2026, prośby użytkownika:
-- 1. „Bez kierowcy nie można dać Gotowe”: panel_takeaway_ready przy dostawie wymaga przypisanego dostawcy.
-- 2. „Jeśli zamkniesz zamówienie w Niezamknięte zamówienia przy dostawach, kierowca automatycznie jest w lokalu”:
--    panel_takeaway_finish zamyka dostawę razem z powrotem kierowcy (courier_returned_at, także jego innych
--    dostarczonych dostaw) i oddaje go kolejce.
-- 3. „Przy edytowaniu pole do wybrania kierowcy jest puste, tak samo jak w połączeniach dostawy”: lista miała
--    tylko dostawców na zmianie. panel_couriers zwraca teraz wszystkich dostawców dnia (private.courier_today)
--    z on_shift; przypisać dalej można tylko osobę na zmianie i z autem (panel_takeaway_assign, 0101).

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
    raise exception 'Zamówienie nie jest w przygotowaniu.';
  end if;
  if v_order.kind = 'delivery' and v_order.courier_member is null then
    raise exception 'Najpierw wybierz kierowcę. Bez kierowcy dostawa nie może być gotowa.';
  end if;
  update orders set fulfillment = 'ready', ready_at = now(), editing_since = null where id = p_order_id;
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
      -- Dostawa zamknięta tutaj: kierowca jest już w lokalu (0103).
      courier_returned_at = case when kind = 'delivery' then now() else courier_returned_at end
  where id = p_order_id;

  if v_order.kind = 'delivery' and v_order.courier_member is not null then
    -- Jego inne dostarczone dostawy też są zakończone, a on wraca do kolejki.
    update orders set courier_returned_at = now()
    where courier_member = v_order.courier_member and kind = 'delivery' and fulfillment = 'delivered'
      and courier_returned_at is null;
    update staff_members set courier_ready_at = now() where id = v_order.courier_member;
  end if;
  perform private.dispatch_deliveries(v_order.restaurant_id);
end;
$$;

drop function public.panel_couriers(uuid);
create function public.panel_couriers(p_restaurant_id uuid)
returns table(member_id uuid, name text, waiting_since timestamptz, busy boolean, has_vehicle boolean, on_shift boolean)
language plpgsql
stable
security definer
set search_path = 'public'
as $$
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  return query
    select q.member_id, q.name, q.waiting_since, q.busy, q.located, true
    from private.courier_queue(p_restaurant_id) q
    union all
    select m.id, m.name, null::timestamptz, false, coalesce(private.vehicle_ready(m.id), true), false
    from staff_members m
    where m.restaurant_id = p_restaurant_id and m.active and private.courier_today(m.id)
      and not exists (select 1 from staff_shifts s where s.member_id = m.id and s.ended_at is null);
end;
$$;
revoke execute on function public.panel_couriers(uuid) from public, anon;
grant execute on function public.panel_couriers(uuid) to authenticated, service_role;
