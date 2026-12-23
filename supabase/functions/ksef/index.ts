// Faktury zakupu z KSeF (23.12.2026, prośba użytkownika: „nowy ekran, gdzie można wpisywać dane (najlepiej, jakbyś od
// razu to mogła połączyć z KSeF)”). Lokal podaje w panelu NIP i token KSeF z prawem „przeglądanie faktur”; token leży
// zaszyfrowany w Vault i widzi go tylko ta funkcja. Zapis i uprawnienia w bazie: migracja 0128.
//
//   POST {"action": "connect", "restaurant_id": "…", "member_id": "…", "nip": "…", "token": "…"}
//        sprawdza token w KSeF, zapisuje połączenie i pobiera faktury (kierownik albo właściciel)
//   POST {"action": "sync", "restaurant_id": "…", "member_id": "…"}   nowe faktury (kto widzi faktury)
//   POST {"action": "cron", "restaurant_id": "…"}   to samo z zadania w tle (nagłówek X-Ksef-Cron)
//
// Funkcja jest wdrożona bez sprawdzania JWT przez Supabase (zadanie w tle nie ma konta): panel sprawdza
// `panel_ksef_check` tokenem zalogowanej osoby, a zadanie w tle sekretem z Vault.

import { createClient } from "npm:@supabase/supabase-js@2.49.4";
import { XMLParser } from "npm:fast-xml-parser@5.12.1";

import { type InvoiceMeta, KsefClient, type KsefEnv, KsefError, KSEF_URLS, nipOk } from "./client.ts";
import { type InvoiceDetails, invoiceDetails } from "./invoice_xml.ts";
import { syncPurchases, type SyncStore } from "./sync.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(SUPABASE_URL, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

const fail = (message: string, status: number) => json({ error: message }, status);

async function call<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await admin.rpc(name, args);
  if (error) throw new Error(`${name}: ${error.message}`);
  return data as T;
}

const parser = new XMLParser({
  ignoreAttributes: true,
  removeNSPrefix: true,
  parseTagValue: false,
  trimValues: true,
  // Faktury mają tylko zwykłe znaki `&amp;` i numeryczne; definicje encji (DOCTYPE) odrzucamy niżej.
  processEntities: true,
  htmlEntities: true,
});

function parseInvoice(xml: string): InvoiceDetails {
  if (/<!(DOCTYPE|ENTITY)/i.test(xml)) throw new Error("Faktura z definicją dokumentu.");
  return invoiceDetails(parser.parse(xml));
}

function storeFor(restaurantId: string): SyncStore {
  return {
    invoices: (list: InvoiceMeta[]) => call("ksef_store_invoices", { p_restaurant_id: restaurantId, p_invoices: list }),
    progress: (syncedTo: string) => call("ksef_progress", { p_restaurant_id: restaurantId, p_synced_to: syncedTo }),
    pending: (limit: number) => call("ksef_pending_details", { p_restaurant_id: restaurantId, p_limit: limit }),
    details: (id: string, details: InvoiceDetails | null) => call("ksef_store_details", { p_id: id, p_details: details }),
  };
}

type Begin = { state: "ok" | "wait" | "none"; seconds?: number; nip: string; env: KsefEnv; token: string; synced_to: string | null };

// Jedno pobranie. [client] jest już zalogowany zaraz po połączeniu.
async function run(restaurantId: string, client: KsefClient | null): Promise<Response> {
  const begin = await call<Begin>("ksef_begin_sync", { p_restaurant_id: restaurantId, p_force: client !== null });
  if (begin.state === "none") return fail("Lokal nie jest połączony z KSeF.", 409);
  if (begin.state === "wait") return json({ added: 0, wait: begin.seconds });
  const ksef = client ?? new KsefClient(begin.env, begin.nip);
  // [partial]: lista jest pełna, a treść reszty faktur dojdzie sama po przerwie, więc to nie błąd.
  const end = (error: KsefError | null, partial = false) =>
    call("ksef_end_sync", {
      p_restaurant_id: restaurantId,
      p_error: partial ? null : error?.message ?? null,
      p_broken: error?.broken ?? false,
      p_wait: error?.wait ?? null,
    });
  try {
    if (!client) await ksef.login(begin.token);
    const result = await syncPurchases(ksef, storeFor(restaurantId), parseInvoice, begin.synced_to);
    await end(result.error, result.error?.wait !== undefined);
    return json({ added: result.added });
  } catch (e) {
    if (e instanceof KsefError) {
      await end(e);
      return fail(e.message, 422);
    }
    await end(new KsefError("Nie udało się zapisać faktur z KSeF. Spróbuj ponownie."));
    throw e;
  } finally {
    await ksef.logout();
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail("Użyj metody POST.", 405);
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return fail("Nieprawidłowe zapytanie.", 400);
  }
  const restaurantId = String(body.restaurant_id ?? "");
  if (!UUID.test(restaurantId)) return fail("Nieprawidłowe zapytanie.", 400);

  try {
    if (body.action === "cron") {
      const secret = req.headers.get("X-Ksef-Cron") ?? "";
      if (!secret || !(await call<boolean>("ksef_cron_ok", { p_secret: secret }))) return fail("Brak dostępu.", 403);
      return await run(restaurantId, null);
    }
    if (body.action !== "connect" && body.action !== "sync") return fail("Nieznane działanie.", 400);

    const authorization = req.headers.get("Authorization");
    if (!authorization) return fail("Zaloguj się do panelu restauracji.", 401);
    const db = createClient(SUPABASE_URL, ANON_KEY, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: user } = await db.auth.getUser(authorization.replace(/^Bearer\s+/i, ""));
    if (!user?.user) return fail("Zaloguj się do panelu restauracji.", 401);
    const { error: denied } = await db.rpc("panel_ksef_check", {
      p_restaurant_id: restaurantId,
      p_action: body.action,
      p_member_id: body.member_id ?? null,
    });
    if (denied) return fail(denied.code === "P0001" ? denied.message : "Nie udało się sprawdzić uprawnień.", 403);

    if (body.action === "sync") return await run(restaurantId, null);

    const nip = String(body.nip ?? "").replace(/[^0-9]/g, "");
    const token = String(body.token ?? "").trim();
    const env = (body.env ?? "prod") as KsefEnv;
    if (!nipOk(nip)) return fail("Sprawdź NIP: cyfra kontrolna się nie zgadza.", 422);
    if (token.length < 20 || token.length > 500 || /\s/.test(token)) return fail("Wklej cały token KSeF, bez spacji.", 422);
    if (!(env in KSEF_URLS)) return fail("Nieprawidłowe zapytanie.", 400);
    const client = new KsefClient(env, nip);
    try {
      await client.login(token);
      // Token bez prawa „przeglądanie faktur” loguje się poprawnie, więc sprawdzamy je, zanim połączenie się zapisze.
      await client.purchases(new Date(Date.now() - 86_400_000).toISOString(), null, 0);
    } catch (e) {
      // 21183: od wczoraj KSeF nie zapisał nic nowego, ale prawo jest.
      if (!(e instanceof KsefError && e.code === 21183)) {
        await client.logout();
        if (e instanceof KsefError) return fail(e.message, 422);
        throw e;
      }
    }
    await call("ksef_save_connection", {
      p_restaurant_id: restaurantId,
      p_user_id: user.user.id,
      p_nip: nip,
      p_env: env,
      p_token: token,
    });
    return await run(restaurantId, client);
  } catch (e) {
    console.error("ksef", body.action, e instanceof Error ? e.message : "błąd");
    return fail("Coś poszło nie tak po stronie serwera. Spróbuj ponownie.", 500);
  }
});
