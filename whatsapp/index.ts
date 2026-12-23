import { createClient } from 'npm:@supabase/supabase-js@2';
import { handle } from './handler.js';

const keys = Deno.env.get('SUPABASE_SECRET_KEYS');
const db = createClient(
  Deno.env.get('SUPABASE_URL')!,
  keys ? JSON.parse(keys)['default'] : Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
);
// .trim(): a space copied by accident would otherwise break the check
const env = {
  verifyToken: Deno.env.get('WA_VERIFY_TOKEN')?.trim(),
  appSecret: Deno.env.get('WA_APP_SECRET')?.trim(),
};

Deno.serve((req: Request) =>
  handle(req, env, async (message: unknown) => {
    const { error } = await db.rpc('fd_wa_receive', { p: message });
    if (error) {
      console.error('save failed', error.code); // no message text or numbers in the logs
      throw new Error('save failed');
    }
  }));
