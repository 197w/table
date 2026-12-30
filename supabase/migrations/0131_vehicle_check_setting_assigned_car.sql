-- Auto dostawcy, 30.12.2026, prośby użytkownika:
-- 1. „Dodaj opcje w ustawieniach wyłączenia i włączenia kontroli auta dla dostawców”: restaurant_day_settings.vehicle_check
--    (domyślnie włączona). Wyłączona: telefon nie pyta o auto ani na początku, ani na końcu zmiany, a dostawcy od razu
--    dostają kursy.
-- 2. „Jeśli ktoś jeździ dziś tym autem, to jest on niewidoczny”: telefon dostaje tylko wolne auta
--    (private.vehicle_taken). Auto jest wolne znowu, gdy kierowca skończy zmianę. Działa też w starszej aplikacji.
-- 3. „Jeśli auto zostało przypisane w systemie na komputerze, automatycznie się aplikuje na telefonie i jedynie wystarczy
--    wpisać licznik”: vehicle_days.from_panel. Przy takim aucie zdjęcia są nieobowiązkowe, na początku i na końcu zmiany.

alter table public.vehicle_days add column if not exists from_panel boolean not null default false;
comment on column public.vehicle_days.from_panel is
  'Auto przypisane w panelu (Grafik, Dostawy), a nie wybrane przez dostawcę w telefonie. Wystarczy wtedy licznik.';

update public.vehicle_days d
set from_panel = true
from public.staff_members m
where m.id = d.member_id and d.day >= current_date and d.assigned_by_name is distinct from m.name;

alter table public.restaurant_day_settings add column if not exists vehicle_check boolean not null default true;
comment on column public.restaurant_day_settings.vehicle_check is
  'Kontrola auta dostawców (licznik i zdjęcia) na początku i na końcu zmiany. Tylko panel_set_vehicle_check.';

-- ── Wyłącznik kontroli auta ─────────────────────────────────────────────────────────────────────────────────────
create or replace function private.vehicle_check_required(p_restaurant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
           (select s.vehicle_check from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), true
         )
         and exists (select 1 from public.vehicles v where v.restaurant_id = p_restaurant_id and v.active)
$$;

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
    coalesce((select s.waiter_settlement from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), 'live'),
    'vehicle_check',
    coalesce((select s.vehicle_check from public.restaurant_day_settings s where s.restaurant_id = p_restaurant_id), true)
  );
end;
$$;

create or replace function public.panel_set_vehicle_check(p_restaurant_id uuid, p_enabled boolean) returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'manager');
  if p_enabled is null then
    raise exception 'Włącz albo wyłącz kontrolę auta.';
  end if;
  insert into public.restaurant_day_settings (restaurant_id, vehicle_check, updated_at)
  values (p_restaurant_id, p_enabled, now())
  on conflict (restaurant_id) do update set vehicle_check = excluded.vehicle_check, updated_at = now();
  -- Bez kontroli czekający dostawcy są od razu gotowi do kursów.
  perform private.dispatch_deliveries(p_restaurant_id);
end;
$$;
revoke all on function public.panel_set_vehicle_check(uuid, boolean) from public, anon;
grant execute on function public.panel_set_vehicle_check(uuid, boolean) to authenticated;

-- ── Auto dostawcy na dziś ───────────────────────────────────────────────────────────────────────────────────────
-- Auto na dzień trwającej zmiany (po północy dalej to samo), a bez zmiany na dziś.
create or replace function private.member_vehicle(p_member_id uuid)
returns table (vehicle_id uuid, from_panel boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select d.vehicle_id, d.from_panel
  from public.staff_members m
  join public.restaurants r on r.id = m.restaurant_id
  left join lateral (
    select (s.started_at at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date as day
    from public.staff_shifts s
    where s.member_id = m.id and s.ended_at is null and s.started_at > now() - interval '20 hours'
    order by s.started_at desc
    limit 1
  ) shift on true
  join public.vehicle_days d on d.member_id = m.id
   and (d.day = shift.day or d.day = (now() at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date)
  join public.vehicles v on v.id = d.vehicle_id and v.active
  where m.id = p_member_id
  order by (d.day = shift.day) desc nulls last
  limit 1
$$;
revoke all on function private.member_vehicle(uuid) from public, anon, authenticated;

-- Czy tym autem jeździ dziś ktoś inny: ma je przypisane na dziś i jeszcze nie jeździł albo jeździ teraz. Auto osoby,
-- która skończyła zmianę, i auto zamienione w panelu na inne jest wolne.
create or replace function private.vehicle_taken(p_vehicle_id uuid, p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
           select 1
           from public.vehicle_checks c
           join public.staff_shifts s on s.id = c.shift_id and s.ended_at is null
                                     and s.started_at > now() - interval '20 hours'
           where c.vehicle_id = p_vehicle_id and c.kind = 'start' and c.member_id <> p_member_id
             and not exists (
               select 1 from public.vehicle_checks e
               where e.shift_id = c.shift_id and e.vehicle_id = c.vehicle_id and e.kind = 'end'
                 and e.created_at >= c.created_at
             )
             and not exists (select 1 from private.member_vehicle(c.member_id) mine where mine.vehicle_id <> p_vehicle_id)
         )
         or exists (
           select 1
           from public.vehicle_days d
           join public.restaurants r on r.id = d.restaurant_id
           where d.vehicle_id = p_vehicle_id and d.member_id <> p_member_id
             and d.day = (now() at time zone coalesce(r.timezone, 'Europe/Warsaw'))::date
             and not exists (
               select 1 from public.vehicle_checks c
               where c.vehicle_id = d.vehicle_id and c.member_id = d.member_id and c.day = d.day and c.kind = 'start'
             )
         )
$$;
revoke all on function private.vehicle_taken(uuid, uuid) from public, anon, authenticated;

create or replace function public.panel_set_vehicle_day(
  p_restaurant_id uuid, p_day date, p_member_id uuid, p_vehicle_id uuid, p_editor_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (private.has_permission(p_restaurant_id, 'fleet') or private.has_permission(p_restaurant_id, 'schedule')
          or private.has_permission(p_restaurant_id, 'orders')) then
    raise exception 'Nie masz uprawnień do tej części panelu.';
  end if;
  perform private.check_inventory_member(p_restaurant_id, p_editor_id);
  perform private.assign_vehicle_day(p_restaurant_id, p_day, p_member_id, p_vehicle_id,
                                     private.note_author(p_restaurant_id, p_editor_id));
  update vehicle_days set from_panel = true
  where restaurant_id = p_restaurant_id and member_id = p_member_id and day = p_day;
end;
$$;

-- ── Telefon ─────────────────────────────────────────────────────────────────────────────────────────────────────
-- assigned: auto przypisał lokal, telefon go nie zmienia. photos_required: następna kontrola wymaga zdjęć.
create or replace function public.staff_vehicle_status(p_member_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_member   staff_members%rowtype;
  v_shift    staff_shifts%rowtype;
  v_mine     record;
  v_start    vehicle_checks%rowtype;
  v_assigned boolean;
begin
  v_member := private.my_member(p_member_id);
  select * into v_shift from staff_shifts where member_id = p_member_id and ended_at is null
  order by started_at desc limit 1;
  select mv.vehicle_id, mv.from_panel into v_mine from private.member_vehicle(p_member_id) mv;
  select * into v_start from vehicle_checks c where c.shift_id = v_shift.id and c.kind = 'start'
  order by c.created_at desc limit 1;
  v_assigned := coalesce(v_mine.from_panel, false);
  return jsonb_build_object(
    'required', private.courier_today(p_member_id) and private.vehicle_check_required(v_member.restaurant_id),
    'on_shift', v_shift.id is not null,
    'can_take', coalesce(private.vehicle_assigned(p_member_id), true),
    'vehicle_id', v_mine.vehicle_id,
    'assigned', v_assigned,
    'photos_required', case
      when v_start.id is null then not v_assigned
      else cardinality(v_start.photos) > 0 and not (v_assigned and v_mine.vehicle_id = v_start.vehicle_id)
    end,
    'start', case when v_start.id is not null then
      jsonb_build_object('vehicle_id', v_start.vehicle_id, 'odometer_km', v_start.odometer_km, 'at', v_start.created_at)
    end,
    'end', (select jsonb_build_object('vehicle_id', c.vehicle_id, 'odometer_km', c.odometer_km, 'at', c.created_at)
            from vehicle_checks c where c.shift_id = v_shift.id and c.kind = 'end'
            order by c.created_at desc limit 1),
    'vehicles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', v.id, 'name', v.name, 'plate', v.plate, 'kind', v.kind,
        'last_km', (select c.odometer_km from vehicle_checks c
                    where c.vehicle_id = v.id and c.odometer_km is not null
                    order by c.created_at desc limit 1)
      ) order by v.name)
      from vehicles v
      where v.restaurant_id = v_member.restaurant_id and v.active
        and (v.id = v_mine.vehicle_id or v.id = v_start.vehicle_id or not private.vehicle_taken(v.id, p_member_id))
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.staff_vehicle_check(
  p_member_id uuid, p_vehicle_id uuid, p_kind text, p_odometer_km integer, p_photos text[]
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member    staff_members%rowtype;
  v_vehicle   vehicles%rowtype;
  v_shift     staff_shifts%rowtype;
  v_mine      record;
  v_is_mine   boolean;
  v_no_photos boolean;
  v_tz        text;
  v_day       date;
  v_last      integer;
begin
  v_member := private.my_member(p_member_id);
  if p_kind not in ('start', 'end') then
    raise exception 'Nieznany rodzaj kontroli.';
  end if;
  select * into v_vehicle from vehicles where id = p_vehicle_id and restaurant_id = v_member.restaurant_id;
  if not found then
    raise exception 'Nie znaleziono pojazdu.';
  end if;
  select * into v_shift from staff_shifts where member_id = p_member_id and ended_at is null
  order by started_at desc limit 1;
  if not found then
    raise exception 'Kontrolę auta robi się na zmianie. Najpierw zeskanuj kod w lokalu.';
  end if;
  -- Dwie osoby naraz nie wezmą tego samego auta.
  perform pg_advisory_xact_lock(hashtext('vehicle:' || p_vehicle_id::text));
  select mv.vehicle_id, mv.from_panel into v_mine from private.member_vehicle(p_member_id) mv;
  v_is_mine := coalesce(v_mine.vehicle_id = p_vehicle_id, false);
  if p_kind = 'start' and not v_is_mine and private.vehicle_taken(p_vehicle_id, p_member_id) then
    raise exception 'Tym autem jeździ dziś ktoś inny. Wybierz inne auto.';
  end if;
  -- Auto przypisane w panelu: wystarczy licznik. Na koniec zmiany zdjęcia tylko wtedy, gdy były na początku.
  v_no_photos := (v_is_mine and v_mine.from_panel)
    or (p_kind = 'end' and exists (
          select 1 from vehicle_checks c
          where c.shift_id = v_shift.id and c.vehicle_id = p_vehicle_id and c.kind = 'start'
            and cardinality(c.photos) = 0
        ));
  if not v_no_photos and coalesce(cardinality(p_photos), 0) < 4 then
    raise exception 'Zrób cztery zdjęcia: przód, tył i oba boki.';
  end if;
  if exists (select 1 from unnest(p_photos) p where p not like v_member.restaurant_id::text || '/%') then
    raise exception 'Zdjęcia nie należą do tego lokalu.';
  end if;
  if v_vehicle.kind in ('car', 'scooter') and p_odometer_km is null then
    raise exception 'Wpisz przebieg z licznika.';
  end if;
  if p_odometer_km is not null then
    select c.odometer_km into v_last from vehicle_checks c
    where c.vehicle_id = p_vehicle_id and c.odometer_km is not null order by c.created_at desc limit 1;
    if v_last is not null and p_odometer_km < v_last then
      raise exception 'Przebieg jest mniejszy niż ostatnio wpisany (% km). Sprawdź licznik.', v_last;
    end if;
  end if;
  select coalesce(timezone, 'Europe/Warsaw') into v_tz from restaurants where id = v_member.restaurant_id;
  v_day := (now() at time zone v_tz)::date;
  insert into vehicle_checks (restaurant_id, vehicle_id, member_id, member_name, shift_id, day, kind, odometer_km, photos)
  values (v_member.restaurant_id, p_vehicle_id, p_member_id, v_member.name, v_shift.id, v_day, p_kind, p_odometer_km,
          coalesce(p_photos, '{}'));
  if p_kind = 'start' then
    -- Przypisanie z panelu zostaje przypisaniem z panelu.
    if not v_is_mine then
      perform private.assign_vehicle_day(v_member.restaurant_id, v_day, p_member_id, p_vehicle_id, v_member.name);
    end if;
    perform private.dispatch_deliveries(v_member.restaurant_id);
  end if;
end;
$$;
