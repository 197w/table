-- TableDev: czas pracy zespołu Table od zalogowania do wylogowania i statystyki pracowników (20.12.2026, prośby
-- użytkownika: „gdy wyłączy się aplikację, wylogowuje z konta”, „dodaj liczenie godzin od zalogowania się do
-- wylogowania”, „dodaj takie same statystyki pracowników co w Table”).
--
-- 1. `private.table_dev_sessions`: jedna sesja to jedno zalogowanie w TableDev. Zaczyna ją `dev_session_start` po
--    zalogowaniu, TableDev daje znak życia co minutę (`dev_session_ping`), a kończy ją wylogowanie albo zamknięcie
--    aplikacji (`dev_session_end`; TableDev wylogowuje przy zamknięciu, sesja nie zostaje w komputerze). Bez znaku
--    przez 3 minuty (awaria, uśpiony komputer, brak sieci) sesja liczy się do ostatniego znaku, a następny znak
--    zaczyna nową, więc uśpiony komputer nie nabija godzin.
-- 2. `private.dev_added_restaurants`: kto dodał lokal ręcznie w Wyszukiwarce (0121), do statystyk.
-- 3. `dev_team_stats(od, do)`: na osobę godziny (sesje na kilku komputerach naraz liczą się raz), logowania, dni,
--    czy jest teraz w pracy, oraz co zrobiła: weryfikacje lokali, decyzje o Pro, zdalne sterowanie, dodane lokale.
--    `dev_team_sessions(osoba, od, do)`: lista zalogowań z godzinami. Uprawnienie „Pracownicy” (własne sesje każdy).

create table private.table_dev_sessions (
  id           bigint generated always as identity primary key,
  user_id      uuid not null references auth.users (id) on delete cascade,
  started_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  ended_at     timestamptz,
  end_reason   text check (end_reason in ('logout', 'close', 'timeout')),
  check (ended_at is null or ended_at >= started_at),
  check ((ended_at is null) = (end_reason is null))
);
comment on table private.table_dev_sessions is
  'TableDev: zalogowania zespołu Table (od zalogowania do wylogowania albo zamknięcia), do godzin pracy (0123).';
create index table_dev_sessions_user on private.table_dev_sessions (user_id, started_at desc);
create index table_dev_sessions_open on private.table_dev_sessions (user_id) where ended_at is null;
alter table private.table_dev_sessions enable row level security;
revoke all on private.table_dev_sessions from public, anon, authenticated;

create table private.dev_added_restaurants (
  restaurant_id uuid primary key references public.restaurants (id) on delete cascade,
  dev_id        uuid not null,
  added_at      timestamptz not null default now()
);
comment on table private.dev_added_restaurants is 'TableDev: lokale dodane ręcznie w Wyszukiwarce i kto je dodał (0123).';
create index dev_added_restaurants_dev on private.dev_added_restaurants (dev_id, added_at desc);
alter table private.dev_added_restaurants enable row level security;
revoke all on private.dev_added_restaurants from public, anon, authenticated;

-- Po tylu minutach bez znaku życia sesja liczy się tylko do ostatniego znaku.
create or replace function private.dev_session_grace()
returns interval
language sql
immutable
as $$ select interval '3 minutes' $$;

-- Koniec sesji do liczenia: zakończona, trwająca (teraz) albo bez znaku życia (ostatni znak).
create or replace function private.dev_session_end_at(p_ended timestamptz, p_last_seen timestamptz)
returns timestamptz
language sql
stable
as $$
  select case
    when p_ended is not null then p_ended
    when p_last_seen > now() - private.dev_session_grace() then now()
    else p_last_seen
  end
$$;

create or replace function public.dev_session_start()
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_id bigint;
begin
  perform private.require_table_dev();
  -- Sesje bez znaku życia (np. po wyłączeniu prądu) kończą się na ostatnim znaku. Trwające na innym komputerze
  -- zostają: godziny liczą się wtedy raz.
  update private.table_dev_sessions
     set ended_at = last_seen_at, end_reason = 'timeout'
   where user_id = v_me and ended_at is null and last_seen_at <= now() - private.dev_session_grace();
  insert into private.table_dev_sessions (user_id) values (v_me) returning id into v_id;
  return v_id;
end;
$$;

-- Znak życia co minutę. Zwraca numer sesji: ten sam albo nowy, gdy poprzednia urwała się na dłużej niż 3 minuty.
create or replace function public.dev_session_ping(p_id bigint)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me  uuid := auth.uid();
  v_row private.table_dev_sessions;
  v_id  bigint;
begin
  perform private.require_table_dev();
  select * into v_row from private.table_dev_sessions where id = p_id and user_id = v_me for update;
  if found and v_row.ended_at is null and v_row.last_seen_at > now() - private.dev_session_grace() then
    update private.table_dev_sessions set last_seen_at = now() where id = p_id;
    return p_id;
  end if;
  if found and v_row.ended_at is null then
    update private.table_dev_sessions set ended_at = last_seen_at, end_reason = 'timeout' where id = p_id;
  end if;
  insert into private.table_dev_sessions (user_id) values (v_me) returning id into v_id;
  return v_id;
end;
$$;

-- Wylogowanie (`logout`) albo zamknięcie TableDev (`close`). Bez sprawdzania zespołu: osoba usunięta z zespołu też
-- zamyka swoją sesję.
create or replace function public.dev_session_end(p_id bigint, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Brak zalogowania.';
  end if;
  if p_reason not in ('logout', 'close') then
    raise exception 'Nieznany powód końca sesji: %', p_reason;
  end if;
  update private.table_dev_sessions
     set ended_at = private.dev_session_end_at(null, last_seen_at),
         end_reason = case when last_seen_at > now() - private.dev_session_grace() then p_reason else 'timeout' end
   where id = p_id and user_id = auth.uid() and ended_at is null;
end;
$$;

create or replace function public.dev_team_stats(p_from timestamptz, p_to timestamptz)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform private.require_dev_permission('{team}');
  if p_from is null or p_to is null or p_to <= p_from or p_to - p_from > interval '400 days' then
    raise exception 'Zły okres statystyk.';
  end if;
  return coalesce((
    with s as (
      select x.user_id, x.started_at,
             private.dev_session_end_at(x.ended_at, x.last_seen_at) as end_at,
             x.ended_at is null and x.last_seen_at > now() - private.dev_session_grace() as live
        from private.table_dev_sessions x
    ),
    cut as (
      select user_id, tstzrange(greatest(started_at, p_from), least(end_at, p_to)) as r
        from s
       where started_at < p_to and end_at > p_from
    ),
    -- Sesje na kilku komputerach naraz łączą się w jeden czas (range_agg), więc godziny liczą się raz.
    joined as (
      select c.user_id,
             range_agg(c.r) as mr,
             count(*) as sessions,
             count(distinct (lower(c.r) at time zone 'Europe/Warsaw')::date) as days
        from cut c
       group by c.user_id
    ),
    work as (
      select j.user_id, j.sessions, j.days,
             (select coalesce(sum(extract(epoch from upper(m) - lower(m))), 0)::bigint from unnest(j.mr) m) as seconds
        from joined j
    ),
    now_on as (
      select user_id, min(started_at) as since from s where live group by user_id
    ),
    seen as (
      select user_id, max(end_at) as last_at from s group by user_id
    )
    select jsonb_agg(jsonb_build_object(
             'user_id', d.user_id,
             'email', u.email,
             'full_name', d.full_name,
             'position', coalesce(p.name, (select q.name from private.dev_positions q where q.system_key is not null limit 1)),
             'me', d.user_id = auth.uid(),
             'seconds', coalesce(w.seconds, 0),
             'sessions', coalesce(w.sessions, 0),
             'days', coalesce(w.days, 0),
             'online_since', o.since,
             'last_seen_at', se.last_at,
             'verified', (select count(*) from private.restaurant_verifications v
                           where v.dev_id = d.user_id and v.status = 'verified'
                             and v.decided_at >= p_from and v.decided_at < p_to),
             'rejected', (select count(*) from private.restaurant_verifications v
                           where v.dev_id = d.user_id and v.status = 'rejected'
                             and v.decided_at >= p_from and v.decided_at < p_to),
             'pro', (select count(*) from private.pro_orders o2
                      where o2.handled_by = d.user_id and o2.status in ('active', 'rejected')
                        and o2.handled_at >= p_from and o2.handled_at < p_to),
             'remote', (select count(*) from private.dev_remote_sessions r
                         where r.user_id = d.user_id and r.started_at >= p_from and r.started_at < p_to),
             'added', (select count(*) from private.dev_added_restaurants a
                        where a.dev_id = d.user_id and a.added_at >= p_from and a.added_at < p_to)
           ) order by coalesce(w.seconds, 0) desc, coalesce(d.full_name, u.email::text))
      from private.table_devs d
      join auth.users u on u.id = d.user_id
      left join private.dev_positions p on p.id = d.position_id
      left join work w on w.user_id = d.user_id
      left join now_on o on o.user_id = d.user_id
      left join seen se on se.user_id = d.user_id
  ), '[]'::jsonb);
end;
$$;

create or replace function public.dev_team_sessions(p_user_id uuid, p_from timestamptz, p_to timestamptz)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform private.require_table_dev();
  if p_user_id is distinct from auth.uid() then
    perform private.require_dev_permission('{team}');
  end if;
  if p_from is null or p_to is null or p_to <= p_from or p_to - p_from > interval '400 days' then
    raise exception 'Zły okres.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', x.id,
             'started_at', x.started_at,
             'ended_at', private.dev_session_end_at(x.ended_at, x.last_seen_at),
             'live', x.ended_at is null and x.last_seen_at > now() - private.dev_session_grace(),
             'end_reason', coalesce(x.end_reason,
               case when x.last_seen_at > now() - private.dev_session_grace() then null else 'timeout' end)
           ) order by x.started_at desc)
      from private.table_dev_sessions x
     where x.user_id = p_user_id
       and x.started_at < p_to
       and private.dev_session_end_at(x.ended_at, x.last_seen_at) > p_from
  ), '[]'::jsonb);
end;
$$;

-- Ręczne dodanie lokalu (0121, 0122) zapisuje też, kto go dodał.
create or replace function public.dev_add_restaurant(
  p_name text,
  p_cuisine text,
  p_city text,
  p_address text,
  p_phone text,
  p_nip text,
  p_owner_email text
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_name     text := btrim(coalesce(p_name, ''));
  v_city     text := btrim(coalesce(p_city, ''));
  v_address  text := btrim(coalesce(p_address, ''));
  v_cuisine  text := coalesce(nullif(btrim(coalesce(p_cuisine, '')), ''), 'inna');
  v_phone    text := nullif(btrim(coalesce(p_phone, '')), '');
  v_nip      text := nullif(regexp_replace(coalesce(p_nip, ''), '[^0-9]', '', 'g'), '');
  v_email    text := nullif(lower(btrim(coalesce(p_owner_email, ''))), '');
  v_location geography;
  v_id       uuid;
begin
  perform private.require_dev_permission('{restaurants}');

  if v_name = '' or v_city = '' or v_address = '' then
    raise exception 'Wpisz nazwę, miasto i adres lokalu.';
  end if;
  if char_length(v_name) > 120 or char_length(v_address) > 200 or char_length(v_city) > 80 then
    raise exception 'Nazwa do 120 znaków, miasto do 80, adres do 200.';
  end if;
  if v_cuisine !~ '^[a-z_]{2,40}$' then
    raise exception 'Wybierz kuchnię z listy.';
  end if;
  if v_phone is null or length(regexp_replace(v_phone, '[^0-9]', '', 'g')) < 9 then
    raise exception 'Wpisz telefon lokalu, co najmniej 9 cyfr.';
  end if;
  if v_nip is not null and length(v_nip) <> 10 then
    raise exception 'NIP ma 10 cyfr.';
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Wpisz poprawny e-mail właściciela.';
  end if;

  select st_centroid(st_collect(r.location::geometry))::geography into v_location
  from restaurants r
  where r.listed and lower(r.city) = lower(v_city);
  v_location := coalesce(v_location, st_setsrid(st_makepoint(19.4, 52.0), 4326)::geography);

  insert into restaurants (name, cuisine, address, city, phone, location, plan, listed)
  values (v_name, v_cuisine, v_address, v_city, v_phone, v_location, 'free', false)
  returning id into v_id;

  if v_nip is not null or v_email is not null then
    insert into restaurant_owner_details (restaurant_id, nip, owner_email, updated_by)
    values (v_id, v_nip, v_email, auth.uid());
  end if;

  insert into private.dev_added_restaurants (restaurant_id, dev_id) values (v_id, auth.uid());

  return v_id;
end;
$$;

revoke all on function private.dev_session_grace() from public, anon, authenticated;
revoke all on function private.dev_session_end_at(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.dev_session_start() from public, anon;
revoke all on function public.dev_session_ping(bigint) from public, anon;
revoke all on function public.dev_session_end(bigint, text) from public, anon;
revoke all on function public.dev_team_stats(timestamptz, timestamptz) from public, anon;
revoke all on function public.dev_team_sessions(uuid, timestamptz, timestamptz) from public, anon;
revoke all on function public.dev_add_restaurant(text, text, text, text, text, text, text) from public, anon;
grant execute on function public.dev_session_start() to authenticated;
grant execute on function public.dev_session_ping(bigint) to authenticated;
grant execute on function public.dev_session_end(bigint, text) to authenticated;
grant execute on function public.dev_team_stats(timestamptz, timestamptz) to authenticated;
grant execute on function public.dev_team_sessions(uuid, timestamptz, timestamptz) to authenticated;
grant execute on function public.dev_add_restaurant(text, text, text, text, text, text, text) to authenticated;
