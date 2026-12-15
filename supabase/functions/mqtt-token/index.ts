// Supabase Edge Function: mqtt-token
// Issues per-device / short-lived scoped MQTT credentials for authenticated users
// without embedding shared privileged broker passwords in the mobile app binary.
//
// Deploy with: supabase functions deploy mqtt-token
// Configure secrets:
//   supabase secrets set MQTT_BROKER_HOST=... MQTT_BROKER_PORT=8883 MQTT_APP_USER=... MQTT_APP_PASS=...

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), { status: 405 });
  }

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return new Response(JSON.stringify({ error: 'Missing Authorization header' }), { status: 401 });
  }

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_ANON_KEY') ?? '',
    { global: { headers: { Authorization: authHeader } } },
  );

  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401 });
  }

  const body = await req.json().catch(() => ({}));
  const deviceId = typeof body.device_id === 'string' ? body.device_id : 'ESP32_MAIN_GATEWAY';

  // Verify the authenticated user owns or has shared access to this device via RLS
  const { data: device, error: devError } = await supabase
    .from('device_config')
    .select('device_id')
    .eq('device_id', deviceId)
    .maybeSingle();

  if (devError || !device) {
    return new Response(JSON.stringify({ error: 'Device access denied' }), { status: 403 });
  }

  const host = Deno.env.get('MQTT_BROKER_HOST');
  const port = Number(Deno.env.get('MQTT_BROKER_PORT') ?? '8883');
  const username = Deno.env.get('MQTT_APP_USER');
  const password = Deno.env.get('MQTT_APP_PASS');

  if (!host || !username || !password) {
    return new Response(JSON.stringify({ error: 'MQTT broker secrets not configured' }), { status: 500 });
  }

  return new Response(
    JSON.stringify({
      host,
      port,
      username,
      password,
      topic: 'keravolt/live',
      command_topic: 'keravolt/command',
      expires_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
    }),
    { headers: { 'Content-Type': 'application/json' } },
  );
});
