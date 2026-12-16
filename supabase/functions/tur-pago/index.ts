import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

// Crea el link de pago de Mercado Pago de un turno.
//  POST {codigo}        -> seña del cliente (el turno está "pendiente")
//  POST {turno, monto}  -> la dueña pide una seña o el pago (con su sesión en Authorization)
// La plata va a la cuenta de Mercado Pago del local; el aviso de pago llega a la función tur-mp.

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const SITIO = "https://www.alephia.dev";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const UUID = /^[0-9a-f-]{36}$/;

// Fecha con la zona de Argentina, como la pide Mercado Pago: 2026-12-16T10:00:00.000-03:00
function fechaAR(d: Date) {
  const x = new Date(d.getTime() - 3 * 3600e3);
  return x.toISOString().replace("Z", "-03:00");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return json({ error: "Pedido inválido" }, 400); }
  const db = createClient(SB_URL, SR, { auth: { persistSession: false } });

  let d: Record<string, unknown>, volver: string, titulo: string, vence: Date;
  if (typeof b.codigo === "string") {
    if (!/^[a-f0-9]{32}$/.test(b.codigo)) return json({ error: "No encontramos ese turno" }, 400);
    const r = await db.rpc("tur_mp_cliente", { p_codigo: b.codigo });
    if (r.error || !r.data || r.data.error) return json({ error: r.data?.error || "No se pudo preparar el pago" }, 400);
    d = r.data; volver = `${SITIO}/turnos/${d.slug}#t=${b.codigo}`; titulo = `Seña · ${d.servicio}`; vence = new Date(String(d.vence));
  } else {
    const tok = (req.headers.get("authorization") || "").replace(/^Bearer /i, "");
    const { data: u } = await db.auth.getUser(tok);
    if (!u?.user) return json({ error: "Entrá de nuevo al panel" }, 401);
    if (typeof b.turno !== "string" || !UUID.test(b.turno)) return json({ error: "Turno inválido" }, 400);
    const monto = Math.round(Number(b.monto) || 0);
    const r = await db.rpc("tur_mp_dueno", { p_user: u.user.id, p_turno: b.turno, p_monto: monto });
    if (r.error || !r.data || r.data.error) return json({ error: r.data?.error || "No se pudo preparar el pago" }, 400);
    d = r.data; volver = `${SITIO}/turnos/${d.slug}`; titulo = `${d.local} · ${d.servicio}`; vence = new Date(Date.now() + 3 * 864e5);
  }
  if (vence.getTime() < Date.now() + 120e3) vence = new Date(Date.now() + 120e3);

  const token = String(d.token);
  const pref = {
    items: [{ id: String(d.turno_id), title: titulo.slice(0, 250), quantity: 1, currency_id: "ARS", unit_price: Number(d.monto) }],
    external_reference: String(d.turno_id),
    metadata: { local_id: String(d.local_id) },
    back_urls: { success: volver, failure: volver, pending: volver },
    auto_return: "approved",
    notification_url: `${SB_URL}/functions/v1/tur-mp?l=${d.local_id}`,
    expires: true,
    expiration_date_to: fechaAR(vence),
    statement_descriptor: String(d.local).slice(0, 22),
  };
  const mp = await fetch("https://api.mercadopago.com/checkout/preferences", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json", "X-Idempotency-Key": crypto.randomUUID() },
    body: JSON.stringify(pref),
  });
  const p = await mp.json().catch(() => ({}));
  if (!mp.ok || !p.init_point) {
    console.error("mercadopago", mp.status, JSON.stringify(p).slice(0, 300));
    return json({ error: mp.status === 401 ? "El Mercado Pago del local no está bien conectado: avisale a Alephia" : "Mercado Pago no respondió. Probá de nuevo en un rato." }, 502);
  }
  return json({ url: token.startsWith("TEST-") ? (p.sandbox_init_point || p.init_point) : p.init_point });
});
