// POS sale -> full WhatsApp receipt + short SMS fallback. Runs once for all items.
const out = [];
// Only counters send receipts: they carry the shared secret (this workflow can text any number).
const want = String($env.TILLPOST_PAYMENT_TOKEN || '');
for (const { json } of $input.all()) {
if (want && (json.headers || {})['x-tillpost-token'] !== want) continue;
const s = json.body || json; // Webhook items wrap the POST as { headers, body, ... }
const phone = String(s.customer_phone || '').replace(/\D/g, '');
if (!/^8801\d{9}$/.test(phone)) continue; // guest checkout or bad number: nothing to send

const tk = (v) => `Tk ${Number(v || 0).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`;
const shop = s.shop || {};
const items = s.items || [];
const amount = (i) => (i.amount != null ? i.amount : (i.rate || 0) * (i.qty || 0));
const pieces = (i) => (Array.isArray(i.pieces) ? i.pieces.filter(Boolean) : []);

// WhatsApp: the whole receipt, like the counter's, plus each item's sticker number (returns are matched by it).
const whatsapp = [
  `*${shop.name || 'Tillpost'}*`,
  shop.address || null,
  shop.phone ? `Helpline: ${shop.phone}` : null,
  shop.website || null,
  '',
  `*Invoice:* ${s.invoice_id}`,
  s.date ? `Date: ${s.date}${s.time ? `, ${s.time}` : ''}` : null,
  s.cashier_name ? `Cashier: ${s.cashier_name}` : null,
  s.customer_name ? `Customer: ${s.customer_name}` : null,
  '',
  '*Items*',
  ...items.flatMap((i, n) => [
    `${n + 1}. ${i.item_name || i.item_code}`,
    `   ${i.qty} × ${tk(i.rate)} = ${tk(amount(i))}`,
    pieces(i).length ? `   Sticker: ${pieces(i).join(', ')}` : null,
  ]),
  '',
  Number(s.subtotal) > 0 ? `Subtotal: ${tk(s.subtotal)}` : null,
  Number(s.discount) > 0 ? `Discount: -${tk(s.discount)}` : null,
  Number(s.vat) > 0 ? `VAT: ${tk(s.vat)}` : null,
  `*Total: ${tk(s.grand_total)}*`,
  Number(s.paid) > 0 ? `Paid (${s.payment_method || 'Cash'}): ${tk(s.paid)}` : `Payment: ${s.payment_method || 'Cash'}`,
  Number(s.change) > 0 ? `Change: ${tk(s.change)}` : null,
  shop.return_policy ? `\n${shop.return_policy}` : null,
  `\nThank you, ${s.customer_name || 'valued customer'}! 🌸`,
].filter((l) => l !== null && l !== undefined).join('\n');

// SMS: plain English letters only (one Bangla letter makes every SMS hold 70 characters instead of 160), at most
// two SMS long. Each item: short name + last 4 digits of its sticker, so a return is matched even without the invoice.
const ascii = (t) => String(t || '').replace(/[^\x20-\x7E]/g, '').replace(/\s+/g, ' ').trim();
const short = (i) => ascii((i.item_name || i.item_code || '').split(' - ')[0]).slice(0, 22).trim();
const tag = (i) => pieces(i).map((p) => `#${String(p).slice(-4)}`).join(',');
const head = `${ascii(shop.name).split(/[-\s]/)[0] || 'Tillpost'} Inv ${s.invoice_id}${s.date ? ` ${ascii(s.date)}` : ''} ${tk(s.grand_total).replace(' ', '')}.`;
const tail = `. Keep this SMS for exchange.${shop.phone ? ` ${ascii(shop.phone)}` : ''}`;
let body = '';
items.forEach((i, n) => {
  const part = ` ${n + 1})${short(i)}${i.qty > 1 ? ` x${i.qty}` : ''}${tag(i) ? ` ${tag(i)}` : ''}`;
  const more = ` +${items.length - n} more`;
  if (body.includes('more')) return;
  body += (head + body + part + tail).length <= 306 ? part : more;
});
const sms = head + body + tail;

// shortcut: SMS gateway credentials ride in the item (visible in n8n execution logs on this PC); move to an n8n credential if shared.
const auth = 'Basic ' + Buffer.from(`${$env.SMS_GATEWAY_USER || ''}:${$env.SMS_GATEWAY_PASSWORD || ''}`).toString('base64');

out.push({
  json: {
    phone,
    chat_id: `${phone}@c.us`,
    whatsapp_text: whatsapp,
    sms_text: sms,
    sms_to: `+${phone}`,
    sms_url: `${String($env.SMS_GATEWAY_URL || '').replace(/\/+$/, '')}/messages`, // current API (README's /message is older)
    sms_auth: auth,
  },
});
}
return out;
