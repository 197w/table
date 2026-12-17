// Pracownicy zespołu Table w TableDev (16.12.2026, prośba użytkownika: „do TableDev dodaj »Pracownicy« możliwość
// utworzenia konta dla pracownika dodaje się maila i tworzy się tymczasowe hasło które pracownik zmienia przy pierwszym
// logowaniu”). Baza nie zakłada kont, więc robi to ta funkcja kluczem serwisowym (`auth.admin`), migracja 0118.
//
//   POST {"action": "create", "email": "…", "position_id": "…", "full_name": "…"}   nowe konto z hasłem
//        tymczasowym i dostęp do TableDev na wybranym stanowisku (0119), z imieniem i nazwiskiem (0120)
//   POST {"action": "reset", "user_id": "…"}  nowe hasło tymczasowe dla osoby, która jeszcze nie ustawiła własnego
//
// Woła ją zalogowana osoba z zespołu z uprawnieniem „Pracownicy” (JWT sprawdza Supabase, uprawnienia `dev_account`).
// Zanim funkcja założy konto albo zmieni hasło, baza sprawdza (`dev_team_check`), czy wołający może nadać to
// stanowisko albo hasło tej osobie (tylko w granicach własnych uprawnień). Hasło tymczasowe losuje funkcja
// i zwraca raz; w bazie zostaje tylko jego odcisk z `auth.users` (sprawdzenie, czy pracownik ustawił własne). Konto,
// które już istnieje i ma hasło (np. konto gościa w Table), dostaje sam dostęp i loguje się swoim hasłem; konto bez
// hasła albo nigdy nieużywane dostaje hasło tymczasowe.

import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

const fail = (message: string, status: number) => json({ error: message }, status);

// Odmowa z bazy (`raise exception` z polskim komunikatem, kod P0001): trafia do TableDev bez zmian.
class Refused extends Error {}

function dbError(name: string, error: { code?: string; message: string }): Error {
  return error.code === "P0001" ? new Refused(error.message) : new Error(`${name}: ${error.message}`);
}

// Hasło tymczasowe: trzy grupy po cztery znaki („Kx7m-Pq3r-Zt9w”), bez znaków do pomylenia (0/O, 1/l/I),
// zawsze z wielką i małą literą oraz cyfrą, z łącznikami jako znakiem specjalnym. Ok. 70 bitów losowości.
const UPPER = "ABCDEFGHJKLMNPQRSTUVWXYZ";
const LOWER = "abcdefghijkmnpqrstuvwxyz";
const DIGITS = "23456789";
const ALL = UPPER + LOWER + DIGITS;

function temporaryPassword(): string {
  for (;;) {
    const bytes = new Uint8Array(12);
    crypto.getRandomValues(bytes);
    // ALL ma 56 znaków: bajty od 224 (4 × 56) odrzucamy, żeby każdy znak był równie prawdopodobny.
    const chars: string[] = [];
    for (const b of bytes) {
      if (b < 224) chars.push(ALL[b % ALL.length]);
    }
    if (chars.length < 12) continue;
    const s = chars.join("");
    if (![UPPER, LOWER, DIGITS].every((set) => [...s].some((c) => set.includes(c)))) continue;
    return `${s.slice(0, 4)}-${s.slice(4, 8)}-${s.slice(8, 12)}`;
  }
}

type Lookup = {
  exists: boolean;
  user_id?: string;
  email?: string;
  member: boolean;
  pending?: boolean;
  has_password?: boolean;
  signed_in?: boolean;
};

async function lookup(params: { p_email?: string; p_user_id?: string }): Promise<Lookup> {
  const { data, error } = await admin.rpc("dev_team_lookup", { p_email: null, p_user_id: null, ...params });
  if (error) throw dbError("dev_team_lookup", error);
  return data as Lookup;
}

async function check(params: { p_added_by: string; p_position_id?: string; p_user_id?: string }): Promise<void> {
  const { error } = await admin.rpc("dev_team_check", { p_position_id: null, p_user_id: null, ...params });
  if (error) throw dbError("dev_team_check", error);
}

async function register(
  userId: string,
  addedBy: string,
  temporary: boolean,
  positionId: string | null = null,
  fullName: string | null = null,
): Promise<string | null> {
  const { data, error } = await admin.rpc("dev_team_register", {
    p_user_id: userId,
    p_added_by: addedBy,
    p_temporary: temporary,
    p_position_id: positionId,
    p_full_name: fullName,
  });
  if (error) throw dbError("dev_team_register", error);
  return (data as { valid_until: string | null }).valid_until;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail("Tylko POST.", 405);

  // Kto woła: zalogowana osoba z zespołu Table z własnym hasłem i uprawnieniem „Pracownicy”.
  const authorization = req.headers.get("Authorization") ?? "";
  const caller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: me, error: meError } = await caller.auth.getUser();
  if (meError || !me.user) return fail("Zaloguj się do TableDev.", 401);
  const { data: account, error: accountError } = await caller.rpc("dev_account");
  if (accountError) return fail("Nie udało się sprawdzić konta.", 500);
  const { member, must_change_password: pending, permissions } = (account ?? {}) as {
    member?: boolean;
    must_change_password?: boolean;
    permissions?: string[];
  };
  if (member !== true || pending === true) return fail("To konto nie należy do zespołu Table.", 403);
  if (!(permissions ?? []).includes("team")) {
    return fail("Twoje stanowisko w zespole Table nie ma uprawnienia „Pracownicy”.", 403);
  }

  let body: { action?: string; email?: string; user_id?: string; position_id?: string; full_name?: string };
  try {
    body = await req.json();
  } catch {
    return fail("Zły format zapytania.", 400);
  }

  try {
    if (body.action === "create") {
      const email = (body.email ?? "").trim().toLowerCase();
      if (!EMAIL.test(email)) return fail("Wpisz poprawny adres e-mail.", 400);
      const positionId = body.position_id ?? "";
      if (!UUID.test(positionId)) return fail("Wybierz stanowisko.", 400);
      const fullName = (body.full_name ?? "").trim().replace(/\s+/g, " ");
      if (!fullName) return fail("Wpisz imię i nazwisko.", 400);
      if (fullName.length > 80) return fail("Imię i nazwisko może mieć najwyżej 80 znaków.", 400);

      const found = await lookup({ p_email: email });
      if (found.member) return fail("Ta osoba już jest w zespole Table.", 409);
      await check({ p_added_by: me.user.id, p_position_id: positionId });

      // Konto z hasłem, którego ktoś już używał: sam dostęp, logowanie własnym hasłem.
      if (found.exists && found.has_password && found.signed_in) {
        await register(found.user_id!, me.user.id, false, positionId, fullName);
        return json({ user_id: found.user_id, email, existing: true });
      }

      const password = temporaryPassword();
      let userId = found.user_id;
      if (found.exists) {
        const { error } = await admin.auth.admin.updateUserById(userId!, { password, email_confirm: true });
        if (error) throw new Error(`updateUserById: ${error.message}`);
      } else {
        const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
        if (error || !data.user) throw new Error(`createUser: ${error?.message}`);
        userId = data.user.id;
      }
      const validUntil = await register(userId!, me.user.id, true, positionId, fullName);
      return json({ user_id: userId, email, password, valid_until: validUntil, existing: false });
    }

    if (body.action === "reset") {
      const userId = body.user_id ?? "";
      if (!/^[0-9a-f-]{36}$/i.test(userId)) return fail("Brak osoby.", 400);
      const found = await lookup({ p_user_id: userId });
      if (!found.member) return fail("Tej osoby nie ma w zespole.", 404);
      if (!found.pending) {
        return fail("Ta osoba ma już własne hasło. Nowe hasło tymczasowe dostaje tylko ktoś, kto go jeszcze nie ustawił.", 409);
      }
      await check({ p_added_by: me.user.id, p_user_id: userId });
      const password = temporaryPassword();
      const { error } = await admin.auth.admin.updateUserById(userId, { password });
      if (error) throw new Error(`updateUserById: ${error.message}`);
      const validUntil = await register(userId, me.user.id, true);
      return json({ user_id: userId, email: found.email, password, valid_until: validUntil, existing: false });
    }

    return fail("Nieznana akcja.", 400);
  } catch (e) {
    if (e instanceof Refused) return fail(e.message, 409);
    console.error(e);
    return fail("Nie udało się zapisać konta. Spróbuj ponownie.", 500);
  }
});
