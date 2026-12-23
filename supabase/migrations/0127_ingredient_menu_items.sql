-- 22.12.2026, prośba użytkownika: „dodaj możliwość podłączenia składnika z pozycją w menu od razu przy dodawaniu
-- i edytowaniu składnika (składnik może występować w kilku pozycjach)”.
--
-- To te same receptury co w oknie dania (`menu_item_ingredients`, 0037), tylko zapisywane od strony składnika. Lista
-- zastępuje wszystkie połączenia tego składnika, a pozostałe składniki dań zostają bez zmian. Starsze wersje panelu
-- działają dalej: nic istniejącego się nie zmienia.

create or replace function public.panel_set_ingredient_menu_items(p_item_id uuid, p_lines jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item    public.inventory_items%rowtype;
  v_line    jsonb;
  v_dish    record;
  v_amount  numeric;
  v_unit    text;
  v_dishes  uuid[] := '{}';
begin
  select * into v_item from public.inventory_items where id = p_item_id and deleted_at is null;
  if not found then
    raise exception 'Nie znaleziono składnika.';
  end if;
  perform private.require_permission(v_item.restaurant_id, 'menu_edit');

  p_lines := coalesce(p_lines, '[]'::jsonb);
  if jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) > 500 then
    raise exception 'Składnik można połączyć najwyżej z 500 pozycjami w menu.';
  end if;

  for v_line in select * from jsonb_array_elements(p_lines) loop
    select i.id, i.name into v_dish
    from public.menu_items i
    join public.menu_sections s on s.id = i.section_id
    where i.id = (v_line ->> 'menu_item_id')::uuid and s.restaurant_id = v_item.restaurant_id;
    if not found then
      raise exception 'Nie znaleziono pozycji w menu. Odśwież i spróbuj ponownie.';
    end if;
    v_amount := (v_line ->> 'amount')::numeric;
    v_unit := v_line ->> 'unit';
    -- Kolumna ma trzy miejsca po przecinku: mniejsza ilość zapisałaby się jako zero.
    if v_amount is null or round(v_amount, 3) <= 0 or v_amount > 1000000 then
      raise exception 'Wpisz, ile składnika zużywa jedna porcja: „%”.', v_dish.name;
    end if;
    if private.inventory_factor(v_unit, v_item.unit) is null then
      raise exception 'Jednostka nie pasuje do składnika „%”.', v_item.name;
    end if;
    insert into public.menu_item_ingredients (menu_item_id, item_id, amount, unit)
    values (v_dish.id, p_item_id, round(v_amount, 3), v_unit)
    on conflict (menu_item_id, item_id) do update set amount = excluded.amount, unit = excluded.unit;
    if (select count(*) from public.menu_item_ingredients r where r.menu_item_id = v_dish.id) > 50 then
      raise exception 'Danie może mieć najwyżej 50 składników: „%”.', v_dish.name;
    end if;
    v_dishes := v_dishes || v_dish.id;
  end loop;

  delete from public.menu_item_ingredients
  where item_id = p_item_id and menu_item_id <> all (v_dishes);
end;
$$;

comment on function public.panel_set_ingredient_menu_items(uuid, jsonb) is
  'Pozycje w menu, które zużywają składnik: [{menu_item_id, amount, unit}] na jedną porcję. Zastępuje poprzednie.';

revoke execute on function public.panel_set_ingredient_menu_items(uuid, jsonb) from public, anon;
grant execute on function public.panel_set_ingredient_menu_items(uuid, jsonb) to authenticated;
