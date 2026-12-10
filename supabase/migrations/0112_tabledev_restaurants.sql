-- Table · migracja 0112 (10.12.2026)
-- TableDev: wyszukiwarka lokali i zgłoszenia ze strony Table (prośba użytkownika: „pierwsza zakładka (na niej się
-- otwiera) to wyszukiwarka restauracji, pod wyszukiwarką widżety: Ostatnio wyszukiwane i Dodane przez ciebie, pod
-- zakładką Zgłoszenia, które są wysyłane ze strony internetowej”).
--
-- 1. Zgłoszenia ze strony to lokale do weryfikacji (`panel_create_restaurant` wołane ze strony: `first_listed_at` puste)
--    i zamówienia planu Pro (`private.pro_orders`, 0105). Zespół weryfikuje lokal (`dev_verify_restaurant`:
--    `first_listed_at` = teraz i opcjonalnie położenie z wpisanych współrzędnych; widoczność w aplikacji włącza potem
--    sam lokal, gdy doda banner, 0096 i 0099) albo go odrzuca (`dev_reject_restaurant`). Zamówienie Pro włącza po
--    wpłacie (`dev_activate_pro`: plan Pro) albo odrzuca (`dev_reject_pro`).
-- 2. „Dodane przez ciebie”: lokale zweryfikowane przez zalogowanego członka zespołu (`private.restaurant_verifications`).
-- 3. „Ostatnio wyszukiwane”: lokale otwarte z wyszukiwarki (`private.table_dev_recent`, 20 na osobę).
-- Położenia nie bierzemy z Mapbox: tymczasowych wyników geokodowania nie wolno zapisywać w bazie.

create table private.restaurant_verifications (
  restaurant_id  uuid primary key references public.restaurants (id) on delete cascade,
  status         text not null check (status in ('verified', 'rejected')),
  dev_id         uuid references auth.users (id) on delete set null,
  note           text check (char_length(note) <= 2000),
  decided_at     timestamptz not null default now()
);

comment on table private.restaurant_verifications is
  'Decyzje zespołu Table (TableDev) o lokalach zgłoszonych ze strony: zweryfikowany albo odrzucony, kto i kiedy.';

create index restaurant_verifications_dev on private.restaurant_verifications (dev_id, decided_at desc);
alter table private.restaurant_verifications enable row level security;
revoke all on private.restaurant_verifications from public, anon, authenticated;

create table private.table_dev_recent (
  user_id        uuid not null references auth.users (id) on delete cascade,
  restaurant_id  uuid not null references public.restaurants (id) on delete cascade,
  viewed_at      timestamptz not null default now(),
  primary key (user_id, restaurant_id)
);

comment on table private.table_dev_recent is 'Lokale ostatnio otwarte z wyszukiwarki TableDev (na osobę z zespołu).';

create index table_dev_recent_user on private.table_dev_recent (user_id, viewed_at desc);
create index table_dev_recent_restaurant on private.table_dev_recent (restaurant_id);
alter table private.table_dev_recent enable row level security;
revoke all on private.table_dev_recent from public, anon, authenticated;

-- Kto z zespołu obsłużył zamówienie Pro i z jaką notatką.
alter table private.pro_orders
  add column handled_by uuid references auth.users (id) on delete set null,
  add column note text check (char_length(note) <= 2000);

create index pro_orders_handled_by on private.pro_orders (handled_by);

-- ---------------------------------------------------------------
-- Karta lokalu (wiersz wyszukiwarki, widżetów i zgłoszeń)
-- ---------------------------------------------------------------

create or replace function private.dev_user_email(p_user uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select lower(u.email) from auth.users u where u.id = p_user
$$;

create or replace function private.dev_restaurant_card(p_restaurant public.restaurants)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_restaurant.id,
    'name', p_restaurant.name,
    'city', p_restaurant.city,
    'address', p_restaurant.address,
    'cuisine', p_restaurant.cuisine,
    'phone', p_restaurant.phone,
    'plan', p_restaurant.plan,
    'listed', p_restaurant.listed,
    'verified', p_restaurant.first_listed_at is not null,
    'first_listed_at', p_restaurant.first_listed_at,
    'has_cover', nullif(btrim(coalesce(p_restaurant.cover_url, '')), '') is not null,
    'is_example', p_restaurant.is_example,
    'created_at', p_restaurant.created_at,
    'nip', d.nip,
    'owner_email', coalesce(
      nullif(btrim(d.owner_email), ''),
      (select lower(u.email)
       from public.restaurant_staff s
       join auth.users u on u.id = s.user_id
       where s.restaurant_id = p_restaurant.id and s.role = 'owner'
       order by s.created_at
       limit 1)
    ),
    'verification', v.status,
    'pro_pending', exists (
      select 1 from private.pro_orders po where po.restaurant_id = p_restaurant.id and po.status = 'pending'
    )
  )
  from (select 1) one
  left join public.restaurant_owner_details d on d.restaurant_id = p_restaurant.id
  left join private.restaurant_verifications v on v.restaurant_id = p_restaurant.id
$$;

revoke all on function private.dev_user_email(uuid) from public, anon, authenticated;
revoke all on function private.dev_restaurant_card(public.restaurants) from public, anon, authenticated;

-- ---------------------------------------------------------------
-- Wyszukiwarka i widżety
-- ---------------------------------------------------------------

-- Lokale po nazwie, mieście, adresie, firmie, e-mailu właściciela albo konta, NIP-ie, telefonie albo początku id.
-- Bez polskich znaków („pierogarnia lodz”). Najpierw nazwy od wpisanego tekstu, potem zawierające go, potem reszta.
create or replace function public.dev_search_restaurants(p_query text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_q       text := lower(extensions.unaccent('extensions.unaccent', btrim(coalesce(p_query, ''))));
  v_like    text;
  v_digits  text := regexp_replace(coalesce(p_query, ''), '[^0-9]', '', 'g');
begin
  perform private.require_table_dev();
  if v_q = '' then
    return '[]'::jsonb;
  end if;
  v_like := '%' || replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return coalesce((
    select jsonb_agg(c.card order by c.rank, c.name)
    from (
      select private.dev_restaurant_card(r) as card,
             r.name,
             case
               when lower(extensions.unaccent('extensions.unaccent', r.name)) like substr(v_like, 2) then 0
               when lower(extensions.unaccent('extensions.unaccent', r.name)) like v_like then 1
               else 2
             end as rank
      from public.restaurants r
      left join public.restaurant_owner_details d on d.restaurant_id = r.id
      where lower(extensions.unaccent('extensions.unaccent', concat_ws(' ', r.name, r.city, r.address, r.cuisine,
                                                d.owner_name, d.owner_email, d.company_name, d.company_address)))
              like v_like
         or (length(v_digits) >= 3 and (
               coalesce(d.nip, '') like '%' || v_digits || '%'
               or regexp_replace(coalesce(r.phone, ''), '[^0-9]', '', 'g') like '%' || v_digits || '%'
               or regexp_replace(coalesce(d.owner_phone, ''), '[^0-9]', '', 'g') like '%' || v_digits || '%'))
         or (length(v_q) >= 4 and r.id::text like v_q || '%')
         or exists (
               select 1
               from public.restaurant_staff s
               join auth.users u on u.id = s.user_id
               where s.restaurant_id = r.id and lower(u.email) like v_like)
      order by rank, r.name
      limit 50
    ) c
  ), '[]'::jsonb);
end;
$$;

-- Lokal otwarty z wyszukiwarki trafia na początek „Ostatnio wyszukiwane” (20 ostatnich na osobę).
create or replace function public.dev_remember_restaurant(p_restaurant_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  if not exists (select 1 from public.restaurants r where r.id = p_restaurant_id) then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  insert into private.table_dev_recent (user_id, restaurant_id, viewed_at)
  values ((select auth.uid()), p_restaurant_id, now())
  on conflict (user_id, restaurant_id) do update set viewed_at = excluded.viewed_at;
  delete from private.table_dev_recent t
  where t.user_id = (select auth.uid())
    and t.restaurant_id not in (
      select k.restaurant_id from private.table_dev_recent k
      where k.user_id = (select auth.uid())
      order by k.viewed_at desc
      limit 20
    );
end;
$$;

-- Widżety pod wyszukiwarką: ostatnio otwarte lokale i lokale zweryfikowane przez zalogowaną osobę.
create or replace function public.dev_restaurants_home()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me  uuid := (select auth.uid());
begin
  perform private.require_table_dev();
  return jsonb_build_object(
    'recent', coalesce((
      select jsonb_agg(private.dev_restaurant_card(r) || jsonb_build_object('at', t.viewed_at) order by t.viewed_at desc)
      from (
        select * from private.table_dev_recent k where k.user_id = v_me order by k.viewed_at desc limit 10
      ) t
      join public.restaurants r on r.id = t.restaurant_id
    ), '[]'::jsonb),
    'added', coalesce((
      select jsonb_agg(private.dev_restaurant_card(r) || jsonb_build_object('at', v.decided_at) order by v.decided_at desc)
      from (
        select * from private.restaurant_verifications k
        where k.dev_id = v_me and k.status = 'verified'
        order by k.decided_at desc
        limit 10
      ) v
      join public.restaurants r on r.id = v.restaurant_id
    ), '[]'::jsonb),
    'added_count', (
      select count(*) from private.restaurant_verifications k where k.dev_id = v_me and k.status = 'verified'
    ),
    'restaurants', (select count(*) from public.restaurants r where not r.is_example),
    'listed', (select count(*) from public.restaurants r where r.listed and not r.is_example),
    'pro', (select count(*) from public.restaurants r where r.plan = 'pro' and not r.is_example)
  );
end;
$$;

-- Cały lokal dla zespołu: karta, dane właściciela, konta, położenie, liczby z ostatnich 30 dni,
-- weryfikacja i zamówienia Pro.
create or replace function public.dev_restaurant(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_r  public.restaurants%rowtype;
begin
  perform private.require_table_dev();
  select * into v_r from public.restaurants r where r.id = p_restaurant_id;
  if not found then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  return private.dev_restaurant_card(v_r) || jsonb_build_object(
    'description', v_r.description,
    'price_level', v_r.price_level,
    'timezone', v_r.timezone,
    'lat', extensions.st_y(v_r.location::extensions.geometry),
    'lng', extensions.st_x(v_r.location::extensions.geometry),
    'delivery_enabled', v_r.delivery_enabled,
    'pickup_enabled', v_r.pickup_enabled,
    'removed_extensions', to_jsonb(v_r.removed_extensions),
    'owner', (
      select jsonb_build_object(
        'name', d.owner_name, 'phone', d.owner_phone, 'email', d.owner_email, 'company', d.company_name,
        'nip', d.nip, 'company_address', d.company_address, 'updated_at', d.updated_at
      )
      from public.restaurant_owner_details d
      where d.restaurant_id = v_r.id
    ),
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object('email', lower(u.email), 'role', s.role, 'since', s.created_at)
                       order by s.role, s.created_at)
      from public.restaurant_staff s
      join auth.users u on u.id = s.user_id
      where s.restaurant_id = v_r.id
    ), '[]'::jsonb),
    'counts', jsonb_build_object(
      'staff', (select count(*) from public.staff_members m where m.restaurant_id = v_r.id and m.dismissed_at is null),
      'menu_items', (
        select count(*) from public.menu_items i join public.menu_sections s on s.id = i.section_id
        where s.restaurant_id = v_r.id
      ),
      'orders_30d', (
        select count(*) from public.orders o where o.restaurant_id = v_r.id and o.opened_at > now() - interval '30 days'
      ),
      'reservations_30d', (
        select count(*) from public.reservations x
        where x.restaurant_id = v_r.id and x.created_at > now() - interval '30 days'
      ),
      'last_order_at', (select max(o.opened_at) from public.orders o where o.restaurant_id = v_r.id)
    ),
    'verification_info', (
      select jsonb_build_object(
        'status', v.status, 'by', private.dev_user_email(v.dev_id), 'at', v.decided_at, 'note', v.note
      )
      from private.restaurant_verifications v
      where v.restaurant_id = v_r.id
    ),
    'pro_orders', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', po.id, 'status', po.status, 'created_at', po.created_at, 'handled_at', po.handled_at,
        'handled_by', private.dev_user_email(po.handled_by), 'company', po.invoice_company,
        'price_net_grosze', po.price_net_grosze, 'note', po.note
      ) order by po.created_at desc)
      from private.pro_orders po
      where po.restaurant_id = v_r.id
    ), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------
-- Zgłoszenia ze strony Table
-- ---------------------------------------------------------------

-- Lokale zgłoszone do weryfikacji (bez `first_listed_at` albo z decyzją zespołu) i zamówienia Pro, najnowsze pierwsze.
create or replace function public.dev_site_requests()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return coalesce((
    select jsonb_agg(x.item order by x.created_at desc)
    from (
      select r.created_at,
             jsonb_build_object(
               'id', r.id,
               'kind', 'restaurant',
               'status', case
                           when r.first_listed_at is not null then 'verified'
                           when v.status = 'rejected' then 'rejected'
                           else 'pending'
                         end,
               'created_at', r.created_at,
               'handled_at', case when r.first_listed_at is not null then coalesce(v.decided_at, r.first_listed_at)
                                  else v.decided_at end,
               'handled_by', private.dev_user_email(v.dev_id),
               'note', v.note,
               'restaurant', private.dev_restaurant_card(r)
             ) as item
      from public.restaurants r
      left join private.restaurant_verifications v on v.restaurant_id = r.id
      where r.first_listed_at is null or v.restaurant_id is not null
      union all
      select po.created_at,
             jsonb_build_object(
               'id', po.id,
               'kind', 'pro',
               'status', po.status,
               'created_at', po.created_at,
               'handled_at', po.handled_at,
               'handled_by', private.dev_user_email(po.handled_by),
               'note', po.note,
               'ordered_by', private.dev_user_email(po.ordered_by),
               'invoice_company', po.invoice_company,
               'invoice_address', po.invoice_address,
               'invoice_nip', po.invoice_nip,
               'invoice_email', po.invoice_email,
               'price_net_grosze', po.price_net_grosze,
               'billing_period', po.billing_period,
               'restaurant', private.dev_restaurant_card(r)
             )
      from private.pro_orders po
      join public.restaurants r on r.id = po.restaurant_id
    ) x
  ), '[]'::jsonb);
end;
$$;

-- Liczby do kropek w pasku TableDev: nowe zgłoszenia błędów i zgłoszenia ze strony czekające na decyzję.
create or replace function public.dev_badges()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return jsonb_build_object(
    'reports_new', (select count(*) from public.bug_reports b where b.status = 'new'),
    'restaurants_pending', (
      select count(*) from public.restaurants r
      where r.first_listed_at is null
        and not exists (
          select 1 from private.restaurant_verifications v where v.restaurant_id = r.id and v.status = 'rejected'
        )
    ),
    'pro_pending', (select count(*) from private.pro_orders po where po.status = 'pending')
  );
end;
$$;

-- Weryfikacja lokalu ze strony. Lokal nie staje się od razu widoczny: widoczność włącza w panelu („Ustawienia lokalu”
-- → „Lokal”), gdy ma banner. Położenie: oba współrzędne albo żadna (zostaje przybliżone z rejestracji).
create or replace function public.dev_verify_restaurant(
  p_restaurant_id uuid,
  p_lat double precision default null,
  p_lng double precision default null,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_first  timestamptz;
begin
  perform private.require_table_dev();
  select r.first_listed_at into v_first from public.restaurants r where r.id = p_restaurant_id for update;
  if not found then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  if v_first is not null then
    raise exception 'Ten lokal jest już zweryfikowany.';
  end if;
  if (p_lat is null) <> (p_lng is null) then
    raise exception 'Wpisz obie współrzędne położenia albo żadną.';
  end if;
  if p_lat is not null and (p_lat not between 49.0 and 55.0 or p_lng not between 14.0 and 24.2) then
    raise exception 'Położenie jest poza Polską. Sprawdź kolejność: najpierw szerokość (np. 53.13), potem długość (np. 23.16).';
  end if;

  update public.restaurants r
  set first_listed_at = now(),
      location = case
                   when p_lat is null then r.location
                   else extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography
                 end
  where r.id = p_restaurant_id;

  insert into private.restaurant_verifications (restaurant_id, status, dev_id, note, decided_at)
  values (p_restaurant_id, 'verified', (select auth.uid()), nullif(btrim(coalesce(p_note, '')), ''), now())
  on conflict (restaurant_id) do update
    set status = 'verified', dev_id = excluded.dev_id, note = excluded.note, decided_at = excluded.decided_at;
end;
$$;

-- Odrzucenie zgłoszonego lokalu: zostaje w panelu, ale goście go nie zobaczą. Odrzucony można później zweryfikować.
create or replace function public.dev_reject_restaurant(p_restaurant_id uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_first  timestamptz;
begin
  perform private.require_table_dev();
  select r.first_listed_at into v_first from public.restaurants r where r.id = p_restaurant_id;
  if not found then
    raise exception 'Nie ma takiego lokalu.';
  end if;
  if v_first is not null then
    raise exception 'Ten lokal jest już zweryfikowany.';
  end if;
  insert into private.restaurant_verifications (restaurant_id, status, dev_id, note, decided_at)
  values (p_restaurant_id, 'rejected', (select auth.uid()), nullif(btrim(coalesce(p_note, '')), ''), now())
  on conflict (restaurant_id) do update
    set status = 'rejected', dev_id = excluded.dev_id, note = excluded.note, decided_at = excluded.decided_at;
end;
$$;

-- Zamówienie Pro po wpłacie: lokal dostaje plan Pro, zamówienie jest aktywne.
create or replace function public.dev_activate_pro(p_order_id uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order  private.pro_orders%rowtype;
begin
  perform private.require_table_dev();
  select * into v_order from private.pro_orders po where po.id = p_order_id for update;
  if not found then
    raise exception 'Nie ma takiego zamówienia.';
  end if;
  if v_order.status <> 'pending' then
    raise exception 'To zamówienie nie czeka już na decyzję.';
  end if;
  update public.restaurants r set plan = 'pro' where r.id = v_order.restaurant_id;
  update private.pro_orders po
  set status = 'active', handled_at = now(), handled_by = (select auth.uid()),
      note = nullif(btrim(coalesce(p_note, '')), '')
  where po.id = p_order_id;
end;
$$;

create or replace function public.dev_reject_pro(p_order_id uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  update private.pro_orders po
  set status = 'rejected', handled_at = now(), handled_by = (select auth.uid()),
      note = nullif(btrim(coalesce(p_note, '')), '')
  where po.id = p_order_id and po.status = 'pending';
  if not found then
    raise exception 'To zamówienie nie czeka już na decyzję.';
  end if;
end;
$$;

revoke all on function public.dev_search_restaurants(text) from public, anon;
revoke all on function public.dev_remember_restaurant(uuid) from public, anon;
revoke all on function public.dev_restaurants_home() from public, anon;
revoke all on function public.dev_restaurant(uuid) from public, anon;
revoke all on function public.dev_site_requests() from public, anon;
revoke all on function public.dev_badges() from public, anon;
revoke all on function public.dev_verify_restaurant(uuid, double precision, double precision, text) from public, anon;
revoke all on function public.dev_reject_restaurant(uuid, text) from public, anon;
revoke all on function public.dev_activate_pro(uuid, text) from public, anon;
revoke all on function public.dev_reject_pro(uuid, text) from public, anon;
grant execute on function public.dev_search_restaurants(text) to authenticated;
grant execute on function public.dev_remember_restaurant(uuid) to authenticated;
grant execute on function public.dev_restaurants_home() to authenticated;
grant execute on function public.dev_restaurant(uuid) to authenticated;
grant execute on function public.dev_site_requests() to authenticated;
grant execute on function public.dev_badges() to authenticated;
grant execute on function public.dev_verify_restaurant(uuid, double precision, double precision, text) to authenticated;
grant execute on function public.dev_reject_restaurant(uuid, text) to authenticated;
grant execute on function public.dev_activate_pro(uuid, text) to authenticated;
grant execute on function public.dev_reject_pro(uuid, text) to authenticated;
