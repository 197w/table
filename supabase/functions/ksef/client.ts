// Klient KSeF 2.0 (Krajowy System e-Faktur): logowanie tokenem KSeF, lista faktur zakupu i treść faktury.
// Dokumentacja: https://github.com/CIRFMF/ksef-api (API v2). Bez zależności, żeby dało się sprawdzić poza serwerem.

export type KsefEnv = "prod" | "demo" | "test";

export const KSEF_URLS: Record<KsefEnv, string> = {
  prod: "https://api.ksef.mf.gov.pl/v2",
  demo: "https://api-demo.ksef.mf.gov.pl/v2",
  test: "https://api-test.ksef.mf.gov.pl/v2",
};

// Błąd z komunikatem po polsku. `broken`: token nie działa i trzeba podać nowy. `wait`: ile sekund poczekać (limit).
export class KsefError extends Error {
  readonly broken: boolean;
  readonly wait?: number;
  readonly code?: number;

  constructor(message: string, options: { broken?: boolean; wait?: number; code?: number } = {}) {
    super(message);
    this.broken = options.broken ?? false;
    this.wait = options.wait;
    this.code = options.code;
  }
}

export type InvoiceMeta = {
  ksef_number: string;
  number: string;
  type: string;
  issued_on: string;
  received_at: string;
  supplier: string;
  seller_nip: string | null;
  currency: string;
  net_grosze: number | null;
  vat_grosze: number | null;
  gross_grosze: number;
};

export type InvoicePage = { invoices: InvoiceMeta[]; more: boolean; truncated: boolean; hwm: string | null; last: string | null };

type Sleep = (ms: number) => Promise<void>;
type Options = { fetch?: typeof fetch; sleep?: Sleep; timeoutMs?: number };

const base64 = (bytes: Uint8Array): string => {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
};

const fromBase64 = (text: string): Uint8Array<ArrayBuffer> => {
  const s = atob(text);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
};

// Klucz publiczny (SubjectPublicKeyInfo) z certyfikatu X.509 w DER: siódme pole TBSCertificate, licząc z wersją.
export function publicKeyFromCertificate(der: Uint8Array<ArrayBuffer>): Uint8Array<ArrayBuffer> {
  const read = (at: number): { tag: number; start: number; end: number } => {
    const tag = der[at];
    let length = der[at + 1];
    let start = at + 2;
    if (length & 0x80) {
      const count = length & 0x7f;
      length = 0;
      for (let i = 0; i < count; i++) length = length * 256 + der[start + i];
      start += count;
    }
    const end = start + length;
    if (tag === undefined || !(end <= der.length)) throw new Error("Nieczytelny certyfikat KSeF.");
    return { tag, start, end };
  };
  const tbs = read(read(0).start);
  let at = tbs.start;
  // Wersja ([0]) jest opcjonalna; dalej: numer seryjny, algorytm, wystawca, ważność, podmiot, klucz.
  if (read(at).tag === 0xa0) at = read(at).end;
  for (let i = 0; i < 5; i++) at = read(at).end;
  return der.slice(at, read(at).end);
}

// Token szyfruje się kluczem Ministerstwa razem z chwilą z wyzwania: RSA-OAEP z SHA-256, wynik w Base64.
export async function encryptToken(token: string, timestampMs: number, spki: Uint8Array<ArrayBuffer>): Promise<string> {
  const key = await crypto.subtle.importKey("spki", spki, { name: "RSA-OAEP", hash: "SHA-256" }, false, ["encrypt"]);
  const data = new TextEncoder().encode(`${token}|${timestampMs}`);
  return base64(new Uint8Array(await crypto.subtle.encrypt({ name: "RSA-OAEP" }, key, data)));
}

const grosze = (value: unknown): number | null => {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? Math.round(n * 100) : null;
};

export function invoiceMeta(x: Record<string, any>): InvoiceMeta {
  const nip = String(x.seller?.nip ?? "");
  const currency = /^[A-Z]{3}$/.test(x.currency ?? "") ? x.currency : "PLN";
  const gross = grosze(x.grossAmount) ?? 0;
  const net = grosze(x.netAmount);
  const vat = grosze(x.vatAmount);
  // VAT w liście jest zawsze w złotych, więc przy innej walucie (i gdy nie składa się na brutto) zostaje samo brutto.
  const split = currency === "PLN" && net !== null && vat !== null && net + vat === gross;
  return {
    ksef_number: String(x.ksefNumber),
    number: String(x.invoiceNumber ?? "").trim() || String(x.ksefNumber),
    type: String(x.invoiceType ?? "Vat"),
    issued_on: String(x.issueDate).slice(0, 10),
    received_at: String(x.acquisitionDate ?? x.permanentStorageDate),
    supplier: String(x.seller?.name ?? "").trim() || (nip ? `NIP ${nip}` : "Sprzedawca bez nazwy"),
    seller_nip: /^\d{10}$/.test(nip) ? nip : null,
    currency,
    net_grosze: split ? net : null,
    vat_grosze: split ? vat : null,
    gross_grosze: gross,
  };
}

const TOKEN_HELP = "Wygeneruj w Aplikacji Podatnika KSeF nowy token z prawem „przeglądanie faktur” i wklej go tutaj.";

export class KsefClient {
  private readonly base: string;
  private readonly nip: string;
  private readonly fetcher: typeof fetch;
  private readonly sleep: Sleep;
  private readonly timeoutMs: number;
  private access: string | null = null;

  constructor(env: KsefEnv, nip: string, options: Options = {}) {
    this.base = KSEF_URLS[env];
    this.nip = nip;
    this.fetcher = options.fetch ?? fetch;
    this.sleep = options.sleep ?? ((ms) => new Promise((done) => setTimeout(done, ms)));
    this.timeoutMs = options.timeoutMs ?? 25_000;
  }

  private async request(method: string, path: string, options: { body?: unknown; bearer?: string | null } = {}): Promise<Response> {
    const headers: Record<string, string> = { "X-Error-Format": "problem-details", "User-Agent": "Table/1" };
    if (options.body !== undefined) headers["Content-Type"] = "application/json";
    if (options.bearer) headers["Authorization"] = `Bearer ${options.bearer}`;
    let res: Response;
    try {
      res = await this.fetcher(this.base + path, {
        method,
        headers,
        body: options.body === undefined ? undefined : JSON.stringify(options.body),
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch {
      throw new KsefError("KSeF nie odpowiada. Spróbuj ponownie za kilka minut.");
    }
    if (res.ok) return res;
    throw await this.failure(res);
  }

  private async failure(res: Response): Promise<KsefError> {
    const text = await res.text().catch(() => "");
    let problem: Record<string, any> = {};
    try {
      problem = JSON.parse(text);
    } catch {
      // Odpowiedź bez opisu (np. strona błędu serwera).
    }
    if (res.status === 429) {
      const wait = Math.max(30, Number(res.headers.get("Retry-After")) || 300);
      const minutes = Math.ceil(wait / 60);
      return new KsefError(`KSeF ograniczył liczbę zapytań. Dokończę samo za ok. ${minutes} min.`, { wait, code: 429 });
    }
    if (res.status === 403) {
      if (problem.reasonCode === "missing-permissions") {
        return new KsefError(`Ten token KSeF nie ma prawa „przeglądanie faktur”. ${TOKEN_HELP}`, { broken: true, code: 403 });
      }
      return new KsefError("KSeF odmówił dostępu do faktur. Spróbuj ponownie później.", { code: 403 });
    }
    if (res.status === 401) return new KsefError("KSeF odrzucił logowanie. Spróbuj ponownie za chwilę.", { code: 401 });
    if (res.status >= 500) return new KsefError("KSeF ma teraz przerwę. Spróbuj ponownie za kilka minut.", { code: res.status });
    const first = problem.errors?.[0];
    const detail = [first?.description, first?.details?.[0]].filter(Boolean).join(" ").slice(0, 200);
    return new KsefError(`KSeF nie przyjął zapytania${detail ? `: ${detail}` : "."}`, { code: first?.code ?? res.status });
  }

  // Logowanie tokenem KSeF w imieniu firmy o podanym NIP-ie.
  async login(token: string): Promise<void> {
    const now = Date.now();
    const certificates = (await (await this.request("GET", "/security/public-key-certificates")).json()) as Record<string, any>[];
    const certificate = certificates
      .filter((c) => c.usage?.includes("KsefTokenEncryption") && Date.parse(c.validFrom) <= now && Date.parse(c.validTo) > now)
      .sort((a, b) => Date.parse(b.validFrom) - Date.parse(a.validFrom))[0];
    if (!certificate) throw new KsefError("KSeF nie podał klucza do logowania. Spróbuj ponownie później.");
    const spki = publicKeyFromCertificate(fromBase64(certificate.certificate));

    const challenge = await (await this.request("POST", "/auth/challenge")).json();
    let started: Record<string, any>;
    try {
      started = await (await this.request("POST", "/auth/ksef-token", {
        body: {
          challenge: challenge.challenge,
          contextIdentifier: { type: "Nip", value: this.nip },
          encryptedToken: await encryptToken(token, challenge.timestampMs, spki),
          publicKeyId: certificate.publicKeyId,
        },
      })).json();
    } catch (e) {
      // Walidacja odrzuca NIP z błędną cyfrą kontrolną i token w złym formacie.
      if (e instanceof KsefError && e.code === 21405) throw new KsefError(`KSeF nie przyjął NIP-u albo tokena. ${TOKEN_HELP}`, { broken: true, code: e.code });
      throw e;
    }
    const bearer = started.authenticationToken.token as string;

    for (let i = 0; ; i++) {
      const state = await (await this.request("GET", `/auth/rev2/${encodeURIComponent(started.referenceNumber)}`, { bearer })).json();
      const code = state.status?.code;
      if (code === 200) break;
      if (code !== 100) throw this.refused(code, state.status?.details ?? []);
      if (i >= 30) throw new KsefError("Logowanie do KSeF trwa zbyt długo. Spróbuj ponownie za kilka minut.");
      await this.sleep(i < 5 ? 500 : 1000);
    }
    const tokens = await (await this.request("POST", "/auth/token/redeem", { bearer })).json();
    this.access = tokens.accessToken.token;
  }

  private refused(code: number, details: string[]): KsefError {
    const why = String(details[0] ?? "");
    if (code === 415) {
      return new KsefError(`Ten token KSeF nie ma uprawnień do faktur firmy o NIP-ie ${this.nip}. ${TOKEN_HELP}`, { broken: true, code });
    }
    if (code === 450) {
      // Błąd po naszej stronie (wyzwanie, czas, szyfrowanie) nie znaczy, że token jest zły.
      if (/wyzwanie|czas tokena|szyfrowanie|kodowanie/i.test(why)) {
        return new KsefError("Logowanie do KSeF nie powiodło się. Spróbuj ponownie za kilka minut.", { code });
      }
      const reason = /kontek/i.test(why)
        ? `Ten token KSeF należy do innej firmy niż NIP ${this.nip}.`
        : /unieważniony/i.test(why)
        ? "Ten token KSeF został unieważniony."
        : /ważności|nieaktywny/i.test(why)
        ? "Ten token KSeF nie jest już ważny."
        : "KSeF nie rozpoznał tego tokena.";
      return new KsefError(`${reason} ${TOKEN_HELP}`, { broken: true, code });
    }
    if (code === 425) return new KsefError(`Dostęp do KSeF został cofnięty. ${TOKEN_HELP}`, { broken: true, code });
    if (code === 480) {
      return new KsefError("KSeF zablokował logowanie ze względów bezpieczeństwa. Skontaktuj się z Ministerstwem Finansów.", { broken: true, code });
    }
    return new KsefError("Logowanie do KSeF nie powiodło się. Spróbuj ponownie za kilka minut.", { code });
  }

  // Strona faktur, w których firma jest nabywcą, według chwili trwałego zapisu w KSeF (zalecane pobieranie przyrostowe).
  async purchases(from: string, to: string | null, page: number): Promise<InvoicePage> {
    const res = await this.request("POST", `/invoices/query/metadata?sortOrder=Asc&pageOffset=${page}&pageSize=250`, {
      bearer: this.access,
      body: {
        subjectType: "Subject2",
        dateRange: { dateType: "PermanentStorage", from, ...(to ? { to } : {}), restrictToPermanentStorageHwmDate: true },
      },
    });
    const body = await res.json();
    const list = (body.invoices ?? []) as Record<string, any>[];
    return {
      invoices: list.map(invoiceMeta),
      more: body.hasMore === true,
      truncated: body.isTruncated === true,
      hwm: body.permanentStorageHwmDate ?? null,
      last: list.length ? String(list[list.length - 1].permanentStorageDate) : null,
    };
  }

  async invoiceXml(ksefNumber: string): Promise<string> {
    const res = await this.request("GET", `/invoices/ksef/${encodeURIComponent(ksefNumber)}`, { bearer: this.access });
    return await res.text();
  }

  // Kończy sesję w KSeF (inaczej wygasa sama). Błąd nic nie zmienia.
  async logout(): Promise<void> {
    if (!this.access) return;
    try {
      await this.request("DELETE", "/auth/sessions/current", { bearer: this.access });
    } catch {
      // Sesja i tak wygaśnie.
    }
    this.access = null;
  }
}

export function nipOk(nip: string): boolean {
  if (!/^\d{10}$/.test(nip)) return false;
  const sum = [6, 5, 7, 2, 3, 4, 5, 6, 7].reduce((s, w, i) => s + w * Number(nip[i]), 0);
  return sum % 11 === Number(nip[9]);
}
