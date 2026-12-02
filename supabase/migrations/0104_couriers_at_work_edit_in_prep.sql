-- Dostawy, 02.12.2026, prośby użytkownika:
-- 1. „W wyborze kierowców ma być możliwość wybrania osoby, która ma stanowisko dostawcy, i tylko osoby, które są
--    aktualnie w pracy”: panel_couriers znowu tylko z kolejki (dostawca dnia na otwartej zmianie), bez dostawców
--    spoza zmiany dopisanych w 0103. Kolumna on_shift zostaje (zawsze true) dla panelu 0.51.
-- 2. „Nie możesz edytować kierowców bez kliknięcia Edytuj”: kierowcę zmienia się tylko w edycji kursu, więc
--    panel_takeaway_edit działa też na dostawie w przygotowaniu (bez limitu czasu; limit 5 minut od „Gotowe” zostaje
--    dla kursów gotowych i w drodze).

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
    from private.courier_queue(p_restaurant_id) q;
end;
$$;
revoke execute on function public.panel_couriers(uuid) from public, anon;
grant execute on function public.panel_couriers(uuid) to authenticated, service_role;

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
    raise exception 'Edytować można dostawę w przygotowaniu, gotową albo w drodze.';
  end if;
  if v_order.fulfillment = 'accepted' then
    -- W przygotowaniu: odblokowuje zmianę kierowcy i łączenie, bez limitu czasu.
    update orders set editing_since = coalesce(editing_since, now())
    where id = p_order_id
       or (v_order.course_id is not null and course_id = v_order.course_id and fulfillment = 'accepted');
    return;
  end if;
  if v_order.ready_at is null or now() - v_order.ready_at > interval '5 minutes' then
    raise exception 'Kurs można edytować tylko przez 5 minut od oznaczenia jako gotowy.';
  end if;
  update orders set fulfillment = 'accepted', picked_up_at = null, editing_since = now()
  where id = p_order_id
     or (v_order.course_id is not null and course_id = v_order.course_id and fulfillment in ('ready', 'on_the_way'));
end;
$$;
