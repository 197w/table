-- Zmiana składnika przy nabijaniu: „Normalnie”, „Podwójnie”, „Potrójnie” zamiast „Bez” i „Więcej”
-- (02.12.2026, prośba użytkownika: „Bez i Więcej przy zamawianiu zastąp Normalnie, Podwójnie, Potrójnie”).
-- „Normalnie” to brak zmiany. Nowe rodzaje w order_items.changes: 'double' i 'triple'. Stare 'without' i 'extra'
-- zostają ważne: są w dawnych zamówieniach i może je jeszcze wysłać starsza wersja aplikacji na telefonie.
-- Zużycie w inwentaryzacji: bez 0, więcej i podwójnie 2, potrójnie 3 porcje składnika z receptury.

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
    if coalesce(v_c ->> 'kind', '') not in ('double', 'triple', 'without', 'extra') then
      raise exception 'Składnik może być podwójnie albo potrójnie.';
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

create or replace function private.order_item_inventory()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.status = old.status and new.quantity = old.quantity then
    return new;
  end if;

  if new.status in ('sent', 'ready', 'served') then
    if tg_op = 'INSERT' or old.status in ('new', 'cancelled') or old.quantity <> new.quantity then
      delete from public.inventory_movements where order_item_id = new.id;
      insert into public.inventory_movements (restaurant_id, item_id, amount, kind, order_item_id)
      select new.restaurant_id, r.item_id, -(new.quantity * r.amount * private.inventory_factor(r.unit, i.unit) * m.factor),
             'sale', new.id
      from public.menu_item_ingredients r
      join public.inventory_items i on i.id = r.item_id and i.deleted_at is null
      cross join lateral (
        select coalesce((
          select case c ->> 'kind'
                   when 'without' then 0
                   when 'triple' then 3
                   when 'double' then 2
                   when 'extra' then 2
                 end
          from jsonb_array_elements(coalesce(new.changes, '[]'::jsonb)) c
          where c ->> 'item_id' = r.item_id::text and c ->> 'kind' in ('without', 'extra', 'double', 'triple')
          limit 1
        ), 1) as factor
      ) m
      where r.menu_item_id = new.menu_item_id
        and m.factor > 0
        and private.inventory_factor(r.unit, i.unit) is not null;
    end if;
  else
    delete from public.inventory_movements where order_item_id = new.id;
  end if;
  return new;
end;
$$;
