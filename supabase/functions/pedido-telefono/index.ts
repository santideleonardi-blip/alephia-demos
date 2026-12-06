import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

// Asistente de pedidos de Alephia (genérico, multi-negocio).
//  GET  ?negocio=slug  -> la carta y datos del local, en texto para el asistente
//  POST {negocio, canal, pedido, modo, direccion, nombre, pago} -> registra el pedido confirmado
// La carta y los precios salen de la base (tabla productos); el total se calcula acá.

type Prod = { id: number; categoria: string; nombre: string; sinonimos: string[]; precio: number; precio_chica: number | null; disponible: boolean };
type Neg = { id: string; slug: string; nombre: string; horario: string | null; demora_envio_min: number; demora_retiro_min: number; costo_envio: number; precio_docena_empanadas: number | null; pagos: string[] };

const norm = (s: string) => " " + String(s).toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9 ]/g, " ").replace(/\s+/g, " ").trim() + " ";
const NUM: Record<string, number> = { un: 1, una: 1, uno: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7, ocho: 8, nueve: 9, diez: 10, once: 11, doce: 12 };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const plata = (n: number) => n.toLocaleString("es-AR");

function sinonimosDe(p: Prod): string[] {
  const base = [p.nombre, ...(p.sinonimos || [])].map((s) => norm(s).trim()).filter(Boolean);
  if (p.categoria === "empanada") return [...new Set([...base.flatMap((s) => ["empanadas de " + s, "empanada de " + s, "de " + s, s])])];
  return [...new Set(base)];
}

type Item = { producto_id: number; nombre: string; cantidad: number; grande: boolean; categoria: string };
function parseLinea(linea: string, syn: { p: Prod; s: string }[]): { item?: Item; agotado?: string } | null {
  const t = norm(linea).replace(/ media docena /g, " 6 ").replace(/ (una |1 )?docena /g, " 12 ");
  const m = syn.find(({ s }) => t.includes(" " + s + " ") || t.includes(" " + s + "s "));
  if (!m) return null;
  if (!m.p.disponible) return { agotado: m.p.nombre };
  const d = t.match(/ (\d{1,2}) /)?.[1];
  const w = Object.keys(NUM).find((k) => t.startsWith(" " + k + " "));
  const cantidad = Math.max(1, Math.min(48, d ? +d : w ? NUM[w] : 1));
  const esPizza = m.p.categoria === "pizza";
  const grande = !esPizza || !m.p.precio_chica || !/ (chica|chicas|chiquita|individual) /.test(t);
  const nombre = m.p.categoria === "empanada" ? "Empanada de " + m.p.nombre.toLowerCase() : m.p.nombre + (esPizza && m.p.precio_chica ? (grande ? " grande" : " chica") : "");
  return { item: { producto_id: m.p.id, nombre, cantidad, grande, categoria: m.p.categoria } };
}

function cartaTexto(n: Neg, prods: Prod[]) {
  const disp = prods.filter((p) => p.disponible);
  const linea = (p: Prod) => p.categoria === "pizza" && p.precio_chica ? `${p.nombre}: grande ${plata(p.precio)}, chica ${plata(p.precio_chica)}` : `${p.nombre}: ${plata(p.precio)}`;
  const sec = (titulo: string, cat: string, extra = "") => { const L = disp.filter((p) => p.categoria === cat); return L.length ? `${titulo}${extra}:\n` + L.map((p) => "- " + linea(p)).join("\n") : ""; };
  const agot = prods.filter((p) => !p.disponible).map((p) => p.nombre);
  return [
    `Negocio: ${n.nombre}`,
    n.horario ? `Horario: ${n.horario}` : "",
    `Demora: envío unos ${n.demora_envio_min} minutos; retiro unos ${n.demora_retiro_min} minutos.`,
    `Envío a domicilio: ${n.costo_envio ? plata(n.costo_envio) + " pesos" : "sin cargo"}.`,
    `Formas de pago: ${n.pagos.join(", ")}.`,
    "Precios en pesos.",
    sec("Pizzas", "pizza"),
    sec("Empanadas", "empanada", n.precio_docena_empanadas ? ` (la docena sale ${plata(n.precio_docena_empanadas)}, se pueden mezclar gustos)` : ""),
    sec("Otros", "otro"),
    sec("Bebidas", "bebida"),
    agot.length ? `Hoy NO hay (agotado): ${agot.join(", ")}.` : "",
    "No hay nada fuera de esta carta.",
  ].filter(Boolean).join("\n");
}

Deno.serve(async (req) => {
  const clave = Deno.env.get("ALEPHIA_CLAVE_AGENTE");
  if (!clave || req.headers.get("x-alephia-clave") !== clave) return json({ ok: false, error: "Clave incorrecta" }, 401);
  const url = new URL(req.url);
  let b: Record<string, unknown> = {};
  if (req.method === "POST") { try { b = await req.json(); } catch { return json({ ok: false, error: "No es JSON" }, 400); } }
  const slug = String(b.negocio ?? url.searchParams.get("negocio") ?? "lo-de-tano").toLowerCase().trim();
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: n } = await sb.from("negocios").select("id,slug,nombre,horario,demora_envio_min,demora_retiro_min,costo_envio,precio_docena_empanadas,pagos").eq("slug", slug).eq("activo", true).maybeSingle();
  if (!n) return json({ ok: false, error: "Negocio no encontrado" }, 404);
  const { data: prods } = await sb.from("productos").select("id,categoria,nombre,sinonimos,precio,precio_chica,disponible").eq("negocio_id", n.id).order("orden");
  const P = (prods || []) as Prod[];

  if (req.method === "GET" || url.searchParams.get("accion") === "carta" || b.accion === "carta") return json({ ok: true, carta: cartaTexto(n as Neg, P) });
  if (req.method !== "POST") return json({ ok: false, error: "Usar POST" }, 405);

  const syn = P.flatMap((p) => sinonimosDe(p).map((s) => ({ p, s }))).sort((a, c) => c.s.length - a.s.length);
  const texto = String(b.pedido ?? "").slice(0, 1000);
  const items: Item[] = []; const noEntendidas: string[] = []; const agotados: string[] = [];
  for (const linea of texto.split(/[;\n]| y (?=\d|una? )/)) {
    if (!linea.trim()) continue;
    const r = parseLinea(linea, syn);
    if (!r) { noEntendidas.push(linea.trim()); continue; }
    if (r.agotado) { agotados.push(r.agotado); continue; }
    const it = r.item!; const e = items.find((x) => x.producto_id === it.producto_id && x.grande === it.grande);
    if (e) e.cantidad += it.cantidad; else items.push(it);
  }
  if (agotados.length) return json({ ok: false, error: "Hay productos agotados", agotados });
  if (!items.length) return json({ ok: false, error: "No se entendió ningún producto de la carta", no_entendido: noEntendidas });
  const modo = /retir|busc|paso|llevar/i.test(String(b.modo ?? "")) ? "retiro" : "envio";
  const direccion = modo === "envio" ? String(b.direccion ?? "").slice(0, 200).trim() : null;
  if (modo === "envio" && !direccion) return json({ ok: false, error: "Falta la dirección para el envío" });
  const nombre = String(b.nombre ?? "").slice(0, 60).trim() || "Sin nombre";
  const pg = String(b.pago ?? "").toLowerCase();
  const pago = /transf|alias|cbu/.test(pg) ? "Transferencia" : /mercado|mp|qr/.test(pg) ? "Mercado Pago" : /tarjeta|debito|credito/.test(pg) ? "Tarjeta" : "Efectivo";
  const cn = String(b.canal ?? "").toLowerCase();
  const canal = /chat|texto|escrib/.test(cn) ? "chat" : /telefono|linea/.test(cn) ? "telefono" : "llamada";

  const precioDe = (it: Item) => { const p = P.find((x) => x.id === it.producto_id)!; return p.categoria === "pizza" && !it.grande && p.precio_chica ? p.precio_chica : p.precio; };
  const emp = items.filter((x) => x.categoria === "empanada");
  const nEmp = emp.reduce((a, x) => a + x.cantidad, 0);
  const precioEmp = emp.length ? precioDe(emp[0]) : 0;
  const totEmp = n.precio_docena_empanadas ? Math.floor(nEmp / 12) * n.precio_docena_empanadas + (nEmp % 12) * precioEmp : emp.reduce((a, x) => a + x.cantidad * precioDe(x), 0);
  const tot = items.filter((x) => x.categoria !== "empanada").reduce((a, x) => a + x.cantidad * precioDe(x), 0) + totEmp + (modo === "envio" ? n.costo_envio : 0);

  const { data, error } = await sb.from("pedidos_telefono").insert({
    negocio: n.slug, negocio_id: n.id, items, modo, direccion, nombre, pago, total: tot, pedido_texto: texto, origen: "asistente", canal,
  }).select("id").single();
  if (error) return json({ ok: false, error: "No se pudo guardar el pedido" }, 500);
  return json({ ok: true, numero_pedido: data.id, total_pesos: tot, demora_minutos: modo === "envio" ? n.demora_envio_min : n.demora_retiro_min, resumen: items.map((x) => `${x.cantidad} ${x.nombre}`).join(", "), no_entendido: noEntendidas });
});
