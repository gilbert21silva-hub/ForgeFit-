const config = {
  url: Deno.env.get("SUPABASE_URL"),
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  workerSecret: Deno.env.get("ALERT_EMAIL_WORKER_SECRET"),
  resendKey: Deno.env.get("RESEND_API_KEY"),
  from: Deno.env.get("ALERT_EMAIL_FROM"),
};

type AlertJob = {
  id: string;
  lease: string;
  email: string;
  audience: "client" | "professional";
  tab: string;
};

async function rpc(name: string, args: Record<string, string | boolean>) {
  return fetch(config.url + "/rest/v1/rpc/" + name, {
    method: "POST",
    headers: {
      apikey: config.serviceKey!,
      Authorization: "Bearer " + config.serviceKey,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
    signal: AbortSignal.timeout(10_000),
  });
}

async function sendAlert(job: AlertJob) {
  const dashboard = job.audience === "professional" ? "professional-dashboard" : "dashboard";
  const url = new URL("https://forgefityou.com/" + dashboard);
  url.searchParams.set("tab", job.tab);

  try {
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: "Bearer " + config.resendKey,
        "Content-Type": "application/json",
        "Idempotency-Key": "forgefit-alert/" + job.id,
      },
      body: JSON.stringify({
        from: config.from,
        to: [job.email],
        subject: "You have a new ForgeFit alert",
        text: "Sign in to ForgeFit to view your latest update.\n\n" + url.href,
      }),
      signal: AbortSignal.timeout(10_000),
    });
    return response.ok;
  } catch {
    return false;
  }
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  if (!config.workerSecret || request.headers.get("x-forgefit-worker-secret") !== config.workerSecret) {
    return new Response(null, { status: 401 });
  }
  if (!config.url || !config.serviceKey || !config.resendKey || !config.from) {
    return Response.json({ error: "Email delivery is not configured." }, { status: 503 });
  }

  try {
    const claimed = await rpc("claim_alert_emails", {});
    if (!claimed.ok) throw new Error("Queue unavailable");
    const jobs: AlertJob[] = await claimed.json();
    let sent = 0;
    for (const job of jobs) {
      const accepted = await sendAlert(job);
      const saved = await rpc("complete_alert_email", {
        job_id: job.id,
        job_lease: job.lease,
        accepted,
      });
      if (!saved.ok) throw new Error("Queue update failed");
      if (accepted) sent++;
      if (jobs.length > 1) await new Promise(resolve => setTimeout(resolve, 250));
    }
    return Response.json({ claimed: jobs.length, sent, retry: jobs.length - sent });
  } catch {
    return Response.json({ error: "Could not process the alert queue." }, { status: 502 });
  }
});
