// Pobieranie faktur zakupu z KSeF do bazy: lista (metadane) i treść (pozycje, termin, rachunek), w granicach limitów
// KSeF: lista 16 zapytań na minutę i 20 na godzinę, treść 16 na minutę i 64 na godzinę. Zadanie w tle dokańcza treść
// co 15 minut, więc jedno pobranie bierze najwyżej 14 faktur.

import { type InvoiceMeta, KsefClient, KsefError } from "./client.ts";
import type { InvoiceDetails } from "./invoice_xml.ts";

export type SyncStore = {
  invoices(list: InvoiceMeta[]): Promise<number>;
  progress(syncedTo: string): Promise<void>;
  pending(limit: number): Promise<{ id: string; ksef_number: string }[]>;
  details(id: string, details: InvoiceDetails | null): Promise<void>;
};

export const DETAILS_PER_RUN = 14;
const DAY = 86_400_000;
// Pierwsze pobranie sięga 90 dni wstecz, a jedno zapytanie KSeF obejmuje najwyżej 100 dni.
const WINDOW = 90 * DAY;
const MAX_REQUESTS = 12;

export type SyncResult = { added: number; error: KsefError | null };

export async function syncPurchases(
  client: KsefClient,
  store: SyncStore,
  parse: (xml: string) => InvoiceDetails,
  syncedTo: string | null,
  now = Date.now(),
): Promise<SyncResult> {
  let added = 0;
  let from = syncedTo ?? new Date(now - WINDOW).toISOString();
  let page = 0;
  let requests = 0;
  for (; requests < MAX_REQUESTS; requests++) {
    const end = Date.parse(from) + WINDOW;
    const to = end < now ? new Date(end).toISOString() : null;
    let result;
    try {
      result = await client.purchases(from, to, page);
    } catch (e) {
      // 21183: od ostatniego pobrania KSeF nie zapisał jeszcze nic nowego.
      if (e instanceof KsefError && e.code === 21183) break;
      throw e;
    }
    if (result.invoices.length) added += await store.invoices(result.invoices);
    if (result.more && !result.truncated) {
      page++;
      continue;
    }
    // Do tej chwili lista jest kompletna. Przy wyniku uciętym na 10 000 faktur: do ostatniej z listy.
    const complete = [result.hwm, to].filter((x) => x !== null).sort((a, b) => Date.parse(a) - Date.parse(b))[0] ?? null;
    const next = result.truncated ? result.last : complete;
    const moved = next !== null && Date.parse(next) > Date.parse(from);
    if (moved) await store.progress(next);
    page = 0;
    // Koniec, gdy okno sięgało do teraz albo nie ma jak iść dalej.
    if (!moved || (to === null && !result.truncated)) break;
    from = next;
  }

  let error: KsefError | null = null;
  for (const invoice of await store.pending(DETAILS_PER_RUN)) {
    try {
      const xml = await client.invoiceXml(invoice.ksef_number);
      let details: InvoiceDetails | null = null;
      try {
        details = parse(xml);
      } catch {
        // Nieznana struktura faktury: zostają dane z listy.
      }
      await store.details(invoice.id, details ?? { items: [] });
    } catch (e) {
      if (!(e instanceof KsefError)) throw e;
      // Limit albo przerwa KSeF: reszta przy następnym pobraniu. Brak jednej faktury nie zatrzymuje pozostałych.
      if (e.code !== 21164 && e.code !== 21165) {
        error = e;
        break;
      }
      await store.details(invoice.id, null);
    }
  }
  return { added, error };
}
