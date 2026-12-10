-- Kuchnia zbija po sztuce i etykieta „Dane dla dostawcy” (10.12.2026, prośby użytkownika).
--
-- 1. „Przy zbijaniu w kuchni zbijasz jedną pozycję, a nie dwie, np. ktoś zamówił dwie te same pizze, w kuchni
--    pokazuje 2×, ale zbija się jedna”: pozycja 2× to jeden wiersz `order_items` z `quantity = 2`. Kuchnia liczy
--    zbite sztuki w `kitchen_done`. Pozycja przechodzi na `ready` (do wydania) dopiero, gdy zbite są wszystkie
--    sztuki; do tego czasu reszta systemu widzi ją jak dotąd jako „na kuchni”.
-- 2. „Dodaj »Dane dla dostawcy« do konfiguracji w etykietach (ma się automatycznie drukować tylko przy dostawach)”:
--    drugi wzór etykiety lokalu (adres, telefon, płatność, kod QR z nawigacją) w `label_templates.driver`,
--    włączany `driver_enabled`. Panel drukuje go raz na każdą dostawę, razem z etykietami dań.

-- 1. Zbijanie po sztuce ---------------------------------------------------------------------------------------

alter table public.order_items
  add column kitchen_done smallint not null default 0 check (kitchen_done >= 0);

comment on column public.order_items.kitchen_done is
  'Ile sztuk pozycji kuchnia już zbiła (pozycja 2× pizza: 0, 1 albo 2). Przy status = ready wszystkie.';

-- Zbicie albo cofnięcie całych pozycji (przycisk „Gotowe” na bileciku, starsze wersje panelu): liczba zbitych
-- sztuk idzie razem ze stanem.
create or replace function public.panel_kitchen_set(p_item_ids uuid[], p_done boolean)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_restaurant  uuid;
  v_count       integer;
begin
  for v_restaurant in
    select distinct restaurant_id from order_items where id = any (p_item_ids)
  loop
    if not (
      private.has_permission(v_restaurant, 'kitchen')
      or private.has_permission(v_restaurant, 'orders')
    ) then
      raise exception 'Nie masz uprawnień do tej części panelu.';
    end if;
  end loop;

  with changed as (
    update order_items i
    set status = case when p_done then 'ready'::order_item_status else 'sent'::order_item_status end,
        ready_at = case when p_done then now() else null end,
        recalled_at = case when p_done then null else now() end,
        kitchen_done = case when p_done then i.quantity else 0 end
    from orders o
    where o.id = i.order_id
      and o.status = 'open'
      and i.id = any (p_item_ids)
      and i.status = case when p_done then 'sent'::order_item_status else 'ready'::order_item_status end
    returning 1
  )
  select count(*) into v_count from changed;
  return v_count;
end;
$$;

-- Zbicie albo cofnięcie sztuk: [{"id": pozycja, "delta": 1}] zbija jedną sztukę, -1 cofa jedną (także z pozycji
-- już gotowej: wraca na kuchnię jako cofnięta), większe liczby przywracają stan po „Cofnij”. Gdy zbite są wszystkie
-- sztuki, pozycja jest gotowa. Zwraca liczbę zmienionych pozycji.
create or replace function public.panel_kitchen_units(p_changes jsonb)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_change      jsonb;
  v_item        order_items%rowtype;
  v_delta       integer;
  v_current     integer;
  v_next        integer;
  v_count       integer := 0;
begin
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'Nieprawidłowe zmiany kuchni.';
  end if;
  if jsonb_array_length(p_changes) > 200 then
    raise exception 'Za dużo pozycji naraz.';
  end if;

  for v_change in select value from jsonb_array_elements(p_changes)
  loop
    v_delta := coalesce((v_change->>'delta')::integer, 0);
    if v_delta = 0 then
      continue;
    end if;

    select i.* into v_item
    from order_items i
    join orders o on o.id = i.order_id
    where i.id = (v_change->>'id')::uuid
      and o.status = 'open'
    for update of i;
    if not found or v_item.status not in ('sent', 'ready') then
      continue;
    end if;
    if not (
      private.has_permission(v_item.restaurant_id, 'kitchen')
      or private.has_permission(v_item.restaurant_id, 'orders')
    ) then
      raise exception 'Nie masz uprawnień do tej części panelu.';
    end if;

    v_current := case
      when v_item.status = 'ready' then v_item.quantity
      else least(v_item.kitchen_done, greatest(v_item.quantity - 1, 0))
    end;
    v_next := greatest(0, least(v_item.quantity, v_current + v_delta));
    if v_next = v_current then
      continue;
    end if;

    if v_next >= v_item.quantity then
      update order_items
      set status = 'ready', ready_at = now(), recalled_at = null, kitchen_done = quantity
      where id = v_item.id;
    elsif v_item.status = 'ready' then
      update order_items
      set status = 'sent', ready_at = null, recalled_at = now(), kitchen_done = v_next
      where id = v_item.id;
    else
      update order_items set kitchen_done = v_next where id = v_item.id;
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke execute on function public.panel_kitchen_units(jsonb) from public, anon;
grant execute on function public.panel_kitchen_units(jsonb) to authenticated;

-- 2. Dane dla dostawcy ----------------------------------------------------------------------------------------

alter table public.label_templates
  add column driver_enabled boolean not null default false,
  -- {"width_mm", "height_mm", "elements"}; null: domyślny wzór z panelu.
  add column driver jsonb check (driver is null or jsonb_typeof(driver) = 'object');

create or replace function public.panel_label_template(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_row label_templates;
begin
  if not private.has_staff_role(p_restaurant_id, 'staff') then
    raise exception 'Nie masz uprawnień do tej części panelu.';
  end if;
  select * into v_row from label_templates where restaurant_id = p_restaurant_id;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'width_mm', v_row.width_mm,
    'height_mm', v_row.height_mm,
    'per', v_row.per,
    'kinds', to_jsonb(v_row.kinds),
    'sections', to_jsonb(v_row.sections),
    'elements', v_row.elements,
    'driver_enabled', v_row.driver_enabled,
    'driver', v_row.driver,
    'updated_at', v_row.updated_at
  );
end;
$$;

-- Nowe parametry mają wartości domyślne, więc starszy panel (bez nich) dalej zapisuje etykietę dań, a dane dla
-- dostawcy zostają bez zmian. Stara wersja funkcji znika, żeby PostgREST nie miał dwóch pasujących.
drop function public.panel_save_label_template(uuid, integer, integer, text, text[], uuid[], jsonb);

create function public.panel_save_label_template(
  p_restaurant_id uuid,
  p_width_mm integer,
  p_height_mm integer,
  p_per text,
  p_kinds text[],
  p_sections uuid[],
  p_elements jsonb,
  p_driver_enabled boolean default null,
  p_driver jsonb default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_elements jsonb;
begin
  perform private.require_permission(p_restaurant_id, 'profile');
  foreach v_elements in array array[p_elements, coalesce(p_driver->'elements', '[]'::jsonb)]
  loop
    if v_elements is null or jsonb_typeof(v_elements) <> 'array' then
      raise exception 'Nieprawidłowe elementy etykiety.';
    end if;
    if jsonb_array_length(v_elements) > 60 then
      raise exception 'Najwyżej 60 elementów na etykiecie.';
    end if;
    if octet_length(v_elements::text) > 60000 then
      raise exception 'Etykieta jest za duża.';
    end if;
  end loop;
  if exists (select 1 from unnest(coalesce(p_kinds, '{}')) k where k not in ('delivery', 'pickup')) then
    raise exception 'Nieznany rodzaj zamówienia.';
  end if;
  if p_driver is not null and (
    jsonb_typeof(p_driver) <> 'object'
    or coalesce((p_driver->>'width_mm')::numeric, 0) not between 20 and 110
    or coalesce((p_driver->>'height_mm')::numeric, 0) not between 15 and 200
  ) then
    raise exception 'Nieprawidłowy rozmiar etykiety dla dostawcy.';
  end if;

  insert into label_templates (
    restaurant_id, width_mm, height_mm, per, kinds, sections, elements, driver_enabled, driver, updated_at
  )
  values (
    p_restaurant_id, p_width_mm, p_height_mm, p_per, coalesce(p_kinds, '{}'), coalesce(p_sections, '{}'),
    p_elements, coalesce(p_driver_enabled, false),
    case when p_driver is null then null else jsonb_build_object(
      'width_mm', (p_driver->>'width_mm')::integer,
      'height_mm', (p_driver->>'height_mm')::integer,
      'elements', p_driver->'elements'
    ) end,
    now()
  )
  on conflict (restaurant_id) do update
    set width_mm = excluded.width_mm,
        height_mm = excluded.height_mm,
        per = excluded.per,
        kinds = excluded.kinds,
        sections = excluded.sections,
        elements = excluded.elements,
        driver_enabled = coalesce(p_driver_enabled, label_templates.driver_enabled),
        driver = coalesce(excluded.driver, label_templates.driver),
        updated_at = now();
end;
$$;

revoke execute on function public.panel_save_label_template(uuid, integer, integer, text, text[], uuid[], jsonb, boolean, jsonb)
  from public, anon;
grant execute on function public.panel_save_label_template(uuid, integer, integer, text, text[], uuid[], jsonb, boolean, jsonb)
  to authenticated;
