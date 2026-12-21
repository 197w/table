-- 21.12.2026, prośba użytkownika: rozliczenia kelnerów (do zapłaty, otrzymano, napiwek), ustawienie „na bieżąco” albo
-- „na koniec dnia” i wybór stanowiska przy rozpoczęciu zmiany, gdy pracownik ma ich kilka.
--
-- Starsze wersje aplikacji działają dalej: `received` w płatności i nowe klucze w odpowiedziach są dodatkiem.
-- Gotówka na następny dzień (`cash_float_grosze`) znikła z panelu; funkcje i kolumny zostają dla starszych wersji.

-- 1. Kwota otrzymana od gościa ------------------------------------------------------------------

alter table public.order_payments
  add column if not exists received_grosze integer check (received_grosze >= 0);

comment on column public.order_payments.received_grosze is
  'Ile gość dał (gotówka). Null: płatność sprzed 0126 albo karta, wtedy otrzymano = kwota z napiwkiem.';

create or replace function private.order_payments_insert(
  p_order public.orders, p_due integer, p_payments jsonb, p_member_id uuid
) returns integer
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_sum      integer := 0;
  v_tips     integer := 0;
  v_p        jsonb;
  v_expected integer;
begin
  if p_payments is null or jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) = 0 then
    raise exception 'Wybierz, jak gość płaci.';
  end if;
  if jsonb_array_length(p_payments) > 30 then
    raise exception 'Najwyżej 30 płatności na jeden rachunek.';
  end if;
  for v_p in select * from jsonb_array_elements(p_payments) loop
    if coalesce(v_p->>'method', '') not in ('cash', 'card', 'other') then
      raise exception 'Wybierz formę płatności.';
    end if;
    if coalesce((v_p->>'amount')::integer, -1) < 0 or coalesce((v_p->>'tip')::integer, 0) < 0 then
      raise exception 'Kwota płatności nie może być ujemna.';
    end if;
    v_expected := (v_p->>'amount')::integer + coalesce((v_p->>'tip')::integer, 0);
    if (v_p->>'received')::integer < v_expected then
      raise exception 'Otrzymano za mało: % zł, a powinno być co najmniej % zł.',
        to_char((v_p->>'received')::integer / 100.0, 'FM999990.00'), to_char(v_expected / 100.0, 'FM999990.00');
    end if;
    v_sum := v_sum + (v_p->>'amount')::integer;
    v_tips := v_tips + coalesce((v_p->>'tip')::integer, 0);
  end loop;
  if v_sum <> p_due then
    raise exception 'Płatności dają %, a do zapłaty jest % zł.',
      to_char(v_sum / 100.0, 'FM999990.00'), to_char(p_due / 100.0, 'FM999990.00');
  end if;
  insert into public.order_payments (order_id, restaurant_id, method, amount_grosze, tip_grosze, received_grosze, member_id)
  select p_order.id, p_order.restaurant_id, p->>'method', (p->>'amount')::integer, coalesce((p->>'tip')::integer, 0),
         (p->>'received')::integer, p_member_id
  from jsonb_array_elements(p_payments) p;
  return v_tips;
end;
$$;

-- 2. Kiedy rozliczają się kelnerzy --------------------------------------------------------------

alter table public.restaurant_day_settings
  add column if not exists waiter_settlement text not null default 'live'
    check (waiter_settlement in ('live', 'day_end'));

comment on column public.restaurant_day_settings.waiter_settlement is
  'Rozliczenie kelnerów: live = na bieżąco (napiwki z kasy), day_end = na koniec dnia (suma zamkniętych rachunków).';

create or replace function public.panel_day_settings(p_restaurant_id uuid) returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $$
begin
  if not (private.has_permission(p_restaurant_id, 'day_close') or private.has_staff_role(p_restaurant_id, 'manager')) then
    raise exception 'Nie masz uprawnień do tej części panelu.';
  end if;
  return jsonb_build_object(
    'cash_float_grosze',
    coalesce((select s.cash_float_grosze from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), 0),
    'waiter_settlement',
    coalesce((select s.waiter_settlement from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), 'live')
  );
end;
$$;

create or replace function public.panel_set_waiter_settlement(p_restaurant_id uuid, p_mode text) returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'manager');
  if p_mode is null or p_mode not in ('live', 'day_end') then
    raise exception 'Wybierz rozliczenie na bieżąco albo na koniec dnia.';
  end if;
  insert into public.restaurant_day_settings (restaurant_id, waiter_settlement, updated_at)
  values (p_restaurant_id, p_mode, now())
  on conflict (restaurant_id) do update set waiter_settlement = excluded.waiter_settlement, updated_at = now();
end;
$$;

revoke all on function public.panel_set_waiter_settlement(uuid, text) from public, anon;
grant execute on function public.panel_set_waiter_settlement(uuid, text) to authenticated;

-- 3. Rozliczenia kelnerów -----------------------------------------------------------------------

-- Zamknięte rachunki w dniach lokalu od p_from do p_to, z osobą, która przyjęła płatność. Rachunki na sali i odbiory
-- opłacone w lokalu (bez karty online i opłaconych wcześniej). Dostawy rozlicza dostawca (panel_courier_settlements).
create or replace function public.panel_waiter_settlements(p_restaurant_id uuid, p_from date, p_to date) returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $$
declare
  v_start timestamptz;
  v_end   timestamptz;
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  if p_from is null or p_to is null or p_to < p_from then
    raise exception 'Wybierz poprawny okres.';
  end if;
  if p_to - p_from > 366 then
    raise exception 'Okres może mieć najwyżej rok.';
  end if;
  select r.starts into v_start from private.day_range(p_restaurant_id, p_from) r;
  select r.ends into v_end from private.day_range(p_restaurant_id, p_to) r;
  return jsonb_build_object(
    'mode', coalesce(
      (select s.waiter_settlement from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), 'live'
    ),
    'bills', coalesce((
      select jsonb_agg(b.payload order by b.closed_at desc)
      from (
        select o.closed_at, jsonb_build_object(
          'id', o.id,
          'kind', o.kind,
          'number', o.number,
          'table_label', t.label,
          'part', o.note is not distinct from 'Część rachunku',
          'closed_at', o.closed_at,
          'member_id', m.id,
          'member_name', m.name,
          'member_color', m.color,
          'payments', coalesce(p.payments, jsonb_build_array(jsonb_build_object(
            'method', case when o.payment_method in ('cash', 'card') then o.payment_method else 'other' end,
            'amount', g.gross + coalesce(o.delivery_fee_grosze, 0) - o.discount_grosze - o.deposit_grosze,
            'tip', o.tip_grosze,
            'received', null
          )))
        ) as payload
        from public.orders o
        cross join lateral (
          select coalesce(sum(i.unit_price_grosze * i.quantity), 0) as gross
          from public.order_items i where i.order_id = o.id and i.status <> 'cancelled'
        ) g
        left join lateral (
          select jsonb_agg(jsonb_build_object(
                   'method', x.method, 'amount', x.amount_grosze, 'tip', x.tip_grosze, 'received', x.received_grosze
                 ) order by x.created_at, x.id) as payments,
                 (array_agg(x.member_id) filter (where x.member_id is not null))[1] as member_id
          from public.order_payments x where x.order_id = o.id
        ) p on true
        left join public.dining_tables t on t.id = o.table_id
        left join public.staff_members m on m.id = coalesce(p.member_id, o.closed_by_member)
        where o.restaurant_id = p_restaurant_id
          and o.status = 'paid'
          and o.closed_at >= v_start and o.closed_at < v_end
          and g.gross > 0
          and (o.kind = 'dine_in'
               or (o.kind = 'pickup' and coalesce(o.payment_choice, '') not in ('card_online', 'prepaid')))
        order by o.closed_at desc
        limit 3000
      ) b
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.panel_waiter_settlements(uuid, date, date) from public, anon;
grant execute on function public.panel_waiter_settlements(uuid, date, date) to authenticated;

-- 4. Stanowisko wybrane przy rozpoczęciu zmiany -------------------------------------------------

alter table public.staff_shifts
  add column if not exists position_id uuid references public.staff_positions (id) on delete set null;

comment on column public.staff_shifts.position_id is
  'Stanowisko wybrane przy rozpoczęciu zmiany (0126). Null: pracownik ma jedno albo jeszcze nie wybrał.';

create index if not exists staff_shifts_position on public.staff_shifts (position_id) where position_id is not null;

-- Stanowisko z grafiku na dzień trwającej zmiany (bez zmiany: na dziś).
create or replace function private.planned_position(p_member_id uuid) returns uuid
language sql
stable security definer
set search_path to ''
as $$
  select s.position_id
  from public.staff_members m
  join public.restaurants r on r.id = m.restaurant_id
  join public.staff_schedule s on s.member_id = m.id
  where m.id = p_member_id
    and s.status = 'accepted'
    and s.position_id is not null
    and s.day = (coalesce(
      (select x.started_at from public.staff_shifts x
       where x.member_id = p_member_id and x.ended_at is null and x.started_at > now() - interval '20 hours'
       order by x.started_at desc limit 1),
      now()
    ) at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date
  limit 1
$$;

revoke all on function private.planned_position(uuid) from public;

-- Dostawca danego dnia: najpierw stanowisko wybrane przy rozpoczęciu zmiany, potem grafik, potem główne stanowisko.
create or replace function private.courier_today(p_member_id uuid) returns boolean
language plpgsql
stable security definer
set search_path to ''
as $$
declare
  v_position uuid;
begin
  if not private.is_courier(p_member_id) then
    return false;
  end if;
  v_position := coalesce(
    (select s.position_id from public.staff_shifts s where s.member_id = p_member_id and s.ended_at is null),
    private.planned_position(p_member_id),
    (select m.position_id from public.staff_members m where m.id = p_member_id)
  );
  return v_position is null or private.position_is_courier(v_position);
end;
$$;

create or replace function private.member_session(p_member_id uuid) returns jsonb
language sql
stable security definer
set search_path to ''
as $$
  select jsonb_build_object(
    'claimed', true,
    'member_id', m.id,
    'name', m.name,
    'position', coalesce(sp.name, p.name),
    'permissions', to_jsonb(private.member_permissions(m.id)),
    'shift_started_at', s.started_at,
    'positions', coalesce(pos.list, '[]'::jsonb),
    'choose_position', s.id is not null and s.position_id is null and coalesce(jsonb_array_length(pos.list), 0) > 1
  )
  from public.staff_members m
  left join public.staff_positions p on p.id = m.position_id
  left join public.staff_shifts s on s.member_id = m.id and s.ended_at is null
  left join public.staff_positions sp on sp.id = s.position_id
  left join lateral (
    -- Stanowisko z grafiku pierwsze, potem główne, reszta alfabetycznie.
    select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'planned', x.planned)
                     order by x.planned desc, x.main desc, x.name) as list
    from (
      select q.id, q.name,
             coalesce(q.id = private.planned_position(m.id), false) as planned,
             coalesce(q.id = m.position_id, false) as main
      from public.staff_positions q
      where q.id in (select t.id from private.member_position_ids(m.id) as t(id))
    ) x
  ) pos on true
  where m.id = p_member_id
$$;

-- Zapisuje stanowisko na trwającą zmianę. Wybiera się raz, przy jej rozpoczęciu: drugi wybór nic nie zmienia.
create or replace function private.set_shift_position(p_member_id uuid, p_position_id uuid) returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_restaurant uuid;
begin
  if p_position_id is null
     or not exists (select 1 from private.member_position_ids(p_member_id) as t(id) where t.id = p_position_id) then
    raise exception 'Ten pracownik nie ma takiego stanowiska.';
  end if;
  update public.staff_shifts set position_id = p_position_id
  where member_id = p_member_id and ended_at is null and position_id is null
  returning restaurant_id into v_restaurant;
  if v_restaurant is null then
    if not exists (select 1 from public.staff_shifts s where s.member_id = p_member_id and s.ended_at is null) then
      raise exception 'Zmiana jest już zakończona. Zacznij ją jeszcze raz.';
    end if;
    return;
  end if;
  -- Kurs przydzielony zaraz po rozpoczęciu zmiany wraca do kolejki, gdy ta osoba dziś nie rozwozi.
  if not private.courier_today(p_member_id) then
    update public.orders
    set courier_member = null, courier_assigned_at = null
    where courier_member = p_member_id and fulfillment in ('accepted', 'ready');
  end if;
  perform private.dispatch_deliveries(v_restaurant);
end;
$$;

revoke all on function private.set_shift_position(uuid, uuid) from public;

-- Panel: pracownik wszedł na zmianę kodem i wybrał stanowisko.
create or replace function public.panel_set_shift_position(p_restaurant_id uuid, p_member_id uuid, p_position_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
begin
  perform private.require_staff(p_restaurant_id);
  if not exists (
    select 1 from public.staff_members m
    where m.id = p_member_id and m.restaurant_id = p_restaurant_id and m.active
  ) then
    raise exception 'Nie znaleziono pracownika.';
  end if;
  perform private.set_shift_position(p_member_id, p_position_id);
  return private.member_session(p_member_id);
end;
$$;

revoke all on function public.panel_set_shift_position(uuid, uuid, uuid) from public, anon;
grant execute on function public.panel_set_shift_position(uuid, uuid, uuid) to authenticated;

-- Table for employees: pracownik zeskanował kod i wybrał stanowisko w telefonie.
create or replace function public.staff_set_shift_position(p_member_id uuid, p_position_id uuid) returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  if not exists (select 1 from private.my_members() m where m.id = p_member_id) then
    raise exception 'Nie ma Cię na liście pracowników tego lokalu. Poproś kierownika o dodanie.';
  end if;
  perform private.set_shift_position(p_member_id, p_position_id);
end;
$$;

revoke all on function public.staff_set_shift_position(uuid, uuid) from public, anon;
grant execute on function public.staff_set_shift_position(uuid, uuid) to authenticated;

create or replace function public.staff_scan(p_token text) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_row      panel_login_tokens%rowtype;
  v_member   staff_members%rowtype;
  v_started  timestamptz;
  v_ended    timestamptz;
  v_new      boolean := false;
  v_opened   boolean := false;
  v_other    text;
  v_session  jsonb;
begin
  if auth.uid() is null then
    raise exception 'Zaloguj się w aplikacji.';
  end if;

  select * into v_row from panel_login_tokens
  where token = regexp_replace(coalesce(p_token, ''), '^table-praca:', '')
  for update;
  if not found then
    raise exception 'To nie jest kod z panelu Table. Zeskanuj kod z ekranu „Wejdź na zmianę”.';
  end if;
  if v_row.expires_at < now() then
    raise exception 'Kod już wygasł. Zeskanuj nowy kod z panelu.';
  end if;

  select * into v_member from private.my_members() m where m.restaurant_id = v_row.restaurant_id limit 1;
  if not found then
    raise exception 'Nie ma Cię na liście pracowników tego lokalu. Poproś kierownika o dodanie.';
  end if;

  if v_member.user_id is distinct from auth.uid() then
    update staff_members set user_id = auth.uid() where id = v_member.id;
  end if;

  if v_row.purpose = 'end_shift' then
    if v_row.for_member is not null and v_row.for_member <> v_member.id then
      select name into v_other from staff_members where id = v_row.for_member;
      raise exception 'Ten kod kończy zmianę osoby: %. Zeskanować go może tylko ta osoba.', v_other;
    end if;
    update staff_shifts set ended_at = now()
    where member_id = v_member.id and ended_at is null
    returning started_at, ended_at into v_started, v_ended;
    if v_started is null then
      raise exception 'Nie masz teraz zmiany w tym lokalu.';
    end if;
    if v_row.claimed_member_id is null then
      update panel_login_tokens set claimed_member_id = v_member.id, claimed_at = now() where token = v_row.token;
    end if;
    return jsonb_build_object(
      'restaurant', (select name from restaurants where id = v_member.restaurant_id),
      'member', v_member.name,
      'member_id', v_member.id,
      'token', v_row.token,
      'ended_now', true,
      'ended_shift_started_at', v_started,
      'ended_at', v_ended
    );
  end if;

  select started_at into v_started from staff_shifts where member_id = v_member.id and ended_at is null;
  if v_started is null then
    insert into staff_shifts (restaurant_id, member_id, source)
    values (v_member.restaurant_id, v_member.id, 'scan')
    returning started_at into v_started;
    v_new := true;
  end if;

  if v_row.claimed_member_id is null then
    update panel_login_tokens set claimed_member_id = v_member.id, claimed_at = now() where token = v_row.token;
    v_opened := true;
  end if;

  v_session := private.member_session(v_member.id);
  return jsonb_build_object(
    'restaurant', (select name from restaurants where id = v_member.restaurant_id),
    'member', v_member.name,
    'member_id', v_member.id,
    'token', v_row.token,
    'shift_started_at', v_started,
    'started_now', v_new,
    'opened_panel', v_opened or v_row.claimed_member_id = v_member.id,
    'positions', v_session->'positions',
    'choose_position', v_session->'choose_position'
  );
end;
$$;

-- Na zmianie stanowisko z tej zmiany, poza nią główne. Kolumny bez zmian.
create or replace function public.staff_my_jobs()
returns table (
  member_id uuid, restaurant_id uuid, restaurant_name text, member_name text, position_name text, permissions text[],
  shift_id uuid, shift_started_at timestamptz, week_seconds bigint, schedule_period text, courier_tracking boolean,
  is_courier boolean
)
language sql
stable security definer
set search_path to 'public'
as $$
  select m.id, r.id, r.name, m.name, coalesce(sp.name, p.name), private.member_permissions(m.id),
         s.id, s.started_at,
         (select coalesce(sum(extract(epoch from coalesce(x.ended_at, now()) - x.started_at)), 0)::bigint
          from staff_shifts x
          where x.member_id = m.id and x.started_at >= date_trunc('week', now())),
         r.schedule_period,
         r.courier_tracking,
         private.courier_today(m.id)
  from private.my_members() m
  join restaurants r on r.id = m.restaurant_id
  left join staff_positions p on p.id = m.position_id
  left join staff_shifts s on s.member_id = m.id and s.ended_at is null
  left join staff_positions sp on sp.id = s.position_id
  order by r.name
$$;
