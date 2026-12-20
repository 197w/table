-- TableDev → Lokale → Wyszukiwarka → „Dodaj lokal” (17.12.2026, prośba użytkownika: „w tabledev dodaj możliwość
-- ręcznego dodania lokalu”). Zespół Table zakłada lokal od ręki, bez konta właściciela w aplikacji, tak jak
-- `panel_create_restaurant` (plan Free, nieukryty, bez wiersza w `restaurant_staff`). Weryfikacja i położenie
-- dalej idą przez `dev_verify_restaurant`. Uprawnienie: `restaurants` (jak wyszukiwarka i strona lokalu).
-- Dane właściciela (NIP i e-mail) są opcjonalne; gdy któreś jest podane, zapisują się w `restaurant_owner_details`.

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
  v_cuisine  text := coalesce(nullif(btrim(coalesce(p_cuisine, '')), ''), 'Inna');  -- kolumna cuisine nie przyjmuje null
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
  -- Telefon lokalu jest wymagany (kolumna restaurants.phone nie przyjmuje null), jak przy zakładaniu z panelu.
  if v_phone is null or length(regexp_replace(v_phone, '[^0-9]', '', 'g')) < 9 then
    raise exception 'Wpisz telefon lokalu, co najmniej 9 cyfr.';
  end if;
  if v_nip is not null and length(v_nip) <> 10 then
    raise exception 'NIP ma 10 cyfr.';
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Wpisz poprawny e-mail właściciela.';
  end if;

  -- Położenie jak przy zakładaniu z panelu: środek lokali z tego miasta, a bez nich Białystok; weryfikacja je poprawi.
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

  return v_id;
end;
$$;

revoke all on function public.dev_add_restaurant(text, text, text, text, text, text, text) from public, anon;
grant execute on function public.dev_add_restaurant(text, text, text, text, text, text, text) to authenticated;
