-- Prośby użytkownika z 23.12.2026:
--   1. „lokalizacja restauracji na mapie nie zgadza się z tą, która jest wpisana w danych lokalu”: położenie lokalu było
--      nadawane raz, przy zakładaniu (środek miasta), i nie zmieniało się z adresem. Panel szuka teraz punktu adresu
--      w państwowej bazie adresów (GUGiK) i zapisuje go tą funkcją, a kierownik może przesunąć pinezkę ręcznie.
--   2. „Faktury z Inwentaryzacja przenieś do Zamówienia pod Odbiór, zrób nowy ekran, gdzie można wpisywać dane
--      (najlepiej, jakbyś od razu to mogła połączyć z KSeF)”: więcej danych na fakturze (NIP, netto, VAT, pozycje,
--      sposób płatności, rachunek) i odbiór faktur zakupu z KSeF po NIP-ie lokalu (funkcja Edge `ksef`).

-- ---------------------------------------------------------------
-- 1. Położenie lokalu
-- ---------------------------------------------------------------

create or replace function private.poland_point(p_lat double precision, p_lng double precision)
returns extensions.geography
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_lat is null or p_lng is null then
    raise exception 'Brakuje położenia lokalu.';
  end if;
  if p_lat not between 49.0 and 55.0 or p_lng not between 14.0 and 24.2 then
    raise exception 'Położenie jest poza Polską.';
  end if;
  return extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography;
end;
$$;

-- Położenie lokalu na mapie (kategoria „Lokal” w Ustawieniach lokalu).
create or replace function public.panel_restaurant_location(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'staff');
  return (
    select jsonb_build_object(
      'lat', extensions.st_y(r.location::extensions.geometry),
      'lng', extensions.st_x(r.location::extensions.geometry)
    )
    from public.restaurants r
    where r.id = p_restaurant_id
  );
end;
$$;

create or replace function public.panel_set_restaurant_location(
  p_restaurant_id uuid,
  p_lat double precision,
  p_lng double precision
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'manager');
  update public.restaurants r set location = private.poland_point(p_lat, p_lng) where r.id = p_restaurant_id;
end;
$$;

-- TableDev: położenie lokalu dodanego przez zespół (adres znaleziony od razu przy „Dodaj lokal”).
create or replace function public.dev_set_restaurant_location(
  p_restaurant_id uuid,
  p_lat double precision,
  p_lng double precision
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_dev_permission('{restaurants}');
  update public.restaurants r set location = private.poland_point(p_lat, p_lng) where r.id = p_restaurant_id;
  if not found then
    raise exception 'Nie ma takiego lokalu.';
  end if;
end;
$$;

revoke all on function private.poland_point(double precision, double precision) from public, anon;
revoke all on function public.panel_restaurant_location(uuid) from public, anon;
revoke all on function public.panel_set_restaurant_location(uuid, double precision, double precision) from public, anon;
revoke all on function public.dev_set_restaurant_location(uuid, double precision, double precision) from public, anon;
grant execute on function public.panel_restaurant_location(uuid) to authenticated;
grant execute on function public.panel_set_restaurant_location(uuid, double precision, double precision) to authenticated;
grant execute on function public.dev_set_restaurant_location(uuid, double precision, double precision) to authenticated;

-- ---------------------------------------------------------------
-- 2. Faktury: więcej danych i faktury z KSeF
-- ---------------------------------------------------------------

alter table public.inventory_invoices
  add column if not exists source text not null default 'manual' check (source in ('manual', 'ksef')),
  add column if not exists seller_nip text check (seller_nip ~ '^[0-9]{10}$'),
  add column if not exists sold_on date,
  add column if not exists net_grosze bigint,
  add column if not exists vat_grosze bigint,
  alter column gross_grosze type bigint,
  add column if not exists currency text not null default 'PLN' check (currency ~ '^[A-Z]{3}$'),
  add column if not exists payment_method text check (payment_method in ('transfer', 'cash', 'card', 'other')),
  add column if not exists bank_account text check (char_length(bank_account) <= 40),
  -- Pozycje: [{name, unit, quantity, price, net_grosze, gross_grosze, vat, before}].
  add column if not exists items jsonb not null default '[]'::jsonb check (jsonb_typeof(items) = 'array'),
  add column if not exists ksef_number text check (char_length(ksef_number) between 1 and 80),
  -- Rodzaj faktury z KSeF (Vat, Kor, Zal, …) i numer faktury korygowanej.
  add column if not exists ksef_type text,
  add column if not exists ksef_received_at timestamptz,
  add column if not exists corrects_number text,
  -- Pozycje, termin i rachunek są w treści faktury (XML), pobieranej po metadanych.
  add column if not exists details_at timestamptz,
  add column if not exists details_tries smallint not null default 0,
  -- Faktura z KSeF schowana z listy (w KSeF zostaje).
  add column if not exists hidden_at timestamptz;

-- Nazwy i numery z KSeF bywają dłuższe, korekta ma kwotę ujemną, a termin bywa sprzed wystawienia.
alter table public.inventory_invoices
  drop constraint if exists inventory_invoices_supplier_check,
  drop constraint if exists inventory_invoices_number_check,
  drop constraint if exists inventory_invoices_gross_grosze_check,
  drop constraint if exists inventory_invoices_check,
  drop constraint if exists inventory_invoices_restaurant_id_supplier_number_key;
alter table public.inventory_invoices
  add constraint inventory_invoices_supplier_check check (char_length(btrim(supplier)) between 1 and 300),
  add constraint inventory_invoices_number_check check (char_length(btrim(number)) between 1 and 256),
  add constraint inventory_invoices_gross_grosze_check check (gross_grosze > 0 or source = 'ksef'),
  add constraint inventory_invoices_check check (due_on is null or due_on >= issued_on or source = 'ksef'),
  add constraint inventory_invoices_ksef_check check ((source = 'ksef') = (ksef_number is not null));
create unique index if not exists inventory_invoices_manual_number_idx
  on public.inventory_invoices (restaurant_id, supplier, number) where source = 'manual';
create unique index if not exists inventory_invoices_ksef_number_idx
  on public.inventory_invoices (restaurant_id, ksef_number) where ksef_number is not null;
create index if not exists inventory_invoices_details_idx
  on public.inventory_invoices (restaurant_id, issued_on desc) where source = 'ksef' and details_at is null;

-- Ten sam numer mimo innych odstępów i wielkości liter („fv 12/2026” i „FV12/2026”).
create or replace function private.invoice_number_key(p_number text)
returns text
language sql
immutable
set search_path = ''
as $$
  select upper(regexp_replace(coalesce(p_number, ''), '\s', '', 'g'))
$$;

-- Pozycje faktury tylko ze znanymi polami, bez pustych nazw.
create or replace function private.invoice_items(p_items jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return '[]'::jsonb;
  end if;
  if jsonb_array_length(p_items) > 1000 then
    raise exception 'Faktura może mieć najwyżej 1000 pozycji.';
  end if;
  return coalesce((
    select jsonb_agg(
      jsonb_strip_nulls(jsonb_build_object(
        'name', left(btrim(e.x ->> 'name'), 512),
        'unit', left(nullif(btrim(e.x ->> 'unit'), ''), 20),
        'quantity', (e.x ->> 'quantity')::numeric,
        'price', (e.x ->> 'price')::numeric,
        'net_grosze', (e.x ->> 'net_grosze')::bigint,
        'gross_grosze', (e.x ->> 'gross_grosze')::bigint,
        'vat', left(nullif(btrim(e.x ->> 'vat'), ''), 10),
        'before', case when (e.x ->> 'before')::boolean then true end
      ))
      order by e.nr
    )
    from jsonb_array_elements(p_items) with ordinality as e (x, nr)
    where nullif(btrim(coalesce(e.x ->> 'name', '')), '') is not null
  ), '[]'::jsonb);
end;
$$;

create or replace function private.inventory_invoice_json(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', i.id,
    'source', i.source,
    'doc_id', i.doc_id,
    'doc_at', d.happened_at,
    'supplier', i.supplier,
    'seller_nip', i.seller_nip,
    'number', i.number,
    'issued_on', i.issued_on,
    'sold_on', i.sold_on,
    'due_on', i.due_on,
    'net_grosze', i.net_grosze,
    'vat_grosze', i.vat_grosze,
    'gross_grosze', i.gross_grosze,
    'currency', i.currency,
    'payment_method', i.payment_method,
    'bank_account', i.bank_account,
    'items_count', jsonb_array_length(i.items),
    'note', i.note,
    'paid_on', i.paid_on,
    'ksef_number', i.ksef_number,
    'ksef_type', i.ksef_type,
    'ksef_received_at', i.ksef_received_at,
    'corrects_number', i.corrects_number,
    'details_pending', i.source = 'ksef' and i.details_at is null,
    'hidden', i.hidden_at is not null,
    'created_by', m.name,
    'created_at', i.created_at
  )
  from public.inventory_invoices i
  left join public.inventory_docs d on d.id = i.doc_id
  left join public.staff_members m on m.id = i.created_by_member
  where i.id = p_id
$$;

-- ---------------------------------------------------------------
-- 3. Połączenie z KSeF
-- ---------------------------------------------------------------

-- Token KSeF lokalu leży zaszyfrowany w Vault, a tabela nie jest dostępna dla nikogo poza funkcjami bazy.
create table if not exists private.ksef_connections (
  restaurant_id  uuid primary key references public.restaurants (id) on delete cascade,
  nip            text not null check (nip ~ '^[0-9]{10}$'),
  env            text not null default 'prod' check (env in ('prod', 'demo', 'test')),
  token_secret   uuid not null,
  connected_by   uuid references auth.users (id) on delete set null,
  connected_at   timestamptz not null default now(),
  -- Do kiedy KSeF gwarantuje komplet pobranych faktur (High Water Mark): stąd zaczyna się następne pobranie.
  synced_to      timestamptz,
  last_try_at    timestamptz,
  last_sync_at   timestamptz,
  last_error     text,
  -- KSeF odrzucił token (wygasł, unieważniony, bez uprawnienia): bez prób do ponownego połączenia.
  broken         boolean not null default false,
  busy_until     timestamptz
);
alter table private.ksef_connections enable row level security;
revoke all on private.ksef_connections from public, anon, authenticated;

create or replace function private.ksef_connection_cleanup()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from vault.secrets where id = old.token_secret;
  return old;
end;
$$;
drop trigger if exists ksef_connections_cleanup on private.ksef_connections;
create trigger ksef_connections_cleanup
  after delete on private.ksef_connections
  for each row execute function private.ksef_connection_cleanup();

-- Stan połączenia do panelu, bez tokena.
create or replace function private.ksef_status(p_restaurant_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (
      select jsonb_build_object(
        'connected', true,
        'nip', c.nip,
        'env', c.env,
        'connected_at', c.connected_at,
        'last_sync_at', c.last_sync_at,
        'last_error', c.last_error,
        'broken', c.broken,
        'pending_details', (
          select count(*) from public.inventory_invoices i
          where i.restaurant_id = p_restaurant_id and i.source = 'ksef' and i.details_at is null
        )
      )
      from private.ksef_connections c
      where c.restaurant_id = p_restaurant_id
    ),
    jsonb_build_object('connected', false)
  ) || jsonb_build_object('can_manage', private.has_staff_role(p_restaurant_id, 'manager'))
$$;

-- ---------------------------------------------------------------
-- 4. Funkcje panelu
-- ---------------------------------------------------------------

-- Faktury lokalu (najnowsze pierwsze, najwyżej 2000) i stan połączenia z KSeF.
create or replace function public.panel_invoices(p_restaurant_id uuid, p_member_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
begin
  perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_edit');
  return jsonb_build_object(
    'invoices', coalesce((
      select jsonb_agg(private.inventory_invoice_json(x.id) order by x.issued_on desc, x.created_at desc)
      from (
        select id, issued_on, created_at from inventory_invoices
        where restaurant_id = p_restaurant_id
        order by issued_on desc, created_at desc
        limit 2000
      ) x
    ), '[]'::jsonb),
    'ksef', private.ksef_status(p_restaurant_id)
  );
end;
$$;

-- Jedna faktura z pozycjami.
create or replace function public.panel_invoice(p_id uuid, p_member_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
declare
  v_restaurant uuid;
  v_items      jsonb;
begin
  select restaurant_id, items into v_restaurant, v_items from inventory_invoices where id = p_id;
  if v_restaurant is null then
    raise exception 'Nie znaleziono faktury.';
  end if;
  perform private.inventory_allowed(v_restaurant, p_member_id, 'inventory_edit');
  return private.inventory_invoice_json(p_id) || jsonb_build_object('items', v_items);
end;
$$;

-- Nowa faktura ([p_id] null) albo zmiana: zmieniają się tylko pola podane w [p_data]. Na fakturze z KSeF dane ze
-- sprzedawcy są tylko do odczytu, lokal dopisuje termin, dostawę, notatkę i zapłatę.
create or replace function public.panel_save_invoice(
  p_restaurant_id uuid,
  p_id uuid,
  p_data jsonb,
  p_member_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v  inventory_invoices%rowtype;
begin
  perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_edit');
  if p_id is not null then
    select * into v from inventory_invoices where id = p_id and restaurant_id = p_restaurant_id for update;
    if not found then
      raise exception 'Nie znaleziono faktury.';
    end if;
  else
    v.source := 'manual';
    v.currency := 'PLN';
    v.items := '[]'::jsonb;
  end if;

  if p_data ? 'due_on' then v.due_on := (p_data ->> 'due_on')::date; end if;
  if p_data ? 'paid_on' then v.paid_on := (p_data ->> 'paid_on')::date; end if;
  if p_data ? 'doc_id' then v.doc_id := (p_data ->> 'doc_id')::uuid; end if;
  if p_data ? 'note' then v.note := nullif(btrim(p_data ->> 'note'), ''); end if;
  if char_length(v.note) > 300 then
    raise exception 'Notatka może mieć najwyżej 300 znaków.';
  end if;
  if v.doc_id is not null and not exists (
    select 1 from inventory_docs where id = v.doc_id and restaurant_id = p_restaurant_id
  ) then
    raise exception 'Nie znaleziono tej dostawy.';
  end if;

  if v.source = 'manual' then
    if p_data ? 'supplier' then v.supplier := btrim(p_data ->> 'supplier'); end if;
    if p_data ? 'number' then v.number := btrim(p_data ->> 'number'); end if;
    if p_data ? 'issued_on' then v.issued_on := (p_data ->> 'issued_on')::date; end if;
    if p_data ? 'sold_on' then v.sold_on := (p_data ->> 'sold_on')::date; end if;
    if p_data ? 'seller_nip' then
      v.seller_nip := nullif(regexp_replace(coalesce(p_data ->> 'seller_nip', ''), '[^0-9]', '', 'g'), '');
    end if;
    if p_data ? 'gross_grosze' then v.gross_grosze := (p_data ->> 'gross_grosze')::bigint; end if;
    if p_data ? 'net_grosze' then v.net_grosze := (p_data ->> 'net_grosze')::bigint; end if;
    if p_data ? 'vat_grosze' then v.vat_grosze := (p_data ->> 'vat_grosze')::bigint; end if;
    if p_data ? 'payment_method' then v.payment_method := nullif(p_data ->> 'payment_method', ''); end if;
    if p_data ? 'bank_account' then
      v.bank_account := nullif(regexp_replace(coalesce(p_data ->> 'bank_account', ''), '\s', '', 'g'), '');
    end if;
    if p_data ? 'items' then v.items := private.invoice_items(p_data -> 'items'); end if;

    if nullif(v.supplier, '') is null then
      raise exception 'Wpisz dostawcę.';
    end if;
    if nullif(v.number, '') is null then
      raise exception 'Wpisz numer faktury.';
    end if;
    if char_length(v.supplier) > 300 or char_length(v.number) > 256 then
      raise exception 'Dostawca może mieć do 300 znaków, a numer faktury do 256.';
    end if;
    if v.issued_on is null then
      raise exception 'Wybierz datę wystawienia.';
    end if;
    if v.seller_nip is not null and char_length(v.seller_nip) <> 10 then
      raise exception 'NIP ma 10 cyfr.';
    end if;
    if v.gross_grosze is null or v.gross_grosze <= 0 then
      raise exception 'Wpisz kwotę brutto większą od zera.';
    end if;
    -- Starszy panel zmienia samo brutto: netto i VAT sprzed zmiany już nie pasują.
    if not (p_data ? 'net_grosze') and v.net_grosze is not null
       and v.net_grosze + coalesce(v.vat_grosze, 0) <> v.gross_grosze then
      v.net_grosze := null;
      v.vat_grosze := null;
    end if;
    if (v.net_grosze is null) <> (v.vat_grosze is null) then
      raise exception 'Wpisz netto i VAT albo samą kwotę brutto.';
    end if;
    if v.net_grosze + v.vat_grosze <> v.gross_grosze then
      raise exception 'Netto i VAT nie dają razem kwoty brutto.';
    end if;
    if v.due_on is not null and v.due_on < v.issued_on then
      raise exception 'Termin płatności nie może być przed datą wystawienia.';
    end if;
    if char_length(v.bank_account) > 40 then
      raise exception 'Numer rachunku jest za długi.';
    end if;
    -- Ta sama faktura mogła już przyjść z KSeF.
    if exists (
      select 1 from inventory_invoices i
      where i.restaurant_id = p_restaurant_id and i.source = 'ksef' and i.id is distinct from p_id
        and private.invoice_number_key(i.number) = private.invoice_number_key(v.number)
        and (i.seller_nip = v.seller_nip or lower(i.supplier) = lower(v.supplier))
    ) then
      raise exception 'Faktura % jest już na liście, przyszła z KSeF.', v.number;
    end if;
  end if;

  if p_id is null then
    insert into inventory_invoices (
      restaurant_id, source, doc_id, supplier, seller_nip, number, issued_on, sold_on, due_on, net_grosze, vat_grosze,
      gross_grosze, payment_method, bank_account, items, note, paid_on, created_by_member
    )
    values (
      p_restaurant_id, 'manual', v.doc_id, v.supplier, v.seller_nip, v.number, v.issued_on, v.sold_on, v.due_on,
      v.net_grosze, v.vat_grosze, v.gross_grosze, v.payment_method, v.bank_account, v.items, v.note, v.paid_on,
      p_member_id
    )
    returning id into v.id;
  else
    update inventory_invoices i
    set doc_id = v.doc_id, supplier = v.supplier, seller_nip = v.seller_nip, number = v.number,
        issued_on = v.issued_on, sold_on = v.sold_on, due_on = v.due_on, net_grosze = v.net_grosze,
        vat_grosze = v.vat_grosze, gross_grosze = v.gross_grosze, payment_method = v.payment_method,
        bank_account = v.bank_account, items = v.items, note = v.note, paid_on = v.paid_on, updated_at = now()
    where i.id = p_id;
  end if;
  return v.id;
exception when unique_violation then
  raise exception 'Faktura % od tego dostawcy jest już wpisana.', v.number;
end;
$$;

-- Starsze wersje panelu (do 0.65.0) zapisują faktury tą funkcją, bez nowych pól.
create or replace function public.panel_save_inventory_invoice(
  p_restaurant_id uuid,
  p_id uuid,
  p_supplier text,
  p_number text,
  p_issued_on date,
  p_due_on date,
  p_gross_grosze integer,
  p_doc_id uuid default null,
  p_note text default null,
  p_paid_on date default null,
  p_member_id uuid default null
)
returns uuid
language sql
security definer
set search_path = 'public'
as $$
  select public.panel_save_invoice(
    p_restaurant_id,
    p_id,
    jsonb_build_object(
      'supplier', p_supplier, 'number', p_number, 'issued_on', p_issued_on, 'due_on', p_due_on,
      'gross_grosze', p_gross_grosze, 'doc_id', p_doc_id, 'note', p_note, 'paid_on', p_paid_on
    ),
    p_member_id
  )
$$;

create or replace function public.panel_inventory_invoices(p_restaurant_id uuid, p_member_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = 'public'
as $$
begin
  perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_edit');
  return coalesce((
    select jsonb_agg(private.inventory_invoice_json(x.id) order by x.issued_on desc, x.created_at desc)
    from (
      select id, issued_on, created_at from inventory_invoices
      where restaurant_id = p_restaurant_id and hidden_at is null
      order by issued_on desc, created_at desc
      limit 1000
    ) x
  ), '[]'::jsonb);
end;
$$;

-- Fakturę wpisaną ręcznie usuwa, a tę z KSeF chowa z listy (w KSeF zostaje, a przy następnym pobraniu nie wraca).
create or replace function public.panel_delete_inventory_invoice(p_id uuid, p_member_id uuid default null)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_restaurant uuid;
  v_source     text;
begin
  select restaurant_id, source into v_restaurant, v_source from inventory_invoices where id = p_id;
  if v_restaurant is null then
    raise exception 'Nie znaleziono faktury.';
  end if;
  perform private.inventory_allowed(v_restaurant, p_member_id, 'inventory_edit');
  if v_source = 'ksef' then
    update inventory_invoices set hidden_at = now(), updated_at = now() where id = p_id;
  else
    delete from inventory_invoices where id = p_id;
  end if;
end;
$$;

-- Przywraca na listę schowaną fakturę z KSeF.
create or replace function public.panel_restore_invoice(p_id uuid, p_member_id uuid default null)
returns void
language plpgsql
security definer
set search_path = 'public'
as $$
declare
  v_restaurant uuid;
begin
  select restaurant_id into v_restaurant from inventory_invoices where id = p_id;
  if v_restaurant is null then
    raise exception 'Nie znaleziono faktury.';
  end if;
  perform private.inventory_allowed(v_restaurant, p_member_id, 'inventory_edit');
  update inventory_invoices set hidden_at = null, updated_at = now() where id = p_id;
end;
$$;

-- Sprawdza dla funkcji Edge, czy zalogowana osoba może połączyć lokal z KSeF ('connect': kierownik albo właściciel)
-- albo pobrać faktury ('sync': jak lista faktur).
create or replace function public.panel_ksef_check(p_restaurant_id uuid, p_action text, p_member_id uuid default null)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.inventory_allowed(p_restaurant_id, p_member_id, 'inventory_edit');
  if p_action = 'connect' then
    perform private.require_staff(p_restaurant_id, 'manager');
  elsif p_action is distinct from 'sync' then
    raise exception 'Nieznane działanie.';
  end if;
  return true;
end;
$$;

-- Rozłącza KSeF i kasuje token. Pobrane faktury zostają.
create or replace function public.panel_ksef_disconnect(p_restaurant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_staff(p_restaurant_id, 'manager');
  delete from private.ksef_connections c where c.restaurant_id = p_restaurant_id;
end;
$$;

-- ---------------------------------------------------------------
-- 5. Funkcje dla funkcji Edge `ksef` (tylko klucz serwisowy)
-- ---------------------------------------------------------------

create or replace function public.ksef_save_connection(
  p_restaurant_id uuid,
  p_user_id uuid,
  p_nip text,
  p_env text,
  p_token text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old     private.ksef_connections%rowtype;
  v_secret  uuid;
begin
  select * into v_old from private.ksef_connections c where c.restaurant_id = p_restaurant_id for update;
  if found then
    perform vault.update_secret(v_old.token_secret, p_token);
    update private.ksef_connections c
    set nip = p_nip, env = p_env, connected_by = p_user_id, connected_at = now(), broken = false, last_error = null,
        busy_until = null,
        -- Inny NIP albo środowisko: faktury od początku. Ten sam (nowy token): dalej od miejsca, w którym skończył.
        synced_to = case when c.nip = p_nip and c.env = p_env then c.synced_to end
    where c.restaurant_id = p_restaurant_id;
  else
    v_secret := vault.create_secret(p_token, null, 'Token KSeF lokalu');
    insert into private.ksef_connections (restaurant_id, nip, env, token_secret, connected_by)
    values (p_restaurant_id, p_nip, p_env, v_secret, p_user_id);
  end if;
end;
$$;

-- Zaczyna pobieranie: jedno naraz i nie częściej niż co 2 minuty (limity KSeF). Zwraca dane połączenia z tokenem
-- albo ile sekund poczekać.
create or replace function public.ksef_begin_sync(p_restaurant_id uuid, p_force boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v  private.ksef_connections%rowtype;
begin
  select * into v from private.ksef_connections c where c.restaurant_id = p_restaurant_id for update;
  if not found then
    return jsonb_build_object('state', 'none');
  end if;
  if v.busy_until > now() then
    return jsonb_build_object('state', 'wait', 'seconds', ceil(extract(epoch from v.busy_until - now())));
  end if;
  if not p_force and v.last_try_at > now() - interval '2 minutes' then
    return jsonb_build_object(
      'state', 'wait', 'seconds', ceil(extract(epoch from v.last_try_at + interval '2 minutes' - now()))
    );
  end if;
  update private.ksef_connections c
  set busy_until = now() + interval '3 minutes', last_try_at = now()
  where c.restaurant_id = p_restaurant_id;
  return jsonb_build_object(
    'state', 'ok',
    'nip', v.nip,
    'env', v.env,
    'synced_to', v.synced_to,
    'token', (select s.decrypted_secret from vault.decrypted_secrets s where s.id = v.token_secret)
  );
end;
$$;

-- Dopisuje faktury z listy KSeF. Ta sama faktura wpisana wcześniej ręcznie staje się fakturą z KSeF i zachowuje
-- zapłatę, dostawę i notatkę. Zwraca, ile faktur jest nowych.
create or replace function public.ksef_store_invoices(p_restaurant_id uuid, p_invoices jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  x       jsonb;
  v_id    uuid;
  v_new   integer := 0;
begin
  for x in select value from jsonb_array_elements(p_invoices) loop
    if exists (
      select 1 from public.inventory_invoices i
      where i.restaurant_id = p_restaurant_id and i.ksef_number = x ->> 'ksef_number'
    ) then
      continue;
    end if;
    select i.id into v_id
    from public.inventory_invoices i
    where i.restaurant_id = p_restaurant_id and i.source = 'manual'
      and private.invoice_number_key(i.number) = private.invoice_number_key(x ->> 'number')
      and (i.seller_nip = x ->> 'seller_nip'
           or (i.seller_nip is null and i.gross_grosze = (x ->> 'gross_grosze')::bigint))
    order by i.created_at
    limit 1;
    if v_id is not null then
      update public.inventory_invoices i
      set source = 'ksef', ksef_number = x ->> 'ksef_number', ksef_type = x ->> 'type',
          ksef_received_at = (x ->> 'received_at')::timestamptz, supplier = left(x ->> 'supplier', 300),
          seller_nip = x ->> 'seller_nip', number = left(x ->> 'number', 256), issued_on = (x ->> 'issued_on')::date,
          net_grosze = (x ->> 'net_grosze')::bigint, vat_grosze = (x ->> 'vat_grosze')::bigint,
          gross_grosze = (x ->> 'gross_grosze')::bigint, currency = x ->> 'currency', updated_at = now()
      where i.id = v_id;
    else
      insert into public.inventory_invoices (
        restaurant_id, source, supplier, seller_nip, number, issued_on, net_grosze, vat_grosze, gross_grosze, currency,
        ksef_number, ksef_type, ksef_received_at
      )
      values (
        p_restaurant_id, 'ksef', left(x ->> 'supplier', 300), x ->> 'seller_nip', left(x ->> 'number', 256),
        (x ->> 'issued_on')::date, (x ->> 'net_grosze')::bigint, (x ->> 'vat_grosze')::bigint,
        (x ->> 'gross_grosze')::bigint, x ->> 'currency', x ->> 'ksef_number', x ->> 'type',
        (x ->> 'received_at')::timestamptz
      )
      on conflict do nothing;
      v_new := v_new + 1;
    end if;
    v_id := null;
  end loop;
  return v_new;
end;
$$;

-- Faktury bez pobranej treści, najnowsze pierwsze.
create or replace function public.ksef_pending_details(p_restaurant_id uuid, p_limit integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'ksef_number', x.ksef_number)), '[]'::jsonb)
  from (
    select i.id, i.ksef_number
    from public.inventory_invoices i
    where i.restaurant_id = p_restaurant_id and i.source = 'ksef' and i.details_at is null
    order by i.details_tries, i.issued_on desc, i.id
    limit p_limit
  ) x
$$;

-- Treść faktury: pozycje, termin, zapłata i rachunek. [p_details] null: nie udało się pobrać (po 8 próbach koniec).
-- Tego, co lokal już wpisał (termin, zapłata), nie zmienia.
create or replace function public.ksef_store_details(p_id uuid, p_details jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_details is null then
    update public.inventory_invoices i
    set details_tries = i.details_tries + 1, details_at = case when i.details_tries >= 7 then now() end
    where i.id = p_id;
    return;
  end if;
  update public.inventory_invoices i
  set items = private.invoice_items(p_details -> 'items'),
      sold_on = coalesce((p_details ->> 'sold_on')::date, i.sold_on),
      due_on = coalesce(i.due_on, (p_details ->> 'due_on')::date),
      paid_on = coalesce(i.paid_on, (p_details ->> 'paid_on')::date),
      payment_method = coalesce(p_details ->> 'payment_method', i.payment_method),
      bank_account = coalesce(left(p_details ->> 'bank_account', 40), i.bank_account),
      corrects_number = left(p_details ->> 'corrects_number', 256),
      details_at = now(),
      updated_at = now()
  where i.id = p_id;
end;
$$;

-- Lista faktur jest kompletna do tej chwili, następne pobranie zacznie się od niej.
create or replace function public.ksef_progress(p_restaurant_id uuid, p_synced_to timestamptz)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.ksef_connections c set synced_to = p_synced_to where c.restaurant_id = p_restaurant_id
$$;

-- Koniec pobierania. [p_error] null: udane. [p_broken]: KSeF odrzucił token. [p_wait]: sekundy przerwy po limicie.
create or replace function public.ksef_end_sync(
  p_restaurant_id uuid,
  p_error text default null,
  p_broken boolean default false,
  p_wait integer default null
)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.ksef_connections c
  set last_sync_at = case when p_error is null then now() else c.last_sync_at end,
      last_error = left(p_error, 300),
      broken = p_broken,
      busy_until = case when p_wait > 0 then now() + make_interval(secs => least(p_wait, 3600)) end
  where c.restaurant_id = p_restaurant_id
$$;

create or replace function public.ksef_cron_ok(p_secret text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select s.decrypted_secret = p_secret from vault.decrypted_secrets s where s.name = 'ksef_cron_secret'), false
  )
$$;

-- ---------------------------------------------------------------
-- 6. Pobieranie w tle
-- ---------------------------------------------------------------

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'ksef_cron_secret') then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'), 'ksef_cron_secret', 'Wywołanie funkcji ksef z zadania w tle'
    );
  end if;
end;
$$;

-- Co 15 minut wybiera połączenia, które mają co robić: raz na dobę nad ranem nowe faktury (tak zaleca Ministerstwo
-- przy małej liczbie faktur), częściej tylko dokańczanie treści faktur (limit KSeF: 64 na godzinę) i ponowienie
-- po błędzie co 2 godziny.
create or replace function private.ksef_tick()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret  text;
  v_id      uuid;
  v_count   integer := 0;
begin
  for v_id in
    select c.restaurant_id
    from private.ksef_connections c
    where not c.broken
      and coalesce(c.busy_until, '-infinity') < now()
      and (
        c.last_try_at is null
        or (c.last_try_at < now() - interval '20 hours'
            and extract(hour from now() at time zone 'Europe/Warsaw') between 3 and 5)
        or (c.last_error is not null and c.last_try_at < now() - interval '2 hours')
        or (c.last_error is null and c.last_try_at < now() - interval '14 minutes' and exists (
          select 1 from public.inventory_invoices i
          where i.restaurant_id = c.restaurant_id and i.source = 'ksef' and i.details_at is null
        ))
      )
    order by c.last_try_at nulls first
    limit 20
  loop
    if v_secret is null then
      select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'ksef_cron_secret';
    end if;
    perform net.http_post(
      url := 'https://slcxxvcxheuxqajliuil.supabase.co/functions/v1/ksef',
      body := jsonb_build_object('action', 'cron', 'restaurant_id', v_id),
      headers := jsonb_build_object('Content-Type', 'application/json', 'X-Ksef-Cron', v_secret),
      timeout_milliseconds := 120000
    );
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

select cron.schedule('table_ksef', '*/15 * * * *', 'select private.ksef_tick()');

-- ---------------------------------------------------------------
-- 7. Uprawnienia
-- ---------------------------------------------------------------

revoke all on function private.invoice_number_key(text) from public, anon;
revoke all on function private.invoice_items(jsonb) from public, anon;
revoke all on function private.inventory_invoice_json(uuid) from public, anon;
revoke all on function private.ksef_connection_cleanup() from public, anon, authenticated;
revoke all on function private.ksef_status(uuid) from public, anon, authenticated;
revoke all on function private.ksef_tick() from public, anon, authenticated;

revoke all on function public.panel_invoices(uuid, uuid) from public, anon;
revoke all on function public.panel_invoice(uuid, uuid) from public, anon;
revoke all on function public.panel_save_invoice(uuid, uuid, jsonb, uuid) from public, anon;
revoke all on function public.panel_restore_invoice(uuid, uuid) from public, anon;
revoke all on function public.panel_ksef_check(uuid, text, uuid) from public, anon;
revoke all on function public.panel_ksef_disconnect(uuid) from public, anon;
grant execute on function public.panel_invoices(uuid, uuid) to authenticated;
grant execute on function public.panel_invoice(uuid, uuid) to authenticated;
grant execute on function public.panel_save_invoice(uuid, uuid, jsonb, uuid) to authenticated;
grant execute on function public.panel_restore_invoice(uuid, uuid) to authenticated;
grant execute on function public.panel_ksef_check(uuid, text, uuid) to authenticated;
grant execute on function public.panel_ksef_disconnect(uuid) to authenticated;

revoke all on function public.ksef_save_connection(uuid, uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.ksef_begin_sync(uuid, boolean) from public, anon, authenticated;
revoke all on function public.ksef_store_invoices(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.ksef_pending_details(uuid, integer) from public, anon, authenticated;
revoke all on function public.ksef_store_details(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.ksef_progress(uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.ksef_end_sync(uuid, text, boolean, integer) from public, anon, authenticated;
revoke all on function public.ksef_cron_ok(text) from public, anon, authenticated;
grant execute on function public.ksef_save_connection(uuid, uuid, text, text, text) to service_role;
grant execute on function public.ksef_begin_sync(uuid, boolean) to service_role;
grant execute on function public.ksef_store_invoices(uuid, jsonb) to service_role;
grant execute on function public.ksef_pending_details(uuid, integer) to service_role;
grant execute on function public.ksef_store_details(uuid, jsonb) to service_role;
grant execute on function public.ksef_progress(uuid, timestamptz) to service_role;
grant execute on function public.ksef_end_sync(uuid, text, boolean, integer) to service_role;
grant execute on function public.ksef_cron_ok(text) to service_role;
