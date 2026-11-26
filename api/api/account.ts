import { err, json, pool } from "../lib/db.js";

// DELETE (Authorization: Bearer <Neon Auth session token>) deletes the signed-in reader's account.
// Neon Auth doesn't expose delete-user, so the account is removed from its tables directly: sessions and linked
// sign-in methods go with the user (ON DELETE CASCADE), and pending codes sent to the address are cleared too.

const TOKEN = /^[A-Za-z0-9_-]{16,128}$/;

export async function DELETE(request: Request): Promise<Response> {
  try {
    const token = (request.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "").split(".")[0];
    if (!TOKEN.test(token)) return err("unauthorized", 401);
    const client = await pool.connect();
    try {
      await client.query("BEGIN");
      const { rows } = await client.query(
        `SELECT u.id, u.email FROM neon_auth.session s JOIN neon_auth."user" u ON u.id = s."userId"
         WHERE s.token = $1 AND s."expiresAt" > now()`,
        [token]
      );
      if (rows.length === 0) {
        await client.query("ROLLBACK");
        return err("unauthorized", 401);
      }
      const { id, email } = rows[0];
      await client.query(`DELETE FROM neon_auth.verification WHERE right(identifier, length($1)) = $1`, [email]);
      await client.query(`DELETE FROM neon_auth."user" WHERE id = $1`, [id]);
      await client.query("COMMIT");
      return json({ ok: true });
    } catch (e) {
      await client.query("ROLLBACK").catch(() => {});
      throw e;
    } finally {
      client.release();
    }
  } catch (e) {
    console.error(e);
    return err("account deletion failed");
  }
}
