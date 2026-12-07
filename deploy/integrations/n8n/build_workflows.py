"""Regenerates the n8n workflow JSON from code/*.js. Run after editing them: python3 deploy/integrations/n8n/build_workflows.py"""
import json, os, uuid
OUT = os.path.dirname(os.path.abspath(__file__))
src = lambda f: open(os.path.join(OUT, "code", f)).read()
_n = [0]
def nid():
    _n[0] += 1
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"tillpost-n8n-{_n[0]}"))
def http(name, pos, method, url, json_body=None, headers=None, on_error=None, timeout=8000):
    p = {"method": method, "url": url, "options": {"timeout": timeout}}
    if headers:
        p["sendHeaders"] = True
        p["headerParameters"] = {"parameters": [{"name": k, "value": v} for k, v in headers.items()]}
    if json_body is not None:
        p["sendBody"] = True; p["specifyBody"] = "json"; p["jsonBody"] = json_body
    n = {"parameters": p, "id": nid(), "name": name, "type": "n8n-nodes-base.httpRequest", "typeVersion": 4.2, "position": pos}
    if on_error: n["onError"] = on_error
    return n
def code(name, pos, js, mode="runOnceForAllItems"):
    p = {"jsCode": js}
    if mode != "runOnceForAllItems": p["mode"] = mode
    return {"parameters": p, "id": nid(), "name": name, "type": "n8n-nodes-base.code", "typeVersion": 2, "position": pos}
def webhook(name, path, raw=False, mode="onReceived"):
    p = {"httpMethod": "POST", "path": path, "responseMode": mode, "options": {"rawBody": True} if raw else {}}
    if mode == "lastNode": p["responseData"] = "noData"  # 200 also when nothing was sent (guest, wrong secret)
    return {"parameters": p,
            "id": nid(), "name": name, "type": "n8n-nodes-base.webhook", "typeVersion": 2, "position": [0, 0], "webhookId": nid()}
def iff(name, pos, left):
    return {"parameters": {"conditions": {"options": {"caseSensitive": True, "leftValue": "", "typeValidation": "loose"},
            "conditions": [{"id": nid(), "leftValue": left, "rightValue": "", "operator": {"type": "boolean", "operation": "true", "singleValue": True}}],
            "combinator": "and"}, "options": {}},
            "id": nid(), "name": name, "type": "n8n-nodes-base.if", "typeVersion": 2, "position": pos}
def link(*outs):  # outs: list per output index of target names
    return {"main": [[{"node": t, "type": "main", "index": 0} for t in o] for o in outs]}

# ---------------- receipt waterfall: WhatsApp first, SMS when not on WhatsApp or WAHA fails
F = "$('Format receipt').item.json"
receipt = {
  "name": "Tillpost Receipt Delivery (WhatsApp -> SMS)",
  "nodes": [
    # Answers after WhatsApp/SMS went out (an SMS failure answers 500), so counters keep and retry undelivered receipts.
    webhook("POS sale", "tillpost-receipt", mode="lastNode"),
    code("Format receipt", [220, 0], src("format_receipt.js")),
    http("WhatsApp check", [440, 0], "GET",
         "=http://whatsapp-api:3000/api/contacts/check-exists?session=default&phone={{ $json.phone }}", on_error="continueErrorOutput"),
    iff("On WhatsApp?", [660, -80], "={{ $json.numberExists === true }}"),
    http("Send WhatsApp", [880, -160], "POST", "http://whatsapp-api:3000/api/sendText",
         json_body=f"={{{{ JSON.stringify({{ session: 'default', chatId: {F}.chat_id, text: {F}.whatsapp_text }}) }}}}",
         on_error="continueErrorOutput"),
    http("Send SMS (phone gateway)", [1100, 80], "POST", f"={{{{ {F}.sms_url }}}}",
         headers={"Authorization": f"={{{{ {F}.sms_auth }}}}"},
         json_body=f"={{{{ JSON.stringify({{ textMessage: {{ text: {F}.sms_text }}, phoneNumbers: [{F}.sms_to] }}) }}}}"),
  ],
  "connections": {
    "POS sale": link(["Format receipt"]),
    "Format receipt": link(["WhatsApp check"]),
    "WhatsApp check": link(["On WhatsApp?"], ["Send SMS (phone gateway)"]),
    "On WhatsApp?": link(["Send WhatsApp"], ["Send SMS (phone gateway)"]),
    "Send WhatsApp": link([], ["Send SMS (phone gateway)"]),
  },
  "settings": {"executionOrder": "v1"},
  "active": False,
}
for fname, wf, wid in [("receipt_delivery.json", receipt, "fwReceiptDelivery1")]:
    wf["id"] = wid  # fixed ids so re-imports update instead of duplicating
    json.dump(wf, open(f"{OUT}/{fname}", "w"), indent=2, ensure_ascii=False)
    print("wrote", fname)
