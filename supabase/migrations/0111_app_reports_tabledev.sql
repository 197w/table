-- Zgłoszenia błędów i problemów z aplikacji oraz zaplecze TableDev (10.12.2026, prośba użytkownika: „stwórz
-- środowisko raportowania błędów i problemów w aplikacji na Windows i Mac (taki jest już w aplikacjach mobilnych),
-- ale gdzieś muszą lądować te błędy, czyli TableDev, którego jeszcze nie ma, ale przygotuj; dodaj też możliwość,
-- żebym mógł tam jakoś podpiąć OpenBot”).
--
-- Wszystko ląduje w `bug_reports` (tam już trafiają zgłoszenia z aplikacji Table): zgłoszenia ludzi (`kind = user`)
-- i błędy złapane przez aplikację (`kind = error`, ten sam odcisk z tej samej wersji liczy się jako powtórzenie).
-- Panel na Windows i macOS wysyła je funkcją `report_app_issue` z wersją, systemem, lokalem, pracownikiem,
-- dziennikiem zdarzeń i zrzutem ekranu (prywatny zasobnik `app-reports`).
-- TableDev (narzędzie zespołu Table, `apps/dev`) czyta je funkcjami `dev_*`, tylko konta z `private.table_devs`.
-- Boty (np. OpenBot) podpina się na dwa sposoby: webhook (TableDev wysyła każde nowe zgłoszenie na adres bota,
-- przez pg_net) i API (funkcja Edge `tabledev-api` z tokenem `tdv_…`: lista, szczegóły, zmiana stanu, notatka).

create extension if not exists pg_net with schema extensions;

-- ---------------------------------------------------------------
-- Zgłoszenia
-- ---------------------------------------------------------------

alter table public.bug_reports
  add column app                text not null default 'guest' check (app in ('guest', 'staff', 'panel', 'dev')),
  add column kind               text not null default 'user' check (kind in ('user', 'error')),
  add column restaurant_id      uuid references public.restaurants (id) on delete set null,
  add column member_id          uuid references public.staff_members (id) on delete set null,
  add column os                 text check (char_length(os) <= 200),
  add column details            jsonb not null default '{}'::jsonb check (octet_length(details::text) <= 65536),
  add column fingerprint        text check (char_length(fingerprint) <= 64),
  add column screenshot_path    text check (char_length(screenshot_path) <= 300),
  add column occurrences        integer not null default 1 check (occurrences >= 1),
  add column last_seen_at       timestamptz not null default now(),
  add column status             text not null default 'new'
                                  check (status in ('new', 'in_progress', 'resolved', 'ignored')),
  add column status_changed_at  timestamptz,
  add column dev_note           text check (char_length(dev_note) <= 8000);

-- Błąd złapany przez aplikację może mieć krótki opis („Null check operator…” bywa dłuższy, ale nie musi).
alter table public.bug_reports drop constraint bug_reports_message_check;
alter table public.bug_reports add constraint bug_reports_message_check
  check (char_length(btrim(message)) between (case when kind = 'error' then 1 else 10 end) and 4000);

create index bug_reports_status_idx on public.bug_reports (status, last_seen_at desc);
create index bug_reports_fingerprint_idx on public.bug_reports (app, fingerprint) where fingerprint is not null;
create index bug_reports_restaurant_idx on public.bug_reports (restaurant_id);
create index bug_reports_member_idx on public.bug_reports (member_id);

-- Wprost (aplikacja Table zapisuje tak od 0010) tylko zwykłe zgłoszenie gościa, bez pól zespołu.
drop policy "Każdy może zgłosić błąd" on public.bug_reports;
create policy "Każdy może zgłosić błąd"
  on public.bug_reports for insert to anon, authenticated
  with check (
    (user_id is null or user_id = (select auth.uid()))
    and app = 'guest' and kind = 'user' and restaurant_id is null and member_id is null
    and screenshot_path is null and status = 'new' and occurrences = 1 and dev_note is null
  );

-- Zespół Table (konta, które otwierają TableDev). Dopisuje użytkownik w SQL:
--   insert into private.table_devs (user_id) select id from auth.users where email = '…';
create table private.table_devs (
  user_id   uuid primary key references auth.users (id) on delete cascade,
  added_at  timestamptz not null default now()
);

create or replace function private.is_table_dev()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from private.table_devs where user_id = (select auth.uid()))
$$;

revoke all on function private.is_table_dev() from public, anon;
grant execute on function private.is_table_dev() to authenticated;

-- Zgłoszenie z aplikacji (panel, Table for employees, w przyszłości Table). Zwraca numer zgłoszenia.
create or replace function public.report_app_issue(
  p_app             text,
  p_kind            text,
  p_message         text,
  p_app_version     text default null,
  p_platform        text default null,
  p_os              text default null,
  p_restaurant_id   uuid default null,
  p_member_id       uuid default null,
  p_details         jsonb default '{}'::jsonb,
  p_fingerprint     text default null,
  p_screenshot_path text default null
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid         uuid := auth.uid();
  v_message     text := btrim(coalesce(p_message, ''));
  v_details     jsonb := coalesce(p_details, '{}'::jsonb);
  v_fingerprint text := left(nullif(btrim(coalesce(p_fingerprint, '')), ''), 64);
  v_version     text := left(nullif(btrim(coalesce(p_app_version, '')), ''), 40);
  v_restaurant  uuid;
  v_member      uuid;
  v_shot        text;
  v_recent      integer;
  v_id          bigint;
begin
  if p_app is null or p_app not in ('guest', 'staff', 'panel', 'dev') then
    raise exception 'Nieznana aplikacja.';
  end if;
  if p_kind is null or p_kind not in ('user', 'error') then
    raise exception 'Nieznany rodzaj zgłoszenia.';
  end if;
  if p_kind = 'user' and char_length(v_message) < 10 then
    raise exception 'Opisz problem w co najmniej 10 znakach.';
  end if;
  if v_message = '' then
    v_message := 'Błąd bez opisu';
  end if;
  v_message := left(v_message, 4000);
  if jsonb_typeof(v_details) is distinct from 'object' then
    v_details := '{}'::jsonb;
  end if;
  if octet_length(v_details::text) > 60000 then
    v_details := jsonb_build_object(
      'truncated', true,
      'stack', left(v_details ->> 'stack', 20000),
      'route', v_details -> 'route'
    );
  end if;

  -- Najwyżej 30 zgłoszeń na godzinę z jednego konta i 300 na godzinę bez konta (ekran logowania).
  select count(*) into v_recent from bug_reports
  where created_at > now() - interval '1 hour'
    and (case when v_uid is null then user_id is null else user_id = v_uid end);
  if v_recent >= (case when v_uid is null then 300 else 30 end) then
    raise exception 'Za dużo zgłoszeń naraz. Spróbuj za kilka minut.';
  end if;

  -- Lokal i pracownik tylko wtedy, gdy konto naprawdę do nich należy.
  if v_uid is not null and p_restaurant_id is not null and private.has_staff_role(p_restaurant_id) then
    v_restaurant := p_restaurant_id;
    if p_member_id is not null
       and exists (select 1 from staff_members where id = p_member_id and restaurant_id = p_restaurant_id) then
      v_member := p_member_id;
    end if;
  end if;
  if v_uid is not null and v_member is null and p_member_id is not null then
    select m.restaurant_id, m.id into v_restaurant, v_member from private.my_members() m where m.id = p_member_id;
  end if;

  -- Zrzut ekranu tylko z własnego folderu konta w zasobniku `app-reports`.
  if v_uid is not null and p_screenshot_path is not null
     and split_part(p_screenshot_path, '/', 1) = v_uid::text
     and p_screenshot_path ~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]{1,120}\.(png|jpg)$' then
    v_shot := p_screenshot_path;
  end if;

  -- Ten sam błąd z tej samej wersji, jeszcze niezamknięty: powtórzenie zamiast nowego zgłoszenia.
  if p_kind = 'error' and v_fingerprint is not null then
    update bug_reports
    set occurrences = occurrences + 1, last_seen_at = now()
    where id = (
      select b.id from bug_reports b
      where b.app = p_app and b.kind = 'error' and b.fingerprint = v_fingerprint
        and b.app_version is not distinct from v_version
        and b.status in ('new', 'in_progress') and b.last_seen_at > now() - interval '7 days'
      order by b.last_seen_at desc
      limit 1
    )
    returning id into v_id;
    if v_id is not null then
      return v_id;
    end if;
  end if;

  insert into bug_reports (
    user_id, message, app_version, platform, app, kind, restaurant_id, member_id, os, details, fingerprint,
    screenshot_path
  )
  values (
    v_uid, v_message, v_version, left(p_platform, 40), p_app, p_kind, v_restaurant, v_member, left(p_os, 200),
    v_details, v_fingerprint, v_shot
  )
  returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.report_app_issue(text, text, text, text, text, text, uuid, uuid, jsonb, text, text) from public;
grant execute on function public.report_app_issue(text, text, text, text, text, text, uuid, uuid, jsonb, text, text)
  to anon, authenticated;

-- Zrzuty ekranu do zgłoszeń: konto wgrywa do swojego folderu, czyta tylko zespół Table.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('app-reports', 'app-reports', false, 5242880, array['image/png', 'image/jpeg'])
on conflict (id) do nothing;

create policy "Konto dodaje zrzuty do zgłoszeń"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'app-reports' and split_part(name, '/', 1) = (select auth.uid())::text);

create policy "Zespół Table widzi zrzuty zgłoszeń"
  on storage.objects for select to authenticated
  using (bucket_id = 'app-reports' and (select private.is_table_dev()));

create policy "Zespół Table usuwa zrzuty zgłoszeń"
  on storage.objects for delete to authenticated
  using (bucket_id = 'app-reports' and (select private.is_table_dev()));

-- ---------------------------------------------------------------
-- TableDev: odczyt i obsługa zgłoszeń
-- ---------------------------------------------------------------

create or replace function private.require_table_dev()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_table_dev() then
    raise exception 'To konto nie należy do zespołu Table.';
  end if;
end;
$$;

-- Wiersz listy zgłoszeń.
create or replace function private.dev_report_row(p_report public.bug_reports)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_report.id,
    'app', p_report.app,
    'kind', p_report.kind,
    'message', left(p_report.message, 300),
    'app_version', p_report.app_version,
    'platform', p_report.platform,
    'os', p_report.os,
    'restaurant_id', p_report.restaurant_id,
    'restaurant_name', (select r.name from public.restaurants r where r.id = p_report.restaurant_id),
    'member_name', (select m.name from public.staff_members m where m.id = p_report.member_id),
    'reporter', (select u.email from auth.users u where u.id = p_report.user_id),
    'occurrences', p_report.occurrences,
    'created_at', p_report.created_at,
    'last_seen_at', p_report.last_seen_at,
    'status', p_report.status,
    'has_screenshot', p_report.screenshot_path is not null
  )
$$;

-- Całe zgłoszenie: wiersz listy, pełna treść, szczegóły (stos, dziennik), notatka zespołu, ścieżka zrzutu.
create or replace function private.dev_report_full(p_report public.bug_reports)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select private.dev_report_row(p_report) || jsonb_build_object(
    'message', p_report.message,
    'details', p_report.details,
    'fingerprint', p_report.fingerprint,
    'screenshot_path', p_report.screenshot_path,
    'status_changed_at', p_report.status_changed_at,
    'dev_note', p_report.dev_note
  )
$$;

create or replace function private.dev_reports_json(
  p_status text, p_app text, p_kind text, p_search text, p_limit integer
)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(private.dev_report_row(b) order by b.last_seen_at desc), '[]'::jsonb)
  from public.bug_reports b
  where b.id in (
    select x.id from public.bug_reports x
    where (p_status is null or x.status = p_status)
      and (p_app is null or x.app = p_app)
      and (p_kind is null or x.kind = p_kind)
      and (nullif(btrim(p_search), '') is null
        or x.message ilike '%' || btrim(p_search) || '%'
        or x.id::text = btrim(p_search)
        or x.app_version ilike btrim(p_search) || '%')
    order by x.last_seen_at desc
    limit greatest(1, least(coalesce(p_limit, 200), 500))
  )
$$;

-- Zmiana stanu i notatki. [p_append] dopisuje linię do notatki (bot), [p_note] ją zastępuje (TableDev).
create or replace function private.dev_update_report(
  p_id bigint, p_status text, p_note text, p_append text, p_actor text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report  public.bug_reports%rowtype;
begin
  if p_status is not null and p_status not in ('new', 'in_progress', 'resolved', 'ignored') then
    raise exception 'Stan: new, in_progress, resolved albo ignored.';
  end if;
  update public.bug_reports b
  set status = coalesce(p_status, b.status),
      status_changed_at = case when p_status is not null and p_status <> b.status then now() else b.status_changed_at end,
      dev_note = left(case
        when p_note is not null then nullif(btrim(p_note), '')
        when nullif(btrim(coalesce(p_append, '')), '') is not null then
          concat_ws(E'\n', b.dev_note, to_char(now() at time zone 'Europe/Warsaw', 'DD.MM HH24:MI') || ' ' ||
            coalesce(p_actor, 'TableDev') || ': ' || btrim(p_append))
        else b.dev_note
      end, 8000)
  where b.id = p_id
  returning * into v_report;
  if not found then
    raise exception 'Nie ma zgłoszenia #%.', p_id;
  end if;
  return private.dev_report_full(v_report);
end;
$$;

revoke all on function private.require_table_dev() from public, anon, authenticated;
revoke all on function private.dev_report_row(public.bug_reports) from public, anon, authenticated;
revoke all on function private.dev_report_full(public.bug_reports) from public, anon, authenticated;
revoke all on function private.dev_reports_json(text, text, text, text, integer) from public, anon, authenticated;
revoke all on function private.dev_update_report(bigint, text, text, text, text) from public, anon, authenticated;

-- Czy zalogowane konto otwiera TableDev.
create or replace function public.dev_me()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_table_dev()
$$;

create or replace function public.dev_reports(
  p_status text default null, p_app text default null, p_kind text default null, p_search text default null,
  p_limit integer default 300
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return private.dev_reports_json(p_status, p_app, p_kind, p_search, p_limit);
end;
$$;

create or replace function public.dev_report(p_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report  public.bug_reports%rowtype;
begin
  perform private.require_table_dev();
  select * into v_report from public.bug_reports where id = p_id;
  if not found then
    raise exception 'Nie ma zgłoszenia #%.', p_id;
  end if;
  return private.dev_report_full(v_report);
end;
$$;

create or replace function public.dev_set_report(p_id bigint, p_status text default null, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return private.dev_update_report(p_id, p_status, p_note, null, null);
end;
$$;

-- Liczby do paska TableDev.
create or replace function public.dev_report_counts()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return (
    select jsonb_build_object(
      'new', count(*) filter (where status = 'new'),
      'in_progress', count(*) filter (where status = 'in_progress'),
      'errors_today', count(*) filter (where kind = 'error' and last_seen_at > now() - interval '24 hours')
    )
    from public.bug_reports
  );
end;
$$;

-- ---------------------------------------------------------------
-- Boty: webhooki (wysyłka nowych zgłoszeń) i tokeny API
-- ---------------------------------------------------------------

create table private.dev_webhooks (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  url         text not null check (url ~ '^https?://' and char_length(url) <= 500),
  -- Wysyłany jako `Authorization: Bearer <token>` (np. token haka OpenBota). Nie wraca do TableDev.
  token       text check (char_length(token) <= 500),
  -- json: całe zgłoszenie i opis; agent: samo `{message, name}` dla botów z wejściem typu „wiadomość do agenta”.
  format      text not null default 'json' check (format in ('json', 'agent')),
  apps        text[] not null default '{guest,staff,panel}' check (apps <@ array['guest', 'staff', 'panel', 'dev']),
  kinds       text[] not null default '{user,error}' check (kinds <@ array['user', 'error']),
  enabled     boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null
);

create table private.dev_webhook_calls (
  id          bigint generated always as identity primary key,
  webhook_id  uuid not null references private.dev_webhooks (id) on delete cascade,
  report_id   bigint references public.bug_reports (id) on delete cascade,
  request_id  bigint,
  test        boolean not null default false,
  created_at  timestamptz not null default now()
);

create index dev_webhook_calls_webhook_idx on private.dev_webhook_calls (webhook_id, created_at desc);
create index dev_webhook_calls_report_idx on private.dev_webhook_calls (report_id);

create table private.dev_api_tokens (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (char_length(btrim(name)) between 1 and 80),
  token_hash    text not null unique,
  prefix        text not null,
  created_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  last_used_at  timestamptz,
  revoked_at    timestamptz
);

-- Treść wysyłana botowi.
create or replace function private.dev_report_payload(p_report public.bug_reports, p_format text, p_test boolean)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_restaurant  text := (select r.name from public.restaurants r where r.id = p_report.restaurant_id);
  v_member      text := (select m.name from public.staff_members m where m.id = p_report.member_id);
  v_app         text := case p_report.app
                          when 'panel' then 'Panel restauracji'
                          when 'staff' then 'Table for employees'
                          when 'guest' then 'Table (goście)'
                          else 'TableDev' end;
  v_stack       text := array_to_string((string_to_array(coalesce(p_report.details ->> 'stack', ''), E'\n'))[1:12], E'\n');
  v_text        text;
begin
  v_text := concat_ws(E'\n',
    case when p_test then '[TEST] ' else '' end ||
      'Nowe zgłoszenie w TableDev #' || p_report.id || ' (' ||
      case p_report.kind when 'error' then 'błąd złapany przez aplikację' else 'zgłoszenie od użytkownika' end || ')',
    'Aplikacja: ' || v_app || coalesce(' ' || p_report.app_version, '') || coalesce(' · ' || p_report.os, ''),
    case when v_restaurant is not null then 'Lokal: ' || v_restaurant || coalesce(' · pracownik: ' || v_member, '') end,
    'Treść: ' || left(p_report.message, 1500),
    case when nullif(v_stack, '') is not null then E'Stos:\n' || v_stack end,
    case when p_report.occurrences > 1 then 'Powtórzenia: ' || p_report.occurrences end,
    'Szczegóły: GET https://slcxxvcxheuxqajliuil.supabase.co/functions/v1/tabledev-api/reports/' || p_report.id ||
      ' (nagłówek Authorization: Bearer <token API z TableDev>)'
  );
  if p_format = 'agent' then
    return jsonb_build_object('message', v_text, 'name', 'TableDev');
  end if;
  return jsonb_build_object(
    'event', case when p_test then 'test' else 'report.created' end,
    'message', v_text,
    'report', private.dev_report_full(p_report)
  );
end;
$$;

create or replace function private.dev_send(p_webhook private.dev_webhooks, p_report public.bug_reports, p_test boolean)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_headers  jsonb;
  v_request  bigint;
begin
  v_headers := jsonb_build_object(
    'Content-Type', 'application/json',
    'User-Agent', 'TableDev/1',
    'X-TableDev-Event', case when p_test then 'test' else 'report.created' end
  );
  if p_webhook.token is not null then
    v_headers := v_headers || jsonb_build_object('Authorization', 'Bearer ' || p_webhook.token);
  end if;
  v_request := net.http_post(
    url := p_webhook.url,
    body := private.dev_report_payload(p_report, p_webhook.format, p_test),
    headers := v_headers,
    timeout_milliseconds := 8000
  );
  insert into private.dev_webhook_calls (webhook_id, report_id, request_id, test)
  values (p_webhook.id, case when p_report.id > 0 then p_report.id end, v_request, p_test);
  return v_request;
end;
$$;

-- Nowe zgłoszenie idzie do włączonych webhooków (wysyłka po zatwierdzeniu transakcji, w tle).
create or replace function private.bug_reports_dispatch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hook  private.dev_webhooks%rowtype;
begin
  for v_hook in
    select * from private.dev_webhooks w where w.enabled and new.app = any (w.apps) and new.kind = any (w.kinds)
  loop
    begin
      perform private.dev_send(v_hook, new, false);
    exception when others then
      -- Zgłoszenie zapisuje się zawsze, nawet gdy wysyłka do bota się nie uda.
      null;
    end;
  end loop;
  return null;
end;
$$;

create trigger bug_reports_dispatch
  after insert on public.bug_reports
  for each row execute function private.bug_reports_dispatch();

revoke all on function private.dev_report_payload(public.bug_reports, text, boolean) from public, anon, authenticated;
revoke all on function private.dev_send(private.dev_webhooks, public.bug_reports, boolean) from public, anon, authenticated;
revoke all on function private.bug_reports_dispatch() from public, anon, authenticated;

-- Webhooki w TableDev: bez tokenu (tylko czy jest), z ostatnimi wysyłkami i odpowiedzią bota.
create or replace function public.dev_webhooks()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', w.id, 'name', w.name, 'url', w.url, 'has_token', w.token is not null, 'format', w.format,
      'apps', w.apps, 'kinds', w.kinds, 'enabled', w.enabled, 'created_at', w.created_at,
      'calls', coalesce((
        select jsonb_agg(jsonb_build_object(
          'at', c.created_at, 'test', c.test, 'report_id', c.report_id,
          'status_code', r.status_code, 'error', r.error_msg, 'timed_out', r.timed_out
        ) order by c.created_at desc)
        from (
          select * from private.dev_webhook_calls c where c.webhook_id = w.id order by c.created_at desc limit 8
        ) c
        left join net._http_response r on r.id = c.request_id
      ), '[]'::jsonb)
    ) order by w.created_at)
    from private.dev_webhooks w
  ), '[]'::jsonb);
end;
$$;

-- Nowy albo zmieniony webhook. [p_token] null zostawia obecny, pusty napis go usuwa.
create or replace function public.dev_save_webhook(
  p_id uuid, p_name text, p_url text, p_token text, p_format text, p_apps text[], p_kinds text[], p_enabled boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id  uuid;
begin
  perform private.require_table_dev();
  if nullif(btrim(coalesce(p_name, '')), '') is null then
    raise exception 'Podaj nazwę, np. OpenBot.';
  end if;
  if coalesce(p_url, '') !~ '^https?://' then
    raise exception 'Adres musi zaczynać się od https:// albo http://.';
  end if;
  if coalesce(cardinality(p_apps), 0) = 0 or coalesce(cardinality(p_kinds), 0) = 0 then
    raise exception 'Wybierz co najmniej jedną aplikację i jeden rodzaj zgłoszeń.';
  end if;
  if p_id is null then
    insert into private.dev_webhooks (name, url, token, format, apps, kinds, enabled, created_by)
    values (btrim(p_name), btrim(p_url), nullif(btrim(coalesce(p_token, '')), ''), coalesce(p_format, 'json'),
            p_apps, p_kinds, coalesce(p_enabled, true), auth.uid())
    returning id into v_id;
  else
    update private.dev_webhooks
    set name = btrim(p_name), url = btrim(p_url),
        token = case when p_token is null then token else nullif(btrim(p_token), '') end,
        format = coalesce(p_format, format), apps = p_apps, kinds = p_kinds, enabled = coalesce(p_enabled, enabled)
    where id = p_id
    returning id into v_id;
    if v_id is null then
      raise exception 'Nie ma takiego webhooka.';
    end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.dev_delete_webhook(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  delete from private.dev_webhooks where id = p_id;
end;
$$;

-- Wysyłka próbna: ostatnie zgłoszenie (albo przykład, gdy nie ma żadnego) z dopiskiem [TEST].
create or replace function public.dev_test_webhook(p_id uuid)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hook    private.dev_webhooks%rowtype;
  v_report  public.bug_reports%rowtype;
begin
  perform private.require_table_dev();
  select * into v_hook from private.dev_webhooks where id = p_id;
  if not found then
    raise exception 'Nie ma takiego webhooka.';
  end if;
  select * into v_report from public.bug_reports order by created_at desc limit 1;
  if not found then
    v_report.id := 0;
    v_report.app := 'dev';
    v_report.kind := 'user';
    v_report.message := 'Przykładowe zgłoszenie z TableDev.';
    v_report.details := '{}'::jsonb;
    v_report.occurrences := 1;
    v_report.status := 'new';
    v_report.created_at := now();
    v_report.last_seen_at := now();
  end if;
  return private.dev_send(v_hook, v_report, true);
end;
$$;

-- Tokeny API dla botów: pełny token widać tylko raz, przy utworzeniu. W bazie skrót sha256.
create or replace function public.dev_api_tokens()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', t.id, 'name', t.name, 'prefix', t.prefix, 'created_at', t.created_at, 'last_used_at', t.last_used_at,
      'revoked_at', t.revoked_at
    ) order by t.created_at desc)
    from private.dev_api_tokens t
  ), '[]'::jsonb);
end;
$$;

create or replace function public.dev_create_api_token(p_name text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token  text := 'tdv_' || encode(extensions.gen_random_bytes(24), 'hex');
begin
  perform private.require_table_dev();
  if nullif(btrim(coalesce(p_name, '')), '') is null then
    raise exception 'Podaj nazwę tokenu, np. OpenBot.';
  end if;
  insert into private.dev_api_tokens (name, token_hash, prefix, created_by)
  values (btrim(p_name), encode(extensions.digest(v_token, 'sha256'), 'hex'), left(v_token, 10), auth.uid());
  return v_token;
end;
$$;

create or replace function public.dev_revoke_api_token(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_table_dev();
  update private.dev_api_tokens set revoked_at = coalesce(revoked_at, now()) where id = p_id;
end;
$$;

-- Dla funkcji Edge `tabledev-api` (tylko rola serwisowa): sprawdzenie tokenu bota i obsługa zgłoszeń.
create or replace function public.dev_api_auth(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token  private.dev_api_tokens%rowtype;
begin
  update private.dev_api_tokens
  set last_used_at = now()
  where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and revoked_at is null
  returning * into v_token;
  if not found then
    return null;
  end if;
  return jsonb_build_object('id', v_token.id, 'name', v_token.name);
end;
$$;

create or replace function public.dev_api_reports(
  p_status text default null, p_app text default null, p_kind text default null, p_search text default null,
  p_limit integer default 50
)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select private.dev_reports_json(p_status, p_app, p_kind, p_search, p_limit)
$$;

create or replace function public.dev_api_report(p_id bigint)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select private.dev_report_full(b) from public.bug_reports b where b.id = p_id
$$;

create or replace function public.dev_api_update(p_id bigint, p_status text, p_note text, p_actor text)
returns jsonb
language sql
security definer
set search_path = ''
as $$
  select private.dev_update_report(p_id, p_status, null, p_note, p_actor)
$$;

revoke all on function public.dev_me() from public, anon;
revoke all on function public.dev_reports(text, text, text, text, integer) from public, anon;
revoke all on function public.dev_report(bigint) from public, anon;
revoke all on function public.dev_set_report(bigint, text, text) from public, anon;
revoke all on function public.dev_report_counts() from public, anon;
revoke all on function public.dev_webhooks() from public, anon;
revoke all on function public.dev_save_webhook(uuid, text, text, text, text, text[], text[], boolean) from public, anon;
revoke all on function public.dev_delete_webhook(uuid) from public, anon;
revoke all on function public.dev_test_webhook(uuid) from public, anon;
revoke all on function public.dev_api_tokens() from public, anon;
revoke all on function public.dev_create_api_token(text) from public, anon;
revoke all on function public.dev_revoke_api_token(uuid) from public, anon;
grant execute on function public.dev_me() to authenticated;
grant execute on function public.dev_reports(text, text, text, text, integer) to authenticated;
grant execute on function public.dev_report(bigint) to authenticated;
grant execute on function public.dev_set_report(bigint, text, text) to authenticated;
grant execute on function public.dev_report_counts() to authenticated;
grant execute on function public.dev_webhooks() to authenticated;
grant execute on function public.dev_save_webhook(uuid, text, text, text, text, text[], text[], boolean) to authenticated;
grant execute on function public.dev_delete_webhook(uuid) to authenticated;
grant execute on function public.dev_test_webhook(uuid) to authenticated;
grant execute on function public.dev_api_tokens() to authenticated;
grant execute on function public.dev_create_api_token(text) to authenticated;
grant execute on function public.dev_revoke_api_token(uuid) to authenticated;

revoke all on function public.dev_api_auth(text) from public, anon, authenticated;
revoke all on function public.dev_api_reports(text, text, text, text, integer) from public, anon, authenticated;
revoke all on function public.dev_api_report(bigint) from public, anon, authenticated;
revoke all on function public.dev_api_update(bigint, text, text, text) from public, anon, authenticated;
grant execute on function public.dev_api_auth(text) to service_role;
grant execute on function public.dev_api_reports(text, text, text, text, integer) to service_role;
grant execute on function public.dev_api_report(bigint) to service_role;
grant execute on function public.dev_api_update(bigint, text, text, text) to service_role;
