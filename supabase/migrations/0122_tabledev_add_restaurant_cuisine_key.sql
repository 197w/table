-- Poprawka do 0121 (20.12.2026, prośba użytkownika: „popraw wygląd dodawania lokalu”). `restaurants.cuisine` to
-- klucz z listy kuchni (`cuisineNames` w `table_core/src/cuisines.dart`, np. `wloska`, `inna`), a nie nazwa: 0121
-- wpisywała domyślnie „Inna” i przyjmowała dowolny tekst z pola, przez co aplikacja Table nie znalazłaby ilustracji
-- kuchni. TableDev wybiera teraz kuchnię z listy, a baza bez wyboru wpisuje `inna` i odrzuca coś, co nie jest
-- kluczem. Żaden lokal nie powstał przez 0121 przed tą poprawką (sprawdzone).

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

  -- Położenie jak przy zakładaniu z panelu: środek lokali z tego miasta, a bez nich środek Polski; weryfikacja je poprawi.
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
