-- Podsumowanie dnia według wzorów użytkownika (14.12.2026) i eksport „Podsumowanie dnia + Inwentaryzacja”.
--
-- Wzory (liczy je panel, `envelopeCash` w models.dart):
--   netto (fiskalny)      = raport dobowy − podatek
--   płatności gotówką     = raport dobowy − terminale − płatności online − przelewy i inne
--   gotówka do koperty    = płatności gotówką − korekta sprzedaży − zasilenie petty cash − kaucja
--   razem / różnica       = suma platform dostaw / płatności online − razem
--
-- Baza: nowa korekta sprzedaży w raporcie dnia, liczba rachunków z rabatem i jedna funkcja z danymi do eksportu.
-- Kolumna `fiscal_net_grosze` trzyma podatek z raportu dobowego: tak lokal wpisuje „Netto z raportu” od początku
-- (raport dobowy minus ta kwota to „Netto (fiskalny)”). Nazwa kolumny zostaje dla starszych wersji panelu.

alter table public.day_reports add column if not exists sales_correction_grosze integer
  check (sales_correction_grosze is null or sales_correction_grosze >= 0);
comment on column public.day_reports.sales_correction_grosze is
  'Korekta sprzedaży (odejmuje się od gotówki do koperty).';
comment on column public.day_reports.fiscal_net_grosze is
  'Podatek z raportu dobowego (pole „Netto z raportu” w panelu). Netto fiskalne = fiscal_grosze − ta kwota.';

create function pg_temp.rep(p_src text, p_old text, p_new text)
returns text
language plpgsql
as $f$
begin
  if position(p_old in p_src) = 0 then
    raise exception 'Nie znaleziono w funkcji: %', left(p_old, 160);
  end if;
  return replace(p_src, p_old, p_new);
end;
$f$;

-- Dane dnia bez sprawdzania uprawnień, wspólne dla Podsumowania dnia i eksportu.
do $$
declare
  v text := pg_get_functiondef('public.panel_day_summary(uuid, date)'::regprocedure);
begin
  v := pg_temp.rep(v, 'FUNCTION public.panel_day_summary(', 'FUNCTION private.day_summary(');
  v := pg_temp.rep(v, '  perform private.require_permission(p_restaurant_id, ''day_close'');
', '');
  v := pg_temp.rep(v,
    '''discounts'', coalesce((select sum(discount_grosze) from paid), 0),',
    '''discounts'', coalesce((select sum(discount_grosze) from paid), 0),
      ''discounts_count'', (select count(*) from paid where discount_grosze > 0),');
  v := pg_temp.rep(v,
    '''online_grosze'', r.online_grosze,',
    '''online_grosze'', r.online_grosze, ''sales_correction_grosze'', r.sales_correction_grosze,');
  execute v;
end;
$$;
revoke all on function private.day_summary(uuid, date) from public, anon, authenticated;

create or replace function public.panel_day_summary(p_restaurant_id uuid, p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  perform private.require_permission(p_restaurant_id, 'day_close');
  return private.day_summary(p_restaurant_id, p_day);
end;
$$;

-- Zapis raportu dnia: korekta sprzedaży w p_extra. Starszy panel jej nie wysyła i wtedy zostaje zapisana.
do $$
declare
  v text := pg_get_functiondef(
    'public.panel_save_day_report(uuid, date, integer, jsonb, integer, text, uuid, jsonb, integer, jsonb)'::regprocedure
  );
begin
  v := pg_temp.rep(v, '  v_counts    jsonb;
begin', '  v_counts    jsonb;
  v_correction integer;
begin');
  v := pg_temp.rep(v, '    if jsonb_typeof(p_extra->''cash_counts'') = ''object'' then',
    '    if jsonb_typeof(p_extra->''sales_correction_grosze'') = ''number'' then
      v_correction := greatest(0, least((p_extra->''sales_correction_grosze'')::numeric, 100000000))::integer;
    end if;
    if jsonb_typeof(p_extra->''cash_counts'') = ''object'' then');
  v := pg_temp.rep(v, 'platforms, online_grosze, cash_counts, updated_at, updated_by_member, updated_by_name)',
    'platforms, online_grosze, cash_counts, sales_correction_grosze, updated_at, updated_by_member,
                           updated_by_name)');
  v := pg_temp.rep(v, '''[]''::jsonb), v_online, v_counts, now(), p_member_id,',
    '''[]''::jsonb), v_online, v_counts, v_correction, now(), p_member_id,');
  v := pg_temp.rep(v,
    '        updated_at = now(), updated_by_member = excluded.updated_by_member,',
    '        sales_correction_grosze = case
          when coalesce(p_extra ? ''sales_correction_grosze'', false) then excluded.sales_correction_grosze
          else day_reports.sales_correction_grosze
        end,
        updated_at = now(), updated_by_member = excluded.updated_by_member,');
  execute v;
end;
$$;

-- Inwentaryzacje z różnicami bez sprawdzania uprawnień, też tylko z wybranego czasu (koniec spisu).
do $$
declare
  v text := pg_get_functiondef('public.panel_inventory_counts(uuid, integer, uuid)'::regprocedure);
begin
  v := pg_temp.rep(v,
    'FUNCTION public.panel_inventory_counts(p_restaurant_id uuid, p_limit integer DEFAULT 20, p_member_id uuid DEFAULT NULL::uuid)',
    'FUNCTION private.inventory_counts_json(p_restaurant_id uuid, p_limit integer, p_from timestamptz, p_to timestamptz)');
  v := pg_temp.rep(v, '  begin
    perform private.inventory_allowed(p_restaurant_id, p_member_id, ''inventory_count'');
  exception when others then
    perform private.inventory_allowed(p_restaurant_id, p_member_id, ''inventory_edit'');
  end;
', '');
  v := pg_temp.rep(v, '      where c.restaurant_id = p_restaurant_id
      order by c.started_at desc',
    '      where c.restaurant_id = p_restaurant_id
        and (p_from is null or c.finished_at >= p_from)
        and (p_to is null or c.finished_at < p_to)
      order by c.started_at desc');
  execute v;
end;
$$;
revoke all on function private.inventory_counts_json(uuid, integer, timestamptz, timestamptz)
  from public, anon, authenticated;

create or replace function public.panel_inventory_counts(p_restaurant_id uuid, p_limit integer default 20,
  p_member_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  begin
    perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_count');
  exception when others then
    perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_edit');
  end;
  return private.inventory_counts_json(p_restaurant_id, p_limit, null, null);
end;
$$;

-- Eksport jednego dnia: podsumowanie dnia i zakończone inwentaryzacje z okolic tego dnia (tydzień wstecz i do końca
-- następnego dnia, bo lokal liczy składniki też po zakończeniu dnia albo po północy). Którą wziąć, wybiera panel.
create or replace function public.panel_export_day(p_restaurant_id uuid, p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_tz text;
begin
  perform private.require_permission(p_restaurant_id, 'export');
  select coalesce(timezone, 'Europe/Warsaw') into v_tz from restaurants where id = p_restaurant_id;
  return jsonb_build_object(
    'summary', private.day_summary(p_restaurant_id, p_day),
    'counts', private.inventory_counts_json(p_restaurant_id, 20,
      (p_day - 7)::timestamp at time zone v_tz, (p_day + 2)::timestamp at time zone v_tz)
  );
end;
$$;
revoke all on function public.panel_export_day(uuid, date) from public, anon;
grant execute on function public.panel_export_day(uuid, date) to authenticated;
