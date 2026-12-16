import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

// Seña / pago de un turno con Mercado Pago (Checkout Pro, API de Orders).
//  POST {codigo}                 -> link de la seña del cliente (turno "pendiente")
//  POST {codigo, verificar:true} -> consulta la order a Mercado Pago y registra el pago si ya está acreditado
//  POST {turno, monto}           -> la dueña pide una seña o el pago (con su sesión en Authorization)
// La plata va a la cuenta de Mercado Pago del local; el aviso de pago llega a la función tur-mp.

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SR = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const SITIO = "https://www.alephia.dev";
const MP = "https://api.mercadopago.com";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const UUID = /^[0-9a-f-]{36}$/;
const pesos = (n: unknown) => (Math.round(Number(n) * 100) / 100).toFixed(2);

// Registra el pago de una order ya consultada a Mercado Pago (lo usan esta función y tur-mp)
async function registrar(db: ReturnType<typeof createClient>, local: string, o: Record<string, any>) {
  const turno = String(o.external_reference || "");
  if (!UUID.test(turno)) return false;
  const pagado = o.status === "processed" && ["accredited", "partially_refunded"].includes(String(o.status_detail || "accredited"));
  const monto = Math.round(Number(o.total_paid_amount ?? (o.transactions?.payments || []).reduce((a: number, p: any) => a + Number(p.paid_amount ?? p.amount ?? 0), 0)) || 0);
  const { error } = await db.rpc("tur_mp_pago", { p_local: local, p_payment: String(o.id), p_turno: turno, p_monto: monto, p_estado: pagado ? "approved" : String(o.status || "") });
  if (error) throw new Error(error.message);
  return pagado;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return json({ error: "Pedido inválido" }, 400); }
  const db = createClient(SB_URL, SR, { auth: { persistSession: false } });

  // --- Verificar si ya pagó (respaldo por si el aviso de Mercado Pago tarda) ---
  if (b.verificar === true && typeof b.codigo === "string") {
    if (!/^[a-f0-9]{32}$/.test(b.codigo)) return json({ error: "No encontramos ese turno" }, 400);
    const r = await db.rpc("tur_mp_verificar", { p_codigo: b.codigo });
    if (r.error || !r.data || r.data.error) return json({ pagado: false });
    if (r.data.listo) return json({ pagado: true });
    const o = await fetch(`${MP}/v1/orders/${r.data.orden}`, { headers: { Authorization: `Bearer ${r.data.token}` } });
    if (!o.ok) return json({ pagado: false });
    try { return json({ pagado: await registrar(db, String(r.data.local_id), await o.json()) }); }
    catch (e) { console.error("verificar", (e as Error).message); return json({ pagado: false }); }
  }

  // --- Armar el link de pago ---
  let d: Record<string, unknown>, volver: string, titulo: string, minutos: number;
  if (typeof b.codigo === "string") {
    if (!/^[a-f0-9]{32}$/.test(b.codigo)) return json({ error: "No encontramos ese turno" }, 400);
    const r = await db.rpc("tur_mp_cliente", { p_codigo: b.codigo });
    if (r.error || !r.data || r.data.error) return json({ error: r.data?.error || "No se pudo preparar el pago" }, 400);
    d = r.data; volver = `${SITIO}/turnos/${d.slug}#t=${b.codigo}`; titulo = `Seña · ${d.servicio}`;
    minutos = Math.ceil((new Date(String(d.vence)).getTime() - Date.now()) / 60000);
  } else {
    const tok = (req.headers.get("authorization") || "").replace(/^Bearer /i, "");
    const { data: u } = await db.auth.getUser(tok);
    if (!u?.user) return json({ error: "Entrá de nuevo al panel" }, 401);
    if (typeof b.turno !== "string" || !UUID.test(b.turno)) return json({ error: "Turno inválido" }, 400);
    const monto = Math.round(Number(b.monto) || 0);
    const r = await db.rpc("tur_mp_dueno", { p_user: u.user.id, p_turno: b.turno, p_monto: monto });
    if (r.error || !r.data || r.data.error) return json({ error: r.data?.error || "No se pudo preparar el pago" }, 400);
    d = r.data; volver = `${SITIO}/turnos/${d.slug}`; titulo = `${d.local} · ${d.servicio}`; minutos = 3 * 24 * 60;
  }
  minutos = Math.max(5, minutos);

  const token = String(d.token);
  const order = {
    type: "online",
    processing_mode: "manual",
    total_amount: pesos(d.monto),
    external_reference: String(d.turno_id),
    expiration_time: minutos >= 1440 ? `P${Math.floor(minutos / 1440)}D` : `PT${minutos}M`,
    description: titulo.slice(0, 150),
    items: [{ title: titulo.slice(0, 150), unit_price: pesos(d.monto), quantity: 1, external_code: String(d.turno_id) }],
    config: {
      notification_url: `${SB_URL}/functions/v1/tur-mp?l=${d.local_id}`,
      online: { success_url: volver, failure_url: volver, pending_url: volver, auto_return: "approved" },
    },
  };
  const mp = await fetch(`${MP}/v1/orders`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json", accept: "application/json", "X-Idempotency-Key": crypto.randomUUID() },
    body: JSON.stringify(order),
  });
  const p = await mp.json().catch(() => ({}));
  if (!mp.ok || !p.checkout_url) {
    console.error("mercadopago", mp.status, JSON.stringify(p).slice(0, 400));
    return json({ error: mp.status === 401 || mp.status === 403 ? "El Mercado Pago del local no está bien conectado: avisale a Alephia" : "Mercado Pago no respondió. Probá de nuevo en un rato." }, 502);
  }
  if (typeof p.id === "string") await db.rpc("tur_mp_orden", { p_turno: String(d.turno_id), p_orden: p.id });
  return json({ url: p.checkout_url });
});
