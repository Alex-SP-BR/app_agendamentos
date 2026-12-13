import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function base64Url(value: Uint8Array) {
  return btoa(String.fromCharCode(...value))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

async function googleAccessToken() {
  const raw = Deno.env.get("GOOGLE_SERVICE_ACCOUNT_JSON");
  if (!raw) throw new Error("GOOGLE_SERVICE_ACCOUNT_JSON nao configurado");

  const account = JSON.parse(raw);
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(
    new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })),
  );
  const payload = base64Url(
    new TextEncoder().encode(
      JSON.stringify({
        iss: account.client_email,
        scope:
          "https://www.googleapis.com/auth/androidpublisher",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600,
      }),
    ),
  );

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(`${header}.${payload}`),
  );
  const assertion = `${header}.${payload}.${base64Url(new Uint8Array(signature))}`;

  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!tokenResponse.ok) {
    throw new Error(`Falha OAuth Google: ${await tokenResponse.text()}`);
  }
  return (await tokenResponse.json()).access_token as string;
}

function pemToArrayBuffer(pem: string) {
  const base64 = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replaceAll("\n", "")
    .replaceAll("\r", "")
    .replaceAll(" ", "");
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

function calculateStatus(subscription: {
  expiryTimeMillis?: string;
  paymentState?: number;
  autoRenewing?: boolean;
}) {
  const expiryMillis = subscription.expiryTimeMillis
    ? Number(subscription.expiryTimeMillis)
    : null;
  if (!expiryMillis) return { status: "pending" as const, expiresAt: null };

  const expiresAt = new Date(expiryMillis).toISOString();
  if (expiryMillis <= Date.now()) {
    return { status: "expired" as const, expiresAt };
  }
  if (subscription.paymentState === 0 || subscription.paymentState === 3) {
    return { status: "pending" as const, expiresAt };
  }
  if (subscription.autoRenewing === false) {
    return { status: "canceled" as const, expiresAt };
  }
  return { status: "active" as const, expiresAt };
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return json({ error: "Metodo nao permitido" }, 405);
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );
    const body = await request.json();
    const packageName =
      Deno.env.get("GOOGLE_PLAY_PACKAGE_NAME") ??
      "com.seuapp.agendamentos.agenda_pro";
    const subscriptionId =
      body.subscriptionId ??
      Deno.env.get("GOOGLE_PLAY_SUBSCRIPTION_ID") ??
      "plano_mensal_pro";

    let purchaseToken = body.purchaseToken as string | undefined;
    let profileId: string | undefined;

    if (purchaseToken) {
      const authHeader = request.headers.get("Authorization") ?? "";
      const jwt = authHeader.replace(/^Bearer\s+/i, "");
      if (!jwt) return json({ error: "Autenticacao obrigatoria" }, 401);

      const userClient = createClient(
        Deno.env.get("SUPABASE_URL")!,
        Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
          Deno.env.get("SUPABASE_ANON_KEY")!,
        { global: { headers: { Authorization: `Bearer ${jwt}` } } },
      );
      const { data: userData, error: userError } =
        await userClient.auth.getUser();
      if (userError || !userData.user) {
        return json({ error: "Sessao invalida" }, 401);
      }
      profileId = userData.user.id;
    } else if (body.message?.data) {
      const notification = JSON.parse(
        atob(body.message.data.replaceAll("-", "+").replaceAll("_", "/")),
      );
      if (!notification.subscriptionNotification) {
        return json({ ok: true });
      }
      purchaseToken = notification.subscriptionNotification.purchaseToken;
      const mapping = await supabase
        .from("google_assinaturas")
        .select("profile_id")
        .eq("purchase_token", purchaseToken)
        .maybeSingle();
      if (mapping.error) throw mapping.error;
      profileId = mapping.data?.profile_id;
    }

    if (!purchaseToken) {
      return json({ error: "purchaseToken obrigatorio" }, 400);
    }

    const accessToken = await googleAccessToken();
    const googleResponse = await fetch(
      `https://androidpublisher.googleapis.com/androidpublisher/v3/` +
        `applications/${encodeURIComponent(packageName)}/purchases/subscriptions/` +
        `${encodeURIComponent(subscriptionId)}/tokens/${encodeURIComponent(purchaseToken)}`,
      { headers: { Authorization: `Bearer ${accessToken}` } },
    );
    if (!googleResponse.ok) {
      throw new Error(`Falha Google Play: ${await googleResponse.text()}`);
    }

    const subscription = await googleResponse.json();
    const result = calculateStatus(subscription);

    if (profileId) {
      await supabase
        .from("google_assinaturas")
        .upsert({
          profile_id: profileId,
          purchase_token: purchaseToken,
          subscription_id: subscriptionId,
          package_name: packageName,
          updated_at: new Date().toISOString(),
        }, { onConflict: "purchase_token" });

      const update = await supabase
        .from("perfis")
        .update({
          google_assinatura_status: result.status,
          google_assinatura_expira_em: result.expiresAt,
          ...(result.status === "active" ? { status_acesso: "ativo", plano_assinatura: "mensal_pro" } : {}),
        })
        .eq("id", profileId);
      if (update.error) throw update.error;
    }

    return json({
      status: result.status,
      expiresAt: result.expiresAt,
    });
  } catch (error) {
    return json({
      error: error instanceof Error ? error.message : String(error),
    }, 500);
  }
});
