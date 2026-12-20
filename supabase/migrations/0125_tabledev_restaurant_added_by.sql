-- „Kto dodał” w lokalach TableDev (20.12.2026, prośba użytkownika: „dodaj widoczność »Kto dodał« w lokalach”).
--
-- 1. `private.dev_restaurant_author(lokal)`: kto dodał lokal, jako jsonb {via, name, email, at}:
--    tabledev – osoba z zespołu Table ręcznie w Wyszukiwarce (`private.dev_added_restaurants`, zapis od 0123),
--    example  – dane przykładowe (lokale z plików seed),
--    owner    – lokal założony razem z kontem właściciela: `panel_create_restaurant` (strona Table, wcześniej panel)
--               zapisuje lokal i właściciela w jednej transakcji, więc oba wiersze mają ten sam `created_at`,
--    team     – reszta: lokal wpisany przez zespół Table wprost w bazie.
-- 2. `private.dev_restaurant_card` zwraca `added_by` (Wyszukiwarka, widżety, zgłoszenia ze strony, strona lokalu).
-- 3. `dev_restaurants_home`: „Dodane przez ciebie” to lokale dodane ręcznie albo zweryfikowane przez zalogowaną osobę
--    (`added_kind`: added albo verified, ostatnia z tych chwil); wcześniej tylko zweryfikowane.

create or replace function private.dev_restaurant_author(p_restaurant public.restaurants)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when a.restaurant_id is not null then jsonb_build_object(
      'via', 'tabledev', 'name', t.full_name, 'email', lower(du.email), 'at', a.added_at)
    when p_restaurant.is_example then jsonb_build_object('via', 'example', 'at', p_restaurant.created_at)
    when o.email is not null then jsonb_build_object('via', 'owner', 'email', o.email, 'at', p_restaurant.created_at)
    else jsonb_build_object('via', 'team', 'at', p_restaurant.created_at)
  end
  from (select 1) one
  left join private.dev_added_restaurants a on a.restaurant_id = p_restaurant.id
  left join private.table_devs t on t.user_id = a.dev_id
  left join auth.users du on du.id = a.dev_id
  left join lateral (
    select lower(u.email) as email
    from public.restaurant_staff s
    join auth.users u on u.id = s.user_id
    where s.restaurant_id = p_restaurant.id
      and s.role = 'owner'
      and s.created_at = p_restaurant.created_at
    order by lower(u.email)
    limit 1
  ) o on true
$$;

revoke all on function private.dev_restaurant_author(public.restaurants) from public, anon, authenticated;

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
    ),
    'added_by', private.dev_restaurant_author(p_restaurant)
  )
  from (select 1) one
  left join public.restaurant_owner_details d on d.restaurant_id = p_restaurant.id
  left join private.restaurant_verifications v on v.restaurant_id = p_restaurant.id
$$;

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
  perform private.require_dev_permission('{restaurants}');
  return jsonb_build_object(
    'recent', coalesce((
      select jsonb_agg(private.dev_restaurant_card(r) || jsonb_build_object('at', t.viewed_at) order by t.viewed_at desc)
      from (
        select * from private.table_dev_recent k where k.user_id = v_me order by k.viewed_at desc limit 10
      ) t
      join public.restaurants r on r.id = t.restaurant_id
    ), '[]'::jsonb),
    'added', coalesce((
      select jsonb_agg(
               private.dev_restaurant_card(r) || jsonb_build_object('at', x.at, 'added_kind', x.kind)
               order by x.at desc)
      from (
        select m.restaurant_id, m.at, m.kind
        from (
          select distinct on (u.restaurant_id) u.restaurant_id, u.at, u.kind
          from (
            select k.restaurant_id, k.decided_at as at, 'verified' as kind
            from private.restaurant_verifications k
            where k.dev_id = v_me and k.status = 'verified'
            union all
            select d.restaurant_id, d.added_at, 'added'
            from private.dev_added_restaurants d
            where d.dev_id = v_me
          ) u
          order by u.restaurant_id, u.at desc
        ) m
        order by m.at desc
        limit 10
      ) x
      join public.restaurants r on r.id = x.restaurant_id
    ), '[]'::jsonb),
    'added_count', (
      select count(*) from (
        select k.restaurant_id from private.restaurant_verifications k where k.dev_id = v_me and k.status = 'verified'
        union
        select d.restaurant_id from private.dev_added_restaurants d where d.dev_id = v_me
      ) c
    ),
    'restaurants', (select count(*) from public.restaurants r where not r.is_example),
    'listed', (select count(*) from public.restaurants r where r.listed and not r.is_example),
    'pro', (select count(*) from public.restaurants r where r.plan = 'pro' and not r.is_example)
  );
end;
$$;
