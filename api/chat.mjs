import { timingSafeEqual } from "node:crypto";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

export default async function handler(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.method !== "POST") return res.status(405).end();
  const { ZEUS_CHAT_ACCESS_KEY, ZEUS_CHAT_GATEWAY_KEY, ZEUS_CHAT_GATEWAY_URL } = process.env;
  if (!ZEUS_CHAT_ACCESS_KEY || ZEUS_CHAT_ACCESS_KEY.length < 32 ||
      !ZEUS_CHAT_GATEWAY_KEY || ZEUS_CHAT_GATEWAY_KEY.length < 32 ||
      ZEUS_CHAT_ACCESS_KEY === ZEUS_CHAT_GATEWAY_KEY || !ZEUS_CHAT_GATEWAY_URL) return res.status(503).end();
  const expected = Buffer.from("Bearer " + ZEUS_CHAT_ACCESS_KEY);
  const supplied = Buffer.from(req.headers.authorization ?? "");
  if (expected.length !== supplied.length || !timingSafeEqual(expected, supplied)) return res.status(401).end();
  const body = JSON.stringify(req.body ?? null);
  if (Buffer.byteLength(body) > 24000) return res.status(413).end();
  const abort = new AbortController();
  res.once("close", () => abort.abort());
  try {
    const url = new URL("/zeus-chat/chat", ZEUS_CHAT_GATEWAY_URL);
    if (url.protocol !== "https:") return res.status(503).end();
    const upstream = await fetch(url, {
      method: "POST", body, redirect: "error",
      headers: { Authorization: "Bearer " + ZEUS_CHAT_GATEWAY_KEY, "Content-Type": "application/json", "ngrok-skip-browser-warning": "1" },
      signal: AbortSignal.any([abort.signal, AbortSignal.timeout(75000)])
    });
    res.status(upstream.status);
    res.setHeader("Content-Type", upstream.headers.get("Content-Type") ?? "application/json");
    if (upstream.body) await pipeline(Readable.fromWeb(upstream.body), res);
    else res.end();
  } catch {
    if (!res.headersSent && !res.destroyed) res.status(502).json({error: "Gateway ZEUS no disponible"});
    else if (!res.destroyed) res.end();
  }
}
