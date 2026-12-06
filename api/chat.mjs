import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

export default async function handler(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.method !== "POST") return res.status(405).end();
  const { ZEUS_CHAT_SESSION_SECRET: secret, ZEUS_CHAT_GATEWAY_KEY: key,
    ZEUS_CHAT_GATEWAY_URL: gateway, ZEUS_CHAT_WEB_ORIGIN: origin } = process.env;
  if (!secret || secret.length < 32 || !key || key.length < 32 || key === secret || !gateway ||
      !origin?.startsWith("https://")) return res.status(503).json({error:"ZEUS no está disponible."});
  let production;
  try { production = new URL(origin); } catch { return res.status(503).json({error:"Origen de producción inválido."}); }
  if (production.origin !== origin || production.host !== req.headers.host) {
    return res.status(403).json({error:"Abre el dominio de producción configurado."});
  }
  if (req.headers.origin !== origin || req.headers["sec-fetch-site"] === "cross-site") {
    return res.status(403).json({error:"Origen no autorizado."});
  }
  if (req.headers["content-type"]?.split(";")[0] !== "application/json") return res.status(415).end();
  const ip = req.headers["x-forwarded-for"];
  if (process.env.VERCEL !== "1" || typeof ip !== "string" || !isIP(ip)) {
    return res.status(503).json({error:"No se pudo verificar la red de la solicitud."});
  }
  res.setHeader("X-Zeus-Network-Family", "IPv" + isIP(ip));
  const probe = req.body?.probe === "status";
  if (probe && (Object.keys(req.body).length !== 1 || !req.headers["x-zeus-trial"])) return res.status(403).end();
  const body = JSON.stringify(req.body ?? null);
  if (Buffer.byteLength(body) > 24000) return res.status(413).json({error:"El mensaje es demasiado largo."});
  const mac = (category, value) => createHmac("sha256", secret).update(category + ":" + value).digest("hex");
  const cookie = req.headers.cookie?.match(/(?:^|;\s*)__Host-zeus=([a-f0-9]{32}\.\d{10})\.([a-f0-9]{64})(?:;|$)/);
  const now = Math.floor(Date.now()/1000);
  let id;
  if (cookie && Number(cookie[1].split(".")[1]) > now &&
      timingSafeEqual(Buffer.from(cookie[2]), Buffer.from(mac("session", cookie[1])))) id = cookie[1].split(".")[0];
  else {
    id = randomBytes(16).toString("hex");
    const value = id + "." + (now + 86400);
    res.setHeader("Set-Cookie", "__Host-zeus=" + value + "." + mac("session", value) +
      "; Path=/; Max-Age=86400; Secure; HttpOnly; SameSite=Strict");
  }
  const abort = new AbortController();
  res.once("close", () => abort.abort());
  try {
    const url = new URL(probe ? "/zeus-chat/status" : "/zeus-chat/chat", gateway);
    if (url.protocol !== "https:" || url.username || url.password) return res.status(503).end();
    const upstream = await fetch(url, {
      method:"POST", body, redirect:"error",
      headers:{Authorization:"Bearer "+key, "Content-Type":"application/json", "ngrok-skip-browser-warning":"1",
        "X-Zeus-Trial":req.headers["x-zeus-trial"] ?? "", "X-Zeus-Browser":id, "X-Zeus-Network":mac("network",ip)},
      signal:AbortSignal.any([abort.signal,AbortSignal.timeout(75000)])
    });
    if (upstream.status === 404) return res.status(503).json({error:"El túnel no apunta al Gateway de ZEUS Chat o está apagado."});
    if (upstream.status === 401) return res.status(503).json({error:"El Gateway rechazó la conexión interna."});
    if (upstream.status === 403) return res.status(403).json({error:"Acceso de prueba restringido."});
    if (upstream.status === 429) return res.status(429).json({error:"ZEUS está ocupado o alcanzó el límite de uso. Intenta más tarde."});
    if (!upstream.ok) return res.status(upstream.status >= 500 ? 503 : upstream.status)
      .json({error:upstream.status >= 500 ? "ZEUS está apagado o no responde." : "La solicitud no pudo procesarse."});
    if (probe) return res.status(200).json({ready:true});
    res.status(200);
    res.setHeader("Content-Type", upstream.headers.get("Content-Type") ?? "application/json");
    await pipeline(Readable.fromWeb(upstream.body),res);
  } catch {
    if (!res.headersSent && !res.destroyed) res.status(503).json({error:"ZEUS está apagado o no responde."});
    else if (!res.destroyed) res.end();
  }
}
