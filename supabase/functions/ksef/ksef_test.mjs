// Test klienta KSeF, pobierania i czytania faktury na udawanym serwerze (bez sieci). Uruchomienie w Node 24:
//   npm install --prefix <folder poza repozytorium> fast-xml-parser@5.12.1
//   NPM_DIR=<ten folder> node --test supabase/functions/ksef/ksef_test.mjs
// Z KSEF_LIVE=1 sprawdza też odczyt klucza publicznego z prawdziwego, publicznego adresu Ministerstwa.

import assert from "node:assert/strict";
import { constants, createHash, generateKeyPairSync, privateDecrypt } from "node:crypto";
import { createRequire } from "node:module";
import { join } from "node:path";
import { test } from "node:test";

import { invoiceMeta, KsefClient, KsefError, KSEF_URLS, nipOk, publicKeyFromCertificate } from "./client.ts";
import { invoiceDetails } from "./invoice_xml.ts";
import { DETAILS_PER_RUN, syncPurchases } from "./sync.ts";

const { XMLParser } = createRequire(join(process.env.NPM_DIR ?? import.meta.dirname, "x.js"))("fast-xml-parser");
const parser = new XMLParser({ ignoreAttributes: true, removeNSPrefix: true, parseTagValue: false, trimValues: true, processEntities: true, htmlEntities: true });
const parse = (xml) => invoiceDetails(parser.parse(xml));

const NIP = "5260250274";
const TOKEN = "20261223-EC-TEST000000-0000000000-00|nip-5260250274|0123456789abcdef";

// Certyfikat z samymi polami, które czyta klient.
const { publicKey, privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const spki = publicKey.export({ type: "spki", format: "der" });
const der = (tag, ...parts) => {
  const body = Buffer.concat(parts);
  const n = body.length;
  const length = n < 128 ? [n] : n < 256 ? [0x81, n] : [0x82, n >> 8, n & 255];
  return Buffer.concat([Buffer.from([tag, ...length]), body]);
};
const seq = (...parts) => der(0x30, ...parts);
const int = (...bytes) => der(2, Buffer.from(bytes));
const certificate = seq(seq(der(0xa0, int(2)), int(7), seq(), seq(), seq(), seq(), spki), seq(), der(3, Buffer.from([0, 1])));

const jsonResponse = (body, status = 200, headers = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...headers } });

function fakeKsef({ statuses = [100, 200], details = [], invoices = [], failQuery, xml = () => "<Faktura/>" } = {}) {
  const log = [];
  let polls = 0;
  const fetcher = async (url, options) => {
    const path = url.replace(KSEF_URLS.test, "");
    const body = options.body ? JSON.parse(options.body) : undefined;
    const bearer = options.headers.Authorization;
    log.push({ method: options.method, path, body, bearer });
    if (path === "/security/public-key-certificates") {
      const base = { certificate: certificate.toString("base64"), validTo: "2099-01-01T00:00:00Z" };
      return jsonResponse([
        { ...base, publicKeyId: "stary", validFrom: "2020-01-01T00:00:00Z", usage: ["KsefTokenEncryption"] },
        { ...base, publicKeyId: "nowy", validFrom: "2025-01-01T00:00:00Z", usage: ["KsefTokenEncryption"] },
        { ...base, publicKeyId: "inny", validFrom: "2026-01-01T00:00:00Z", usage: ["SymmetricKeyEncryption"] },
      ]);
    }
    if (path === "/auth/challenge") return jsonResponse({ challenge: "wyzwanie", timestampMs: 1766500000123 });
    if (path === "/auth/ksef-token") return jsonResponse({ referenceNumber: "ref-1", authenticationToken: { token: "auth" } }, 202);
    if (path === "/auth/rev2/ref-1") {
      assert.equal(bearer, "Bearer auth");
      const code = statuses[Math.min(polls++, statuses.length - 1)];
      return jsonResponse({ status: { code, description: "x", details } });
    }
    if (path === "/auth/token/redeem") return jsonResponse({ accessToken: { token: "access" }, refreshToken: { token: "r" } });
    if (path === "/auth/sessions/current") return new Response(null, { status: 204 });
    assert.equal(bearer, "Bearer access");
    if (path.startsWith("/invoices/query/metadata")) {
      if (failQuery) return failQuery();
      const page = Number(new URL(url).searchParams.get("pageOffset"));
      return jsonResponse({
        hasMore: page < invoices.length - 1,
        isTruncated: false,
        permanentStorageHwmDate: "2026-12-23T09:59:00Z",
        invoices: invoices[page] ?? [],
      });
    }
    return xml(decodeURIComponent(path.split("/").pop()));
  };
  return { log, client: new KsefClient("test", NIP, { fetch: fetcher, sleep: async () => {} }) };
}

const meta = (n, more = {}) => ({
  ksefNumber: `5260250274-20261201-00000000000${n}-0${n}`,
  invoiceNumber: `FV/${n}/2026`,
  issueDate: "2026-12-01",
  acquisitionDate: "2026-12-01T10:00:00Z",
  permanentStorageDate: "2026-12-01T10:00:05Z",
  seller: { nip: "5260250274", name: "Hurtownia Smaków sp. z o.o." },
  netAmount: 100.1,
  vatAmount: 5.01,
  grossAmount: 105.11,
  currency: "PLN",
  invoiceType: "Vat",
  ...more,
});

function fakeStore(pending = []) {
  const calls = { invoices: [], progress: [], details: [] };
  return {
    calls,
    invoices: async (list) => (calls.invoices.push(...list), list.length),
    progress: async (to) => void calls.progress.push(to),
    pending: async (limit) => pending.slice(0, limit),
    details: async (id, d) => void calls.details.push([id, d]),
  };
}

test("logowanie: szyfruje token z chwilą wyzwania najnowszym kluczem i kończy sesję", async () => {
  const { client, log } = fakeKsef({ statuses: [100, 100, 200] });
  await client.login(TOKEN);
  const sent = log.find((x) => x.path === "/auth/ksef-token").body;
  assert.deepEqual(sent.contextIdentifier, { type: "Nip", value: NIP });
  assert.equal(sent.challenge, "wyzwanie");
  assert.equal(sent.publicKeyId, "nowy");
  const plain = privateDecrypt(
    { key: privateKey, padding: constants.RSA_PKCS1_OAEP_PADDING, oaepHash: "sha256" },
    Buffer.from(sent.encryptedToken, "base64"),
  ).toString();
  assert.equal(plain, `${TOKEN}|1766500000123`);
  assert.equal(log.filter((x) => x.path === "/auth/token/redeem").length, 1);
  await client.logout();
  assert.deepEqual([log.at(-1).method, log.at(-1).path, log.at(-1).bearer], ["DELETE", "/auth/sessions/current", "Bearer access"]);
});

test("odrzucony token: komunikat i czy trzeba podać nowy", async () => {
  const cases = [
    [450, ["Token unieważniony"], /unieważniony/, true],
    [450, ["Token poza okresem ważności"], /nie jest już ważny/, true],
    [450, ["Nieprawidłowy token"], /nie rozpoznał/, true],
    [450, ["Token nie może być użyty w kontekście Nip 5260250274"], /należy do innej firmy/, true],
    [450, ["Nieprawidłowe wyzwanie autoryzacyjne"], /nie powiodło się/, false],
    [450, ["Nieprawidłowy czas tokena"], /nie powiodło się/, false],
    [415, ["Brak przypisanych uprawnień"], /nie ma uprawnień do faktur/, true],
    [500, [], /nie powiodło się/, false],
  ];
  for (const [code, details, message, broken] of cases) {
    const { client } = fakeKsef({ statuses: [code], details });
    await assert.rejects(client.login(TOKEN), (e) => e instanceof KsefError && message.test(e.message) && e.broken === broken, `${code} ${details}`);
  }
});

test("błędy zapytań: brak prawa, limit, przerwa, brak sieci", async () => {
  const check = async (failQuery, message, extra) => {
    const { client } = fakeKsef({ failQuery });
    await client.login(TOKEN);
    await assert.rejects(client.purchases("2026-12-01T00:00:00Z", null, 0), (e) => {
      assert.ok(e instanceof KsefError);
      assert.match(e.message, message);
      for (const k of Object.keys(extra)) assert.equal(e[k], extra[k], k);
      return true;
    });
  };
  await check(() => jsonResponse({ reasonCode: "missing-permissions" }, 403), /przeglądanie faktur/, { broken: true });
  await check(() => jsonResponse({ status: 429 }, 429, { "Retry-After": "120" }), /ok\. 2 min/, { broken: false, wait: 120 });
  await check(() => new Response("<html>", { status: 503 }), /przerwę/, { broken: false });
  await check(() => jsonResponse({ errors: [{ code: 21183, description: "Zakres" }] }, 400), /nie przyjął zapytania: Zakres/, { code: 21183 });
  await check(() => Promise.reject(new TypeError("sieć")), /nie odpowiada/, { broken: false });
});

test("lista: kwoty w groszach, waluta, sprzedawca bez nazwy", () => {
  assert.deepEqual(invoiceMeta(meta(1)), {
    ksef_number: "5260250274-20261201-000000000001-01",
    number: "FV/1/2026",
    type: "Vat",
    issued_on: "2026-12-01",
    received_at: "2026-12-01T10:00:00Z",
    supplier: "Hurtownia Smaków sp. z o.o.",
    seller_nip: "5260250274",
    currency: "PLN",
    net_grosze: 10010,
    vat_grosze: 501,
    gross_grosze: 10511,
  });
  const euro = invoiceMeta(meta(2, { currency: "EUR", seller: { nip: "5260250274", name: null } }));
  assert.deepEqual([euro.net_grosze, euro.vat_grosze, euro.gross_grosze, euro.supplier], [null, null, 10511, "NIP 5260250274"]);
  assert.equal(invoiceMeta(meta(3, { netAmount: -20, vatAmount: -1, grossAmount: -21, invoiceType: "Kor" })).gross_grosze, -2100);
});

test("pobieranie: strony, punkt kontrolny, pytanie jako nabywca i treść faktur", async () => {
  const now = Date.parse("2026-12-23T10:00:00Z");
  const { client, log } = fakeKsef({
    invoices: [[meta(1), meta(2)], [meta(3)]],
    xml: (n) => (n === "brak" ? jsonResponse({ errors: [{ code: 21164 }] }, 400) : new Response("<Faktura><Fa><FaWiersz><P_7>Mąka</P_7></FaWiersz></Fa></Faktura>")),
  });
  await client.login(TOKEN);
  const store = fakeStore([{ id: "a", ksef_number: "1" }, { id: "b", ksef_number: "brak" }, { id: "c", ksef_number: "3" }]);
  const result = await syncPurchases(client, store, parse, null, now);
  assert.deepEqual(result, { added: 3, error: null });
  assert.deepEqual(store.calls.progress, ["2026-12-23T09:59:00Z"]);
  const queries = log.filter((x) => x.path.startsWith("/invoices/query"));
  assert.equal(queries.length, 2);
  assert.equal(queries[0].path, "/invoices/query/metadata?sortOrder=Asc&pageOffset=0&pageSize=250");
  assert.deepEqual(queries[0].body, {
    subjectType: "Subject2",
    dateRange: { dateType: "PermanentStorage", from: "2026-09-24T10:00:00.000Z", restrictToPermanentStorageHwmDate: true },
  });
  assert.deepEqual(store.calls.details, [["a", { items: [{ name: "Mąka" }] }], ["b", null], ["c", { items: [{ name: "Mąka" }] }]]);
});

test("pobieranie po długiej przerwie: okna po 90 dni aż do teraz", async () => {
  const now = Date.parse("2026-12-23T10:00:00Z");
  const { client, log } = fakeKsef();
  await client.login(TOKEN);
  const store = fakeStore();
  await syncPurchases(client, store, parse, "2026-05-01T00:00:00.000Z", now);
  const ranges = log.filter((x) => x.path.startsWith("/invoices/query")).map((x) => [x.body.dateRange.from, x.body.dateRange.to]);
  assert.deepEqual(ranges, [
    ["2026-05-01T00:00:00.000Z", "2026-07-30T00:00:00.000Z"],
    ["2026-07-30T00:00:00.000Z", "2026-10-28T00:00:00.000Z"],
    ["2026-10-28T00:00:00.000Z", undefined],
  ]);
  assert.equal(store.calls.progress.at(-1), "2026-12-23T09:59:00Z");
});

test("nic nowego (21183) i limit w trakcie pobierania treści", async () => {
  const nothing = fakeKsef({ failQuery: () => jsonResponse({ errors: [{ code: 21183 }] }, 400) });
  await nothing.client.login(TOKEN);
  assert.deepEqual(await syncPurchases(nothing.client, fakeStore(), parse, "2026-12-23T09:59:00Z"), { added: 0, error: null });

  let n = 0;
  const limited = fakeKsef({ xml: () => (++n > 2 ? jsonResponse({}, 429, { "Retry-After": "900" }) : new Response("<Faktura><Fa/></Faktura>")) });
  await limited.client.login(TOKEN);
  const store = fakeStore(Array.from({ length: 40 }, (_, i) => ({ id: `${i}`, ksef_number: `${i}` })));
  const result = await syncPurchases(limited.client, store, parse, "2026-12-20T00:00:00Z", Date.parse("2026-12-23T10:00:00Z"));
  assert.equal(result.error.wait, 900);
  assert.equal(store.calls.details.length, 2);
  assert.ok(DETAILS_PER_RUN <= 16);
});

test("treść faktury FA(3): pozycje, termin, rachunek, korekta", () => {
  const details = parse(`<?xml version="1.0" encoding="UTF-8"?>
    <tns:Faktura xmlns:tns="http://crd.gov.pl/wzor/2025/06/25/13775/"><tns:Naglowek><tns:KodFormularza kodSystemowy="FA (3)">FA</tns:KodFormularza></tns:Naglowek>
    <tns:Fa><tns:KodWaluty>PLN</tns:KodWaluty><tns:P_1>2026-12-01</tns:P_1><tns:P_2>FV/0012/2026</tns:P_2><tns:P_6>2026-11-30</tns:P_6><tns:P_15>1131.80</tns:P_15>
    <tns:RodzajFaktury>VAT</tns:RodzajFaktury>
    <tns:FaWiersz><tns:NrWierszaFa>1</tns:NrWierszaFa><tns:P_7>Mąka &quot;Caputo&quot; &amp; semolina 25 kg</tns:P_7><tns:P_8A>szt.</tns:P_8A><tns:P_8B>12.5</tns:P_8B><tns:P_9A>80.1234</tns:P_9A><tns:P_11>1001.54</tns:P_11><tns:P_12>5</tns:P_12></tns:FaWiersz>
    <tns:FaWiersz><tns:NrWierszaFa>2</tns:NrWierszaFa><tns:P_7>Woda</tns:P_7><tns:P_9B>2.46</tns:P_9B><tns:P_11A>24.60</tns:P_11A><tns:P_12>zw</tns:P_12></tns:FaWiersz>
    <tns:Platnosc><tns:TerminPlatnosci><tns:Termin>2026-12-29</tns:Termin></tns:TerminPlatnosci><tns:TerminPlatnosci><tns:Termin>2026-12-15</tns:Termin></tns:TerminPlatnosci>
    <tns:FormaPlatnosci>6</tns:FormaPlatnosci><tns:RachunekBankowy><tns:NrRB>12 1020 0000 0000 0000 0000 0001</tns:NrRB></tns:RachunekBankowy></tns:Platnosc></tns:Fa></tns:Faktura>`);
  assert.deepEqual(details, {
    items: [
      { name: 'Mąka "Caputo" & semolina 25 kg', unit: "szt.", quantity: 12.5, price: 80.1234, net_grosze: 100154, vat: "5%" },
      { name: "Woda", price: 2.46, gross_grosze: 2460, vat: "zw" },
    ],
    sold_on: "2026-11-30",
    due_on: "2026-12-15",
    payment_method: "transfer",
    bank_account: "12102000000000000000000001",
  });
});

test("treść faktury: zapłacona gotówką, termin opisem, korekta, zaliczka, inna struktura", () => {
  const paid = parse("<Faktura><Fa><P_1>2026-12-01</P_1><Platnosc><Zaplacono>1</Zaplacono><DataZaplaty>2026-12-02</DataZaplaty><FormaPlatnosci>1</FormaPlatnosci></Platnosc></Fa></Faktura>");
  assert.deepEqual(paid, { items: [], paid_on: "2026-12-02", payment_method: "cash" });
  const described = parse("<Faktura><Fa><P_1>2026-12-20</P_1><Platnosc><TerminPlatnosci><TerminOpis><Ilosc>14</Ilosc><Jednostka>Dni</Jednostka><ZdarzeniePoczatkowe>od wystawienia faktury</ZdarzeniePoczatkowe></TerminOpis></TerminPlatnosci></Platnosc></Fa></Faktura>");
  assert.equal(described.due_on, "2027-01-03");
  const correction = parse("<Faktura><Fa><P_1>2026-12-20</P_1><DaneFaKorygowanej><NrFaKorygowanej>FV/1/2026</NrFaKorygowanej></DaneFaKorygowanej><FaWiersz><P_7>Ser</P_7><P_8B>5</P_8B><StanPrzed>1</StanPrzed></FaWiersz><FaWiersz><P_7>Ser</P_7><P_8B>4</P_8B></FaWiersz></Fa></Faktura>");
  assert.equal(correction.corrects_number, "FV/1/2026");
  assert.deepEqual(correction.items, [{ name: "Ser", quantity: 5, before: true }, { name: "Ser", quantity: 4 }]);
  const advance = parse("<Faktura><Fa><Zamowienie><ZamowienieWiersz><P_7Z>Piec</P_7Z><P_8BZ>1</P_8BZ><P_12Z>23</P_12Z></ZamowienieWiersz></Zamowienie></Fa></Faktura>");
  assert.deepEqual(advance.items, [{ name: "Piec", quantity: 1, vat: "23%" }]);
  assert.deepEqual(parse("<Invoice><ID>1</ID></Invoice>"), { items: [] });
});

test("NIP: cyfra kontrolna", () => {
  assert.ok(nipOk(NIP));
  assert.ok(!nipOk("5260250275"));
  assert.ok(!nipOk("123"));
});

test("prawdziwy certyfikat Ministerstwa: klucz zgadza się z publicKeyId", { skip: !process.env.KSEF_LIVE }, async () => {
  for (const env of ["prod", "test"]) {
    const list = await (await fetch(`${KSEF_URLS[env]}/security/public-key-certificates`)).json();
    assert.ok(list.length > 0);
    for (const c of list) {
      const key = publicKeyFromCertificate(new Uint8Array(Buffer.from(c.certificate, "base64")));
      assert.equal(createHash("sha256").update(key).digest("base64"), c.publicKeyId);
    }
    assert.ok(list.some((c) => c.usage.includes("KsefTokenEncryption")));
  }
});
