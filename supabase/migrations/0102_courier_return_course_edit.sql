-- Dostawy, 02.12.2026, prośby użytkownika:
-- 1. „Kurs dostarczony nie znika z Gotowe i w drodze, zapala się na zielono; żeby zakończyć realizację, trzeba
--    zaznaczyć (tylko na komputerze), że kierowca jest już w lokalu”: orders.courier_returned_at. Dostarczone
--    i niezamknięte powrotem trzyma dostawcę zajętego (kolejka: busy) do „Kierowca w lokalu” w panelu
--    (panel_courier_returned), ale tylko z bieżącej zmiany, żeby zapomniane nie blokowało go następnego dnia.
-- 2. „Edytuj, limit 5 minut: zmiana kierowcy i dołączenie dostawy na kursie gotowym albo w drodze; zamówienie wraca
--    do W przygotowaniu i jest żółte, że edytowane”: panel_takeaway_edit (do 5 minut od ready_at), orders.editing_since,
--    „Gotowe” (panel_takeaway_ready) kończy edycję.
-- 3. „Komentarze tylko dla pracowników mają się wyświetlać automatycznie po wpisaniu numeru telefonu”:
--    panel_customer_lookup zwraca staff_notes z wcześniejszych zamówień tego numeru.

alter table public.orders
  add column courier_returned_at timestamptz,
  add column editing_since timestamptz;

comment on column public.orders.courier_returned_at is
  'Dostawa: kiedy panel zaznaczył, że kierowca wrócił do lokalu (koniec realizacji). Null przy dostarczonym: czeka.';
comment on column public.orders.editing_since is
  'Dostawa cofnięta z „Gotowe i w drodze” do edycji (panel_takeaway_edit); czyści ją „Gotowe”.';

-- Dotychczasowe dostarczone są zamknięte.
update public.orders set courier_returned_at = coalesce(delivered_at, closed_at, now())
where kind = 'delivery' and fulfillment = 'delivered';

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
                  -- Dostarczył na tej zmianie, ale jeszcze nie wrócił do lokalu (0102).
                  or (o.kind = 'delivery' and o.fulfillment = 'delivered' and o.courier_returned_at is null
                      and o.delivered_at >= s.started_at))
         ),
         coalesce(private.vehicle_ready(m.id), true)
  from public.staff_members m
  join public.staff_shifts s on s.member_id = m.id and s.ended_at is null
  where m.restaurant_id = p_restaurant_id
    and m.active
    and private.courier_today(m.id)
  order by 4, 5 desc, 3, s.started_at
$$;

-- Kierowca wrócił do lokalu: zamyka wszystkie jego dostarczone i niezamknięte dostawy, wraca do kolejki.
create function public.panel_courier_returned(p_order_id uuid, p_member_id uuid default null)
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
  if v_order.kind <> 'delivery' or v_order.fulfillment <> 'delivered' then
    raise exception 'Zamówienie nie jest jeszcze dostarczone.';
  end if;
  if v_order.courier_returned_at is not null then
    raise exception 'Kierowca już wrócił, zamówienie jest zakończone.';
  end if;
  update orders set courier_returned_at = now()
  where restaurant_id = v_order.restaurant_id and kind = 'delivery' and fulfillment = 'delivered'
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
revoke execute on function public.panel_courier_returned(uuid, uuid) from public, anon;
grant execute on function public.panel_courier_returned(uuid, uuid) to authenticated, service_role;

-- Edycja kursu: do 5 minut od „Gotowe” wraca do przygotowania (z kursem), żeby zmienić kierowcę albo dołączyć dostawę.
create function public.panel_takeaway_edit(p_order_id uuid, p_member_id uuid default null)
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
  if v_order.kind <> 'delivery' or v_order.fulfillment not in ('ready', 'on_the_way') then
    raise exception 'Edytować można kurs gotowy albo w drodze.';
  end if;
  if v_order.ready_at is null or now() - v_order.ready_at > interval '5 minutes' then
    raise exception 'Kurs można edytować tylko przez 5 minut od oznaczenia jako gotowy.';
  end if;
  update orders set fulfillment = 'accepted', picked_up_at = null, editing_since = now()
  where id = p_order_id
     or (v_order.course_id is not null and course_id = v_order.course_id and fulfillment in ('ready', 'on_the_way'));
end;
$$;
revoke execute on function public.panel_takeaway_edit(uuid, uuid) from public, anon;
grant execute on function public.panel_takeaway_edit(uuid, uuid) to authenticated, service_role;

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
  update orders set fulfillment = 'ready', ready_at = now(), editing_since = null where id = p_order_id;
end;
$$;

create or replace function public.panel_customer_lookup(p_restaurant_id uuid, p_phone text)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_key   text := private.phone_key(p_phone);
  v_last  orders%rowtype;
begin
  perform private.require_permission(p_restaurant_id, 'orders');
  if v_key is null or char_length(v_key) < 9 then
    return jsonb_build_object('orders', 0, 'spent_grosze', 0);
  end if;
  select * into v_last from orders
  where restaurant_id = p_restaurant_id and kind <> 'dine_in' and fulfillment <> 'draft'
    and private.phone_key(customer_phone) = v_key
  order by opened_at desc
  limit 1;
  return (
    select jsonb_build_object(
      'orders', count(*),
      'spent_grosze', coalesce(sum(
        o.delivery_fee_grosze - o.discount_grosze + coalesce((
          select sum(i.unit_price_grosze * i.quantity) from order_items i
          where i.order_id = o.id and i.status <> 'cancelled'
        ), 0)
      ), 0),
      'last_at', max(o.closed_at),
      'name', case when v_last.customer_company is null or v_last.customer_name <> v_last.customer_company
                   then v_last.customer_name end,
      'company', v_last.customer_company,
      'nip', v_last.customer_nip,
      'street', v_last.address_street,
      'house', v_last.address_house,
      'city', v_last.address_city,
      'address', v_last.delivery_address,
      -- Komentarze tylko dla pracowników z wcześniejszych zamówień (różne, najnowsze pierwsze, do 10; 0102).
      'staff_notes', coalesce((
        select jsonb_agg(n.note order by n.last desc)
        from (
          select btrim(x.staff_note) as note, max(x.opened_at) as last
          from orders x
          where x.restaurant_id = p_restaurant_id and x.kind <> 'dine_in' and x.fulfillment <> 'draft'
            and private.phone_key(x.customer_phone) = v_key and nullif(btrim(x.staff_note), '') is not null
          group by btrim(x.staff_note)
          order by max(x.opened_at) desc
          limit 10
        ) n
      ), '[]'::jsonb)
    )
    from orders o
    where o.restaurant_id = p_restaurant_id and o.kind <> 'dine_in' and o.status = 'paid'
      and private.phone_key(o.customer_phone) = v_key
  );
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
    -- Dostarczył na tej zmianie i jeszcze nie zaznaczono w lokalu, że wrócił (0102): nowy kurs dopiero po powrocie.
    'returning', exists (
      select 1 from orders o
      join staff_shifts s on s.member_id = p_member_id and s.ended_at is null
      where o.courier_member = p_member_id and o.kind = 'delivery' and o.fulfillment = 'delivered'
        and o.courier_returned_at is null and o.delivered_at >= s.started_at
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
