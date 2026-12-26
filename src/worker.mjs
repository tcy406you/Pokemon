import { neon } from '@neondatabase/serverless';
import { handleRequest } from './api.mjs';
export default {
  fetch(request, env) {
    return handleRequest(request, env, async (name, args) => {
      if (!env.DATABASE_URL) throw new Error('Missing DATABASE_URL');
      const sql = neon(env.DATABASE_URL);
      // Each invocation is one PostgreSQL transaction. Values are parameterized.
      const rows = name === 'pokeca_login'
        ? await sql`select public.pokeca_login(${args.p_role}::text, ${args.p_handle}::text, ${args.p_password}::text) as value`
        : name === 'pokeca_set_password'
        ? await sql`select public.pokeca_set_password(${args.p_handle}::text, ${args.p_code}::text, ${args.p_new_password}::text) as value`
        : await sql`select public.pokeca_api(${args.p_token}::text, ${args.p_action}::text, ${JSON.stringify(args.p_data)}::jsonb) as value`;
      return rows[0].value;
    });
  }
};
