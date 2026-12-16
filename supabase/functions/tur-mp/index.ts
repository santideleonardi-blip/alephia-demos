import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

// Aviso de pago de Mercado Pago (notification_url de cada link, con ?l=<local>).
// No se confía en lo que llega: se consulta el pago a la API de Mercado Pago con el token del local.

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const ok = () => new Response("ok", { status: 200 });

Deno.serve(async (req) => {
  const u = new URL(req.url);
  const local = u.searchParams.get("l") || "";
  let id = u.searchParams.get("data.id") || u.searchParams.get("id") || "";
  let tipo = u.searchParams.get("type") || u.searchParams.get("topic") || "";
  if (req.method === "POST") {
    try { const b = await req.json(); id = id || String(b?.data?.id || ""); tipo = tipo || String(b?.type || b?.topic || ""); } catch { /* sin cuerpo */ }
  }
  if (tipo !== "payment" || !/^\d{1,20}$/.test(id) || !UUID.test(local)) return ok();

  const db = createClient(SB_URL, SR, { auth: { persistSession: false } });
  const { data: token } = await db.rpc("tur_mp_token", { p_local: local });
  if (!token) return ok();
  const r = await fetch(`https://api.mercadopago.com/v1/payments/${id}`, { headers: { Authorization: `Bearer ${token}` } });
  if (!r.ok) { console.error("mercadopago pago", id, r.status); return new Response("reintentar", { status: 502 }); }
  const p = await r.json();
  const turno = String(p.external_reference || "");
  if (!UUID.test(turno) || (p.metadata?.local_id && p.metadata.local_id !== local) || p.currency_id !== "ARS") return ok();
  const { error } = await db.rpc("tur_mp_pago", { p_local: local, p_payment: String(p.id), p_turno: turno, p_monto: Math.round(Number(p.transaction_amount) || 0), p_estado: String(p.status) });
  if (error) { console.error("tur_mp_pago", error.message); return new Response("reintentar", { status: 500 }); }
  return ok();
});
