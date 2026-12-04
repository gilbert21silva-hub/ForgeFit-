# ForgeFit alert email deployment

1. Verify the ForgeFit sending domain in Resend and create a sending-only key for that domain.
2. Configure `RESEND_API_KEY`, `ALERT_EMAIL_FROM`, and `ALERT_EMAIL_WORKER_SECRET` as Supabase Edge Function secrets. Use a randomly generated worker secret. Keep both keys out of Git and chat.
3. Apply the alert email migration in the target Supabase project. Confirm the trigger tables are present.
4. Deploy `alert-email` with JWT verification disabled. The function authenticates its scheduler using the `x-forgefit-worker-secret` header and rejects calls without it. Set up a once-per-minute Supabase Cron call using Vault for the scheduler secret.
5. Start with an alert for a designated test account. Verify the email arrives, that its link opens the intended dashboard section for a signed-in user, and that retrying the same job does not duplicate it.

The outbox starts with new activity after migration. It keeps only a recipient ID and dashboard destination. Supabase resolves verified email addresses during delivery. Emails have generic copy and use Resend idempotency keys for retries.
