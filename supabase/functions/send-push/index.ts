// supabase/functions/send-push/index.ts
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type Payload = {
  recipient_user_id: string;
  title: string;
  body: string;
  data?: Record<string, unknown>;
};

function json(res: unknown, status = 200) {
  return new Response(JSON.stringify(res), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

async function getGoogleAccessToken() {
  const svcJson = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON");
  if (!svcJson) throw new Error("Missing FIREBASE_SERVICE_ACCOUNT_JSON secret");

  const svc = JSON.parse(svcJson);
  const clientEmail = svc.client_email as string;
  const privateKey = (svc.private_key as string).replace(/\\n/g, "\n");
  const tokenUri = (svc.token_uri as string) || "https://oauth2.googleapis.com/token";

  const now = Math.floor(Date.now() / 1000);

  // JWT بدون مكتبات خارجية (بشكل بسيط عبر WebCrypto + RSA)
  const header = btoa(JSON.stringify({ alg: "RS256", typ: "JWT" })).replace(/=+$/g, "");
  const claim = btoa(
    JSON.stringify({
      iss: clientEmail,
      sub: clientEmail,
      aud: tokenUri,
      iat: now,
      exp: now + 3600,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
    }),
  ).replace(/=+$/g, "");

  const toSign = `${header}.${claim}`;

  const pem = privateKey
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s+/g, "");

  const keyData = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    keyData.buffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const sigBuf = await crypto.subtle.sign(
    { name: "RSASSA-PKCS1-v1_5" },
    cryptoKey,
    new TextEncoder().encode(toSign),
  );

  const sig = btoa(String.fromCharCode(...new Uint8Array(sigBuf)))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");

  const jwt = `${toSign}.${sig}`;

  const form = new URLSearchParams();
  form.set("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer");
  form.set("assertion", jwt);

  const resp = await fetch(tokenUri, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: form,
  });

  if (!resp.ok) {
    const txt = await resp.text();
    throw new Error(`Google token error: ${resp.status} ${txt}`);
  }

  const out = await resp.json();
  return out.access_token as string;
}

async function sendFcmMessage(
  accessToken: string,
  projectId: string,
  token: string,
  title: string,
  body: string,
  data: Record<string, unknown>,
) {
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

  const payload = {
    message: {
      token,
      notification: { title, body },
      data: Object.fromEntries(
        Object.entries(data ?? {}).map(([k, v]) => [k, String(v)]),
      ),
      android: {
        priority: "HIGH",
      },
    },
  };

  const resp = await fetch(url, {
    method: "POST",
    headers: {
      authorization: `Bearer ${accessToken}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  const text = await resp.text();
  if (!resp.ok) {
    throw new Error(`FCM send error: ${resp.status} ${text}`);
  }
  return text;
}

serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  try {
    const body = (await req.json()) as Payload;

    if (!body?.recipient_user_id || !body?.title || !body?.body) {
      return json({ error: "Missing recipient_user_id/title/body" }, 400);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const sb = createClient(supabaseUrl, serviceKey);

    // project id من Service Account نفسه
    const svc = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON")!);
    const firebaseProjectId = svc.project_id as string;

    const { data: tokens, error } = await sb
      .from("device_tokens")
      .select("token")
      .eq("user_id", body.recipient_user_id);

    if (error) throw error;

    const list = (tokens ?? []).map((r: any) => String(r.token)).filter(Boolean);
    if (list.length === 0) {
      return json({ ok: true, sent: 0, note: "No device tokens for user" });
    }

    const accessToken = await getGoogleAccessToken();

    const results: any[] = [];
    for (const t of list) {
      try {
        const resText = await sendFcmMessage(
          accessToken,
          firebaseProjectId,
          t,
          body.title,
          body.body,
          body.data ?? {},
        );
        results.push({ token: t, ok: true, res: resText });
      } catch (e) {
        results.push({ token: t, ok: false, error: String(e) });
      }
    }

    return json({ ok: true, sent: list.length, results });
  } catch (e) {
    return json({ ok: false, error: String(e) }, 500);
  }
});
