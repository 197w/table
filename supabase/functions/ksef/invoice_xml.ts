// Treść faktury z KSeF (struktury FA(2) i FA(3)): pozycje, termin, zapłata, rachunek i numer faktury korygowanej.
// Inne struktury (PEF, FA_RR) nie mają tych pól pod tymi nazwami i dają pusty wynik.

export type InvoiceItem = {
  name: string;
  unit?: string;
  quantity?: number;
  price?: number;
  net_grosze?: number;
  gross_grosze?: number;
  vat?: string;
  before?: boolean;
};

export type InvoiceDetails = {
  items: InvoiceItem[];
  sold_on?: string;
  due_on?: string;
  paid_on?: string;
  payment_method?: "transfer" | "cash" | "card" | "other";
  bank_account?: string;
  corrects_number?: string;
};

type Node = Record<string, any>;

const list = (x: unknown): Node[] => (x === undefined || x === null || x === "" ? [] : Array.isArray(x) ? x : [x as Node]);
const text = (x: unknown): string | undefined => {
  const s = typeof x === "string" || typeof x === "number" ? String(x).trim() : "";
  return s || undefined;
};
const number = (x: unknown): number | undefined => {
  const s = text(x);
  const n = s === undefined ? NaN : Number(s);
  return Number.isFinite(n) ? n : undefined;
};
const grosze = (x: unknown): number | undefined => {
  const n = number(x);
  return n === undefined ? undefined : Math.round(n * 100);
};
const day = (x: unknown): string | undefined => text(x)?.match(/^\d{4}-\d{2}-\d{2}/)?.[0];

const clean = <T extends object>(x: T): T => Object.fromEntries(Object.entries(x).filter(([, v]) => v !== undefined)) as T;

// Forma płatności: 1 gotówka, 2 karta, 3 bon, 4 czek, 5 kredyt, 6 przelew, 7 mobilna.
const METHODS: Record<string, InvoiceDetails["payment_method"]> = {
  "1": "cash",
  "2": "card",
  "3": "other",
  "4": "other",
  "5": "other",
  "6": "transfer",
  "7": "other",
};

const vatRate = (x: unknown): string | undefined => {
  const s = text(x);
  return s === undefined ? undefined : /^\d+([.,]\d+)?$/.test(s) ? `${s}%` : s.slice(0, 10);
};

function item(row: Node): InvoiceItem | null {
  const name = text(row.P_7);
  if (!name) return null;
  return clean<InvoiceItem>({
    name,
    unit: text(row.P_8A),
    quantity: number(row.P_8B),
    // Cena jednostkowa netto, a na fakturze liczonej od brutto cena brutto.
    price: number(row.P_9A) ?? number(row.P_9B),
    net_grosze: grosze(row.P_11),
    gross_grosze: grosze(row.P_11A),
    vat: vatRate(row.P_12 ?? row.P_12_XII),
    before: text(row.StanPrzed) === "1" ? true : undefined,
  });
}

function orderItem(row: Node): InvoiceItem | null {
  const name = text(row.P_7Z);
  if (!name) return null;
  return clean<InvoiceItem>({
    name,
    unit: text(row.P_8AZ),
    quantity: number(row.P_8BZ),
    price: number(row.P_9AZ),
    net_grosze: grosze(row.P_11NettoZ),
    vat: vatRate(row.P_12Z),
    before: text(row.StanPrzedZ) === "1" ? true : undefined,
  });
}

// Termin podany datą albo opisem („14 dni od wystawienia faktury”).
function dueDate(payment: Node, issued: string | undefined): string | undefined {
  const dates: string[] = [];
  for (const term of list(payment.TerminPlatnosci)) {
    const exact = day(term.Termin);
    if (exact) {
      dates.push(exact);
      continue;
    }
    const words = list(term.TerminOpis)[0];
    const count = number(words?.Ilosc);
    if (issued && count !== undefined && count <= 365 && /^(dni|dzień)/i.test(text(words?.Jednostka) ?? "") && /wystawieni/i.test(text(words?.ZdarzeniePoczatkowe) ?? "")) {
      const date = new Date(`${issued}T00:00:00Z`);
      date.setUTCDate(date.getUTCDate() + count);
      dates.push(date.toISOString().slice(0, 10));
    }
  }
  return dates.sort()[0];
}

// [parsed] to drzewo z parsera XML bez przedrostków przestrzeni nazw i z tekstem jako napisy.
export function invoiceDetails(parsed: Node): InvoiceDetails {
  const fa = parsed?.Faktura?.Fa;
  if (!fa || typeof fa !== "object") return { items: [] };
  const payment = list(fa.Platnosc)[0] ?? {};
  const rows = list(fa.FaWiersz).map(item).filter((x) => x !== null);
  // Faktura zaliczkowa ma pozycje zamówienia zamiast wierszy faktury.
  const ordered = rows.length ? [] : list(fa.Zamowienie?.ZamowienieWiersz).map(orderItem).filter((x) => x !== null);
  // Przy faktoringu pieniądze idą na rachunek faktora.
  const account = list(payment.RachunekBankowyFaktora)[0] ?? list(payment.RachunekBankowy)[0];
  const paid = text(payment.Zaplacono) === "1";
  return clean<InvoiceDetails>({
    items: rows.length ? rows : ordered,
    sold_on: day(fa.P_6) ?? day(fa.OkresFa?.P_6_Do),
    due_on: dueDate(payment, day(fa.P_1)),
    paid_on: paid ? day(payment.DataZaplaty) ?? day(fa.P_1) : undefined,
    payment_method: METHODS[text(payment.FormaPlatnosci) ?? ""] ?? (text(payment.PlatnoscInna) === "1" ? "other" : undefined),
    bank_account: text(account?.NrRB)?.replace(/\s/g, "").slice(0, 40),
    corrects_number: text(list(fa.DaneFaKorygowanej)[0]?.NrFaKorygowanej),
  });
}
