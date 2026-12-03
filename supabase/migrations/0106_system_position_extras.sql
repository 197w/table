-- Stanowiska systemowe z dodatkowymi uprawnieniami lokalu, 03.12.2026, prośba użytkownika: „w Stanowiskach
-- dodanych przez system nie da się usuwać, ale da się dodawać nowe uprawnienia”.
-- Kelner, Kucharz i Dostawca są wspólne dla wszystkich lokali (restaurant_id null), więc lokal nie zmienia ich wiersza,
-- tylko dopisuje własne uprawnienia w staff_position_extras. Uprawnienia z systemu zostają (nie da się ich odebrać),
-- ALL i tak ma wszystkie. private.member_permissions dolicza dodatkowe uprawnienia lokalu pracownika, więc działają
-- wszędzie: w panelu (member_session, panel_my_permissions), w has_permission i w Table for employees (staff_my_jobs).

create table public.staff_position_extras (
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  position_id uuid not null references public.staff_positions (id) on delete cascade,
  permissions text[] not null default '{}',
  updated_at timestamptz not null default now(),
  primary key (restaurant_id, position_id)
);

alter table public.staff_position_extras enable row level security;

create policy "Obsługa widzi dodatkowe uprawnienia stanowisk"
  on public.staff_position_extras for select
  to authenticated
  using (private.has_staff_role(restaurant_id));

grant select on public.staff_position_extras to authenticated;

create or replace function private.member_permissions(p_member_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct x.perm), '{}')
  from (
    select u.perm
    from private.member_position_ids(p_member_id) as t(pid)
    cross join lateral unnest(coalesce(private.position_permissions(t.pid), '{}')) as u(perm)
    union
    select u.perm
    from public.staff_members m
    join public.staff_position_extras e on e.restaurant_id = m.restaurant_id
    cross join lateral unnest(e.permissions) as u(perm)
    where m.id = p_member_id
      and e.position_id in (select private.member_position_ids(p_member_id))
  ) as x
$$;

-- Zapis dodatkowych uprawnień stanowiska systemowego w lokalu. Zapisuje tylko znane uprawnienia, których stanowisko
-- nie ma z systemu; pusta lista usuwa wiersz.
create function public.panel_set_position_extras(p_restaurant_id uuid, p_position_id uuid, p_permissions text[])
returns text[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_base text[];
  v_key text;
  v_extras text[];
begin
  perform private.require_permission(p_restaurant_id, 'positions');

  select p.permissions, p.system_key into v_base, v_key
  from public.staff_positions p
  where p.id = p_position_id and p.restaurant_id is null;
  if v_key is null then
    raise exception 'To nie jest stanowisko dodane przez system.';
  end if;
  if v_key = 'all' then
    raise exception 'Stanowisko ALL ma zawsze wszystkie uprawnienia.';
  end if;

  select coalesce(array_agg(distinct perm order by perm), '{}') into v_extras
  from unnest(coalesce(p_permissions, '{}')) as perm
  where perm = any (private.all_permissions())
    and not perm = any (coalesce(v_base, '{}'));

  if cardinality(v_extras) = 0 then
    delete from public.staff_position_extras
    where restaurant_id = p_restaurant_id and position_id = p_position_id;
  else
    insert into public.staff_position_extras (restaurant_id, position_id, permissions)
    values (p_restaurant_id, p_position_id, v_extras)
    on conflict (restaurant_id, position_id)
    do update set permissions = excluded.permissions, updated_at = now();
  end if;
  return v_extras;
end;
$$;

revoke all on function public.panel_set_position_extras(uuid, uuid, text[]) from public, anon;
grant execute on function public.panel_set_position_extras(uuid, uuid, text[]) to authenticated;
