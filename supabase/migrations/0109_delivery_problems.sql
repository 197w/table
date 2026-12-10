-- Problem z dostawą (10.12.2026, prośba użytkownika: „dodaj w aplikacji mobilnej dla pracowników przycisk Problem
-- pod statusem dowozu (przycisk pojawia się w momencie gdy kierowca wyjechał) - powody typu: Brak kontaktu
-- z klientem itd.”).
--
-- Dostawca w drodze zgłasza w Table for employees, co się dzieje (powód z listy, przy „Inny problem” opis).
-- Panel pokazuje zgłoszenie na karcie dostawy w Dostawach, z dźwiękiem, i obsługa zaznacza „Rozwiązane”.
-- Dostawca może sam odwołać zgłoszenie („Problem rozwiązany”). Dostarczenie albo anulowanie zamówienia zamyka
-- otwarte zgłoszenia. Historia zgłoszeń zostaje w `delivery_problems`; `orders.problem_at` to chwila ostatniego
-- otwartego zgłoszenia (zmiana zamówienia budzi kanały na żywo panelu i telefonu).

create table public.delivery_problems (
  id                  uuid primary key default gen_random_uuid(),
  order_id            uuid not null references public.orders (id) on delete cascade,
  restaurant_id       uuid not null references public.restaurants (id) on delete cascade,
  member_id           uuid references public.staff_members (id) on delete set null,
  reason              text not null check (reason in (
                        'no_contact', 'address', 'no_entry', 'refused', 'payment', 'damaged', 'vehicle', 'delay', 'other'
                      )),
  note                text check (note is null or char_length(note) between 1 and 300),
  created_at          timestamptz not null default now(),
  resolved_at         timestamptz,
  resolved_by_member  uuid references public.staff_members (id) on delete set null,
  -- Kto zamknął: obsługa w panelu, dostawca w telefonie albo samo (dostarczone, anulowane).
  resolved_how        text check (resolved_how in ('panel', 'courier', 'closed'))
);

create index delivery_problems_order_idx on public.delivery_problems (order_id, created_at desc);
create index delivery_problems_open_idx on public.delivery_problems (restaurant_id) where resolved_at is null;
create index delivery_problems_member_idx on public.delivery_problems (member_id);
create index delivery_problems_resolver_idx on public.delivery_problems (resolved_by_member);

alter table public.delivery_problems enable row level security;

-- Czyta obsługa lokalu (karta dostawy w panelu). Zapis tylko funkcjami niżej.
create policy "Obsługa lokalu czyta problemy z dostawą"
  on public.delivery_problems for select to authenticated
  using ((select private.has_staff_role(restaurant_id, 'staff')));

alter table public.orders add column problem_at timestamptz;

-- Dostarczone, odrzucone albo anulowane zamówienie nie ma już otwartego problemu.
create or replace function private.orders_close_problems()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.problem_at is not null and new.fulfillment in ('delivered', 'rejected', 'cancelled') then
    new.problem_at := null;
    update public.delivery_problems
    set resolved_at = now(), resolved_how = 'closed'
    where order_id = new.id and resolved_at is null;
  end if;
  return new;
end;
$$;

create trigger orders_close_problems
  before update of fulfillment on public.orders
  for each row execute function private.orders_close_problems();

-- Dostawca w drodze zgłasza problem z dostawą.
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
  if p_reason is null or p_reason not in (
    'no_contact', 'address', 'no_entry', 'refused', 'payment', 'damaged', 'vehicle', 'delay', 'other'
  ) then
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

-- Dostawca odwołuje swoje zgłoszenie (np. klient w końcu odebrał telefon).
create or replace function public.staff_delivery_problem_clear(p_order_id uuid, p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member  staff_members%rowtype;
begin
  v_member := private.my_member(p_member_id);
  if not exists (select 1 from orders where id = p_order_id and courier_member = p_member_id) then
    raise exception 'To nie jest Twój kurs.';
  end if;
  update delivery_problems
  set resolved_at = now(), resolved_by_member = v_member.id, resolved_how = 'courier'
  where order_id = p_order_id and resolved_at is null;
  update orders set problem_at = null where id = p_order_id;
end;
$$;

-- Obsługa w panelu zaznacza, że problem jest rozwiązany.
create or replace function public.panel_delivery_problem_resolve(p_order_id uuid, p_member_id uuid default null)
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
  update delivery_problems
  set resolved_at = now(), resolved_by_member = p_member_id, resolved_how = 'panel'
  where order_id = p_order_id and resolved_at is null;
  update orders set problem_at = null where id = p_order_id;
end;
$$;

revoke all on function public.staff_delivery_problem(uuid, uuid, text, text) from public, anon;
revoke all on function public.staff_delivery_problem_clear(uuid, uuid) from public, anon;
revoke all on function public.panel_delivery_problem_resolve(uuid, uuid) from public, anon;
grant execute on function public.staff_delivery_problem(uuid, uuid, text, text) to authenticated;
grant execute on function public.staff_delivery_problem_clear(uuid, uuid) to authenticated;
grant execute on function public.panel_delivery_problem_resolve(uuid, uuid) to authenticated;
revoke all on function private.orders_close_problems() from public, anon, authenticated;

-- Kurs w telefonie dostawcy: doszedł otwarty problem (ostatni) i dane do niego.
create or replace function private.course_json(p_order public.orders)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_order.id,
    'number', p_order.number,
    'course_id', p_order.course_id,
    'fulfillment', p_order.fulfillment,
    'customer_name', p_order.customer_name,
    'customer_company', p_order.customer_company,
    'customer_phone', p_order.customer_phone,
    'delivery_address', p_order.delivery_address,
    'delivery_note', p_order.delivery_note,
    'address_note', p_order.address_note,
    'staff_note', p_order.staff_note,
    'payment_choice', p_order.payment_choice,
    'payment_status', p_order.payment_status,
    'payment_test', p_order.payment_test,
    'promised_at', p_order.promised_at,
    'accepted_at', p_order.accepted_at,
    'ready_at', p_order.ready_at,
    'picked_up_at', p_order.picked_up_at,
    'problem', (
      select jsonb_build_object('reason', d.reason, 'note', d.note, 'created_at', d.created_at)
      from public.delivery_problems d
      where d.order_id = p_order.id and d.resolved_at is null
      order by d.created_at desc
      limit 1
    ),
    'total_grosze', p_order.delivery_fee_grosze + coalesce((
      select sum(i.unit_price_grosze * i.quantity) from public.order_items i
      where i.order_id = p_order.id and i.status <> 'cancelled'
    ), 0),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', i.name, 'variant', i.variant, 'quantity', i.quantity, 'note', i.note, 'changes', i.changes,
        'addons', (select coalesce(jsonb_agg(a ->> 'name'), '[]'::jsonb) from jsonb_array_elements(i.addons) a)
      ) order by i.created_at)
      from public.order_items i where i.order_id = p_order.id and i.status <> 'cancelled'
    ), '[]'::jsonb)
  )
$$;
