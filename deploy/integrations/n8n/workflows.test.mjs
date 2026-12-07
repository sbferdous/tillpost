// Runs the exact Code-node JavaScript shipped in the workflow JSON files.
//   node --test deploy/integrations/n8n/workflows.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';

const require = createRequire(import.meta.url);
const dir = new URL('.', import.meta.url);
const codeOf = (file, node) =>
  JSON.parse(readFileSync(new URL(file, dir))).nodes.find((n) => n.name === node).parameters.jsCode;
const AsyncFunction = Object.getPrototypeOf(async () => {}).constructor;

async function runCode(js, { env, items, raw }) {
  const fn = new AsyncFunction('$env', '$input', 'require', js);
  const helpers = { getBinaryDataBuffer: async () => Buffer.from(raw ?? '', 'utf8') };
  return fn.call({ helpers }, env, { first: () => items[0], all: () => items }, require);
}

// ------------------------------------------------------------ receipt formatting
const format = codeOf('receipt_delivery.json', 'Format receipt');
const sale = {
  invoice_id: 'ACC-SINV-2026-00042', customer_name: 'Rina', customer_phone: '8801712345678', grand_total: 2400,
  discount: 0, payment_method: 'bKash', items: [{ item_name: 'Lawn Three-Piece', qty: 1, rate: 2400 }],
  shop: { name: 'Tillpost', phone: '01700000000' },
};

test('formats WhatsApp + SMS texts and skips guests', async () => {
  const env = { SMS_GATEWAY_URL: 'http://100.64.0.20:8080/', SMS_GATEWAY_USER: 'sms', SMS_GATEWAY_PASSWORD: 'pw' };
  const [r] = (await runCode(format, { env, items: [{ json: { body: sale } }] })).map((i) => i.json);
  assert.equal(r.chat_id, '8801712345678@c.us');
  assert.equal(r.sms_text, 'Tillpost Inv ACC-SINV-2026-00042 Tk2,400. 1)Lawn Three-Piece. Keep this SMS for exchange. 01700000000');
  assert.equal(r.sms_to, '+8801712345678');
  assert.equal(r.sms_url, 'http://100.64.0.20:8080/messages');
  assert.equal(r.sms_auth, 'Basic ' + Buffer.from('sms:pw').toString('base64'));
  assert.match(r.whatsapp_text, /1\. Lawn Three-Piece\n   1 × Tk 2,400 = Tk 2,400/);

  const guest = await runCode(format, { env, items: [{ json: { body: { ...sale, customer_phone: '' } } }] });
  assert.deepEqual(guest, []);
});

test('only counters with the shared secret can trigger receipts', async () => {
  const env = { TILLPOST_PAYMENT_TOKEN: 'counter-secret', SMS_GATEWAY_URL: 'http://100.64.0.20:8080' };
  const ok = await runCode(format, { env, items: [{ json: { headers: { 'x-tillpost-token': 'counter-secret' }, body: sale } }] });
  assert.equal(ok.length, 1);
  const stranger = await runCode(format, { env, items: [{ json: { headers: {}, body: sale } }] });
  assert.deepEqual(stranger, []);
});

test('receipt webhook answers only after WhatsApp/SMS went out', () => {
  const hook = JSON.parse(readFileSync(new URL('receipt_delivery.json', dir))).nodes.find((n) => n.name === 'POS sale');
  assert.equal(hook.parameters.responseMode, 'lastNode'); // SMS failure -> 500, so the counter keeps the receipt
  assert.equal(hook.parameters.responseData, 'noData'); // guest / nothing to send -> 200, no endless retries
});

test('the full WhatsApp receipt and a short, plain-letter SMS that still names each product and its sticker', async () => {
  const env = { SMS_GATEWAY_URL: 'http://100.64.0.20:8080' };
  const big = {
    customer_phone: '8801519600678', customer_name: 'rafi', cashier_name: 'Samiu', invoice_id: 'ACC-SINV-2026-00019',
    date: '20 Nov 2026', time: '09:07 PM', subtotal: 7550, discount: 0, grand_total: 7550, paid: 8000, change: 450, payment_method: 'Cash',
    shop: { name: 'Tillpost- Tillpost', address: 'Market Road, Demo Town', phone: '+8801700000000', website: 'https://shop.example.com',
      return_policy: 'Exchange allowed within 7 days with this digital receipt intact.' },
    items: [
      { item_name: 'Updated Dhakai Jamdani', qty: 1, rate: 6000, amount: 6000, pieces: ['2000000157'] },
      { item_name: 'Silk Dupatta - Pink', qty: 1, rate: 900, amount: 900, pieces: [] },
      { item_name: 'Unstitched Cotton Fabric - 2.5 yd', qty: 2, rate: 325, amount: 650 },
    ],
  };
  const [r] = (await runCode(format, { env, items: [{ json: { body: big } }] })).map((i) => i.json);
  for (const want of ['*Tillpost- Tillpost*', 'https://shop.example.com', 'Date: 20 Nov 2026, 09:07 PM', 'Cashier: Samiu',
    'Sticker: 2000000157', 'Paid (Cash): Tk 8,000', 'Change: Tk 450', 'Exchange allowed within 7 days']) assert.ok(r.whatsapp_text.includes(want), want);
  assert.equal(r.sms_text, 'Tillpost Inv ACC-SINV-2026-00019 20 Nov 2026 Tk7,550. 1)Updated Dhakai Jamdani #0157 2)Silk Dupatta 3)Unstitched Cotton Fabr x2. Keep this SMS for exchange. +8801700000000');
  assert.match(r.sms_text, /^[\x20-\x7E]+$/, 'plain letters only: one Bangla letter shrinks an SMS to 70 characters');

  const many = { ...big, items: Array.from({ length: 30 }, (_, n) => ({ item_name: `Product number ${n}`, qty: 1, rate: 100, pieces: [`20000001${n}`] })) };
  const [m] = (await runCode(format, { env, items: [{ json: { body: many } }] })).map((i) => i.json);
  assert.ok(m.sms_text.length <= 306 + 12, `at most two SMS: ${m.sms_text.length}`);
  assert.match(m.sms_text, /\+\d+ more\. Keep this SMS/);
});

