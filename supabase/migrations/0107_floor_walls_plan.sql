-- Table · migracja 0107
-- Edycja sali jak UniFi Design Center (08.12.2026, prośba użytkownika: „ściany się nie łączą w punktach”,
-- „usuń kwadrat, w którym jest plan sali”, „dodaj możliwość wgrania planu pomieszczenia”).
--
-- 1. Ściany to odcinki między punktami (floor_walls), a nie obrócone prostokąty z floor_elements. Ściany, które
--    mają wspólny punkt, są połączone: przeciągnięcie punktu przesuwa końce wszystkich ścian w tym miejscu.
-- 2. Plan nie ma już ramki strefy, więc obiekty mogą stać też na lewo i nad dawnym początkiem strefy.
-- 3. Strefa może mieć podkład: obraz planu pomieszczenia w skali, w prywatnym koszyku floor-plans.

-- ---------------------------------------------------------------
-- Ściany
-- ---------------------------------------------------------------

create table public.floor_walls (
  id             uuid primary key default gen_random_uuid(),
  restaurant_id  uuid not null references public.restaurants (id) on delete cascade,
  zone           text not null default 'sala',
  x1_cm          integer not null check (x1_cm between -20000 and 20000),
  y1_cm          integer not null check (y1_cm between -20000 and 20000),
  x2_cm          integer not null check (x2_cm between -20000 and 20000),
  y2_cm          integer not null check (y2_cm between -20000 and 20000),
  thickness_cm   smallint not null default 12 check (thickness_cm between 4 and 100),
  created_at     timestamptz not null default now()
);

comment on table public.floor_walls is
  'Ściany sali: odcinki od (x1, y1) do (x2, y2) w cm. Ściany o tym samym końcu łączą się w tym punkcie.';

create index floor_walls_restaurant_idx on public.floor_walls (restaurant_id);

alter table public.floor_walls enable row level security;

create policy "Personel widzi ściany sali"
  on public.floor_walls for select to authenticated
  using (private.has_staff_role(restaurant_id));

create policy "Kierownik zmienia ściany sali"
  on public.floor_walls for all to authenticated
  using (private.has_staff_role(restaurant_id, 'manager'))
  with check (private.has_staff_role(restaurant_id, 'manager'));

-- Ściany narysowane dotąd narzędziem „Ściana” (prostokąty grubości 12 cm) stają się odcinkami.
-- Prostokąt był wydłużony o pół grubości z obu stron, więc koniec ściany to środek krótszego boku cofnięty o to.
insert into public.floor_walls (restaurant_id, zone, x1_cm, y1_cm, x2_cm, y2_cm, thickness_cm)
select restaurant_id, zone,
  round(x_cm - cos(a) * half), round(y_cm - sin(a) * half),
  round(x_cm + cos(a) * half), round(y_cm + sin(a) * half),
  t
from (
  select restaurant_id, zone, x_cm, y_cm,
    least(width_cm, height_cm) as t,
    (greatest(width_cm, height_cm) - least(width_cm, height_cm)) / 2.0 as half,
    radians(rotation + case when width_cm >= height_cm then 0 else 90 end) as a
  from public.floor_elements
  where shape = 'rect' and least(width_cm, height_cm) = 12
) w;

delete from public.floor_elements where shape = 'rect' and least(width_cm, height_cm) = 12;

-- Końce, które miały się stykać, rozjeżdżały się po zaokrągleniu kąta o kilka centymetrów.
-- Każdy koniec przechodzi do pierwszego końca (w stałej kolejności) bliżej niż 8 cm w tej samej strefie.
with pts as (
  select w.id, e.n, e.x, e.y, w.restaurant_id, w.zone
  from public.floor_walls w
  cross join lateral (values (1, w.x1_cm, w.y1_cm), (2, w.x2_cm, w.y2_cm)) as e (n, x, y)
),
reps as (
  select p.id, p.n, r.x, r.y
  from pts p
  cross join lateral (
    select q.x, q.y
    from pts q
    where q.restaurant_id = p.restaurant_id
      and q.zone = p.zone
      and (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y) <= 64
    order by q.id, q.n
    limit 1
  ) r
)
update public.floor_walls w
set x1_cm = a.x, y1_cm = a.y, x2_cm = b.x, y2_cm = b.y
from reps a, reps b
where a.id = w.id and a.n = 1 and b.id = w.id and b.n = 2;

-- ---------------------------------------------------------------
-- Plan bez ramki strefy
-- ---------------------------------------------------------------

alter table public.dining_tables
  drop constraint dining_tables_x_cm_check,
  drop constraint dining_tables_y_cm_check,
  add constraint dining_tables_x_cm_check check (x_cm between -20000 and 20000),
  add constraint dining_tables_y_cm_check check (y_cm between -20000 and 20000);

alter table public.floor_elements
  drop constraint floor_elements_x_cm_check,
  drop constraint floor_elements_y_cm_check,
  add constraint floor_elements_x_cm_check check (x_cm between -20000 and 20000),
  add constraint floor_elements_y_cm_check check (y_cm between -20000 and 20000);

-- ---------------------------------------------------------------
-- Podkład: plan pomieszczenia pod rysunkiem
-- ---------------------------------------------------------------

alter table public.floor_zones
  add column plan_path text check (char_length(plan_path) <= 300),
  add column plan_x_cm double precision not null default 0 check (plan_x_cm between -20000 and 20000),
  add column plan_y_cm double precision not null default 0 check (plan_y_cm between -20000 and 20000),
  add column plan_width_cm double precision check (plan_width_cm between 10 and 40000),
  add column plan_height_cm double precision check (plan_height_cm between 10 and 40000),
  add column plan_opacity real not null default 0.5 check (plan_opacity between 0.1 and 1);

comment on column public.floor_zones.plan_path is
  'Podkład strefy w koszyku floor-plans: <restaurant_id>/plan-....jpg. Lewy górny róg w (plan_x_cm, plan_y_cm), '
  'wymiary w cm po ustawieniu skali.';

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('floor-plans', 'floor-plans', false, 15728640, array['image/png', 'image/jpeg'])
on conflict (id) do nothing;

-- Podkład widzi i zmienia tylko kierownik lokalu (Edycja sali). Plik leży w folderze o nazwie id lokalu.
create or replace function private.can_manage_floor_plan(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  begin
    v_id := split_part(p_name, '/', 1)::uuid;
  exception
    when others then return false;
  end;
  return private.has_staff_role(v_id, 'manager');
end;
$$;

revoke execute on function private.can_manage_floor_plan(text) from public, anon;
grant execute on function private.can_manage_floor_plan(text) to authenticated;

create policy "Kierownik widzi plany sali"
  on storage.objects for select to authenticated
  using (bucket_id = 'floor-plans' and private.can_manage_floor_plan(name));

create policy "Kierownik dodaje plany sali"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'floor-plans' and private.can_manage_floor_plan(name));

create policy "Kierownik zmienia plany sali"
  on storage.objects for update to authenticated
  using (bucket_id = 'floor-plans' and private.can_manage_floor_plan(name))
  with check (bucket_id = 'floor-plans' and private.can_manage_floor_plan(name));

create policy "Kierownik usuwa plany sali"
  on storage.objects for delete to authenticated
  using (bucket_id = 'floor-plans' and private.can_manage_floor_plan(name));
