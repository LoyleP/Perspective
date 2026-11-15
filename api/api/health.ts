import { apnsSelfCheck } from "../lib/apns.js";

export function GET(request: Request): Response {
  if (new URL(request.url).searchParams.has("apns")) {
    return Response.json({ name: "optique-api", ok: true, apns: apnsSelfCheck() }, { headers: { "Cache-Control": "no-store" } });
  }
  return Response.json({ name: "optique-api", ok: true });
}
