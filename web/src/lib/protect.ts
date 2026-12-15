/*
 * Build-time encryption of the protected guides (src/lib/guide-list.mjs).
 *
 * Each page's HTML is encrypted (AES-256-GCM) with a key made at random at every
 * build. That key is then wrapped for whoever may open the page:
 *   - the password, OPS_DOCS_PASSWORD (PBKDF2-SHA256, 310000 rounds)
 *   - each invite in src/data/invites.json that covers the page and has not
 *     expired. An invite's secret is HMAC-SHA256(password, "galaxynet-docs-invite|
 *     <id>|<expires>|<pages>"): only someone with the password can make one
 *     (scripts/docs-invite.sh), and the list itself holds no secret.
 * The browser unwraps the key with the password or the invite link's secret
 * (after the #, never sent to the server) and decrypts the page.
 * A new build makes new keys, so a removed or expired invite opens nothing new.
 */
import { createCipheriv, createHmac, pbkdf2Sync, randomBytes } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import invites from "../data/invites.json";

export interface Invite { id: string; expires: string; pages: string }
export const PBKDF2_ROUNDS = 310000;

/** OPS_DOCS_PASSWORD from the environment (the Pages workflow), else secrets/galaxynet.env. */
export function opsPassword(): string {
  if (process.env.OPS_DOCS_PASSWORD) return process.env.OPS_DOCS_PASSWORD;
  const f = resolve(process.cwd(), "..", "secrets", "galaxynet.env");
  if (!existsSync(f)) return "";
  const line = readFileSync(f, "utf8").split(/\r?\n/).find((l) => l.startsWith("OPS_DOCS_PASSWORD="));
  return line ? line.slice(18).trim().replace(/^["']|["']$/g, "") : "";
}

const b64 = (b: Buffer) => b.toString("base64");
function seal(key: Buffer, plain: Buffer, aad?: string) {
  const iv = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", key, iv);
  if (aad) c.setAAD(Buffer.from(aad));
  const data = Buffer.concat([c.update(plain), c.final(), c.getAuthTag()]); // WebCrypto: ciphertext + tag
  return { iv: b64(iv), data: b64(data) };
}

/** The secret of an invite, as in the link (base64url, 43 characters). */
export function inviteSecret(password: string, i: Invite): Buffer {
  return createHmac("sha256", password).update(`galaxynet-docs-invite|${i.id}|${i.expires}|${i.pages}`).digest();
}

export function covers(i: Invite, slug: string) {
  return i.pages === "all" || i.pages.split(",").map((s) => s.trim()).includes(slug);
}

/** The sealed page, or null when no password is set (the page is then not built). */
export function protect(html: string, slug: string, now = Date.now()) {
  const password = opsPassword();
  if (!password) return null;
  const key = randomBytes(32);
  const salt = randomBytes(16);
  const pw = seal(pbkdf2Sync(password, salt, PBKDF2_ROUNDS, 32, "sha256"), key);
  const inv = (invites as Invite[])
    .filter((i) => covers(i, slug) && Date.parse(i.expires) > now)
    .map((i) => ({ id: i.id, expires: i.expires, ...seal(inviteSecret(password, i), key, `${i.id}|${i.expires}`) }));
  return { v: 1, ...seal(key, Buffer.from(html, "utf8")), pw: { salt: b64(salt), rounds: PBKDF2_ROUNDS, ...pw }, invites: inv };
}
