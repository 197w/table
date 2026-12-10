// API TableDev dla botów (10.12.2026, prośba użytkownika: „dodaj też możliwość, żebym mógł tam jakoś podpiąć
// OpenBot”). Bot czyta zgłoszenia błędów i problemów z aplikacji Table i może je obsłużyć.
//
// Uwierzytelnienie: `Authorization: Bearer tdv_…` (token tworzy się w TableDev → Integracje → Tokeny API; w bazie
// leży tylko skrót sha256, sprawdza go `dev_api_auth`). Funkcja działa z kluczem serwisowym, bo bot nie ma konta
// Supabase; wszystkie odczyty i zmiany idą przez funkcje bazy `dev_api_*` (tylko rola serwisowa).
//
//   GET    /tabledev-api                     opis API
//   GET    /tabledev-api/reports             lista: ?status=new|in_progress|resolved|ignored &app=panel|staff|guest
//                                            &kind=user|error &search=… &limit=1–500 (domyślnie 50)
//   GET    /tabledev-api/reports/{id}        całe zgłoszenie (stos, dziennik zdarzeń) i link do zrzutu na 10 minut
//   PATCH  /tabledev-api/reports/{id}        {"status": "in_progress", "note": "…"}: stan i linia notatki z nazwą tokenu
//
// Bez weryfikacji JWT przez Supabase (verify_jwt = false): token bota to nie JWT.

import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const db = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false } });

const STATUSES = ["new", "in_progress", "resolved", "ignored"];

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

const HELP = {
  name: "TableDev API",
  auth: "Authorization: Bearer <token tdv_… z TableDev → Integracje → Tokeny API>",
  endpoints: {
    "GET /reports": "lista zgłoszeń, filtry: status, app, kind, search, limit",
    "GET /reports/{id}": "całe zgłoszenie ze stosem, dziennikiem zdarzeń i linkiem do zrzutu ekranu (10 min)",
    "PATCH /reports/{id}": 'zmiana stanu i notatka, np. {"status": "in_progress", "note": "Sprawdzam"}',
  },
  statuses: STATUSES,
};

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const path = url.pathname.replace(/^.*\/tabledev-api/, "").replace(/\/+$/, "") || "/";

  const header = req.headers.get("Authorization") ?? "";
  const token = header.toLowerCase().startsWith("bearer ") ? header.slice(7).trim() : "";
  if (!token.startsWith("tdv_")) {
    return json({ error: "Brak tokenu. Nagłówek: Authorization: Bearer tdv_…" }, 401);
  }
  const { data: who, error: authError } = await db.rpc("dev_api_auth", { p_token: token });
  if (authError) return json({ error: "Nie udało się sprawdzić tokenu." }, 500);
  if (!who) return json({ error: "Zły albo wycofany token." }, 401);

  try {
    if (path === "/" && req.method === "GET") return json(HELP);

    if (path === "/reports" && req.method === "GET") {
      const q = url.searchParams;
      const status = q.get("status");
      if (status && !STATUSES.includes(status)) return json({ error: "Nieznany stan." }, 400);
      const { data, error } = await db.rpc("dev_api_reports", {
        p_status: status,
        p_app: q.get("app"),
        p_kind: q.get("kind"),
        p_search: q.get("search"),
        p_limit: Number(q.get("limit") ?? 50) || 50,
      });
      if (error) return json({ error: error.message }, 400);
      return json({ reports: data });
    }

    const match = path.match(/^\/reports\/(\d+)$/);
    if (match) {
      const id = Number(match[1]);
      if (req.method === "GET") {
        const { data, error } = await db.rpc("dev_api_report", { p_id: id });
        if (error) return json({ error: error.message }, 400);
        if (!data) return json({ error: `Nie ma zgłoszenia #${id}.` }, 404);
        let screenshotUrl: string | null = null;
        if (data.screenshot_path) {
          const signed = await db.storage.from("app-reports").createSignedUrl(data.screenshot_path, 600);
          screenshotUrl = signed.data?.signedUrl ?? null;
        }
        return json({ report: { ...data, screenshot_url: screenshotUrl } });
      }
      if (req.method === "PATCH") {
        let body: { status?: string; note?: string };
        try {
          body = await req.json();
        } catch {
          return json({ error: "Treść musi być w JSON." }, 400);
        }
        if (body.status && !STATUSES.includes(body.status)) return json({ error: "Nieznany stan." }, 400);
        const { data, error } = await db.rpc("dev_api_update", {
          p_id: id,
          p_status: body.status ?? null,
          p_note: typeof body.note === "string" ? body.note.slice(0, 2000) : null,
          p_actor: (who as { name: string }).name,
        });
        if (error) return json({ error: error.message }, 400);
        return json({ report: data });
      }
    }

    return json({ error: "Nie ma takiego adresu.", help: HELP }, 404);
  } catch (_) {
    return json({ error: "Błąd serwera TableDev." }, 500);
  }
});
