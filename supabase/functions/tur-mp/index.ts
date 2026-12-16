import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

// Aviso de Mercado Pago (config.notification_url de cada order, con ?l=<local>).
// No se confía en lo que llega: se consulta la order (o el pago, en links viejos) a Mercado Pago con el token del local.

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const MP = "https://api.mercadopago.com";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const ok = () => new Response("ok", { status: 200 });
const reintentar = (s = 500) => new Response("reintentar", { status: s });

Deno.serve(async (req) => {
  const u = new URL(req.url);
  const local = u.searchParams.get("l") || "";
  let id = u.searchParams.get("data.id") || u.searchParams.get("id") || "";
  let tipo = u.searchParams.get("type") || u.searchParams.get("topic") || "";
  if (req.method === "POST") {
    try { const b = await req.json(); id = id || String(b?.data?.id || ""); tipo = tipo || String(b?.type || b?.topic || ""); } catch { /* sin cuerpo */ }
  }
  if (!UUID.test(local)) return ok();
  const db = createClient(SB_URL, SR, { auth: { persistSession: false } });

  if (tipo === "order" && /^ORD[A-Z0-9]{10,40}$/.test(id)) {
    const { data: token } = await db.rpc("tur_mp_token", { p_local: local });
    if (!token) return ok();
    const r = await fetch(`${MP}/v1/orders/${id}`, { headers: { Authorization: `Bearer ${token}` } });
    if (!r.ok) { console.error("mercadopago order", id, r.status); return reintentar(502); }
    const o = await r.json();
    const turno = String(o.external_reference || "");
    if (!UUID.test(turno)) return ok();
    const pagado = o.status === "processed" && ["accredited", "partially_refunded"].includes(String(o.status_detail || "accredited"));
    const monto = Math.round(Number(o.total_paid_amount ?? (o.transactions?.payments || []).reduce((a: number, p: any) => a + Number(p.paid_amount ?? p.amount ?? 0), 0)) || 0);
    const { error } = await db.rpc("tur_mp_pago", { p_local: local, p_payment: String(o.id), p_turno: turno, p_monto: monto, p_estado: pagado ? "approved" : String(o.status || "") });
    if (error) { console.error("tur_mp_pago", error.message); return reintentar(); }
    return ok();
  }

  // Links armados antes del cambio a Orders (API de Preferences)
  if (tipo === "payment" && /^\d{1,20}$/.test(id)) {
    const { data: token } = await db.rpc("tur_mp_token", { p_local: local });
    if (!token) return ok();
    const r = await fetch(`${MP}/v1/payments/${id}`, { headers: { Authorization: `Bearer ${token}` } });
    if (!r.ok) { console.error("mercadopago pago", id, r.status); return reintentar(502); }
    const p = await r.json();
    const turno = String(p.external_reference || "");
    if (!UUID.test(turno) || (p.metadata?.local_id && p.metadata.local_id !== local) || p.currency_id !== "ARS") return ok();
    const { error } = await db.rpc("tur_mp_pago", { p_local: local, p_payment: String(p.id), p_turno: turno, p_monto: Math.round(Number(p.transaction_amount) || 0), p_estado: String(p.status) });
    if (error) { console.error("tur_mp_pago", error.message); return reintentar(); }
  }
  return ok();
});
