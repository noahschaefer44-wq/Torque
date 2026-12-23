// Löscht genau das Konto, dessen Token mitgeschickt wurde. Eine ID aus der Anfrage wird nie benutzt.
import { createClient } from "npm:@supabase/supabase-js@2";

function secretKey(): string {
  const keys = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (keys) {
    const value = JSON.parse(keys)["default"];
    if (value) return value;
  }
  // Ältere Projekte
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!legacy) throw new Error("missing secret key");
  return legacy;
}

function reply(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply(405, { code: "method_not_allowed" });

  const token = request.headers.get("Authorization")?.match(/^Bearer\s+(\S+)$/i)?.[1];
  if (!token) return reply(401, { code: "missing_token" });

  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, secretKey(), {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Fragt den Auth-Server, prüft also Signatur, Ablauf und ob es die Person noch gibt.
    const { data, error } = await admin.auth.getUser(token);
    if (error) {
      const status = error.status ?? 500;
      return status >= 500 || status === 0 ? reply(503, { code: "auth_unavailable" }) : reply(401, { code: "invalid_token" });
    }
    if (!data.user) return reply(401, { code: "invalid_token" });

    const { error: failure } = await admin.auth.admin.deleteUser(data.user.id);
    if (failure) {
      console.error("delete failed", failure.status ?? "", failure.code ?? "");
      return reply(500, { code: "delete_failed" });
    }
    return reply(200, { deleted: true });
  } catch {
    console.error("delete-account failed");
    return reply(500, { code: "internal" });
  }
});
