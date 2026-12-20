// Seal a secret for GitHub Actions using libsodium crypto_box_seal.
// Usage: node tools/seal-secret.mjs <repo> <secretName> <plaintext>
import sodium from 'libsodium-wrappers-sumo';

const [repo, name, value] = process.argv.slice(2);
if (!repo || !name || !value) {
  console.error('usage: node tools/seal-secret.mjs <repo> <secretName> <plaintext>');
  process.exit(1);
}
const token = process.env.GH_TOKEN;
if (!token) { console.error('GH_TOKEN missing'); process.exit(1); }

await sodium.ready;
const res = await fetch(`https://api.github.com/repos/${repo}/actions/secrets/public-key`, {
  headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json' },
});
if (!res.ok) { console.error('public-key fetch failed', res.status, await res.text()); process.exit(1); }
const { key_id, key } = await res.json();
const pk = sodium.from_base64(key, sodium.base64_variants.ORIGINAL);
const sealed = sodium.crypto_box_seal(sodium.from_string(value), pk);
const encrypted_value = sodium.to_base64(sealed, sodium.base64_variants.ORIGINAL);

const put = await fetch(`https://api.github.com/repos/${repo}/actions/secrets/${name}`, {
  method: 'PUT',
  headers: {
    Authorization: `Bearer ${token}`,
    Accept: 'application/vnd.github+json',
    'Content-Type': 'application/json',
  },
  body: JSON.stringify({ encrypted_value, key_id }),
});
const body = await put.text();
console.log(name, '->', put.status, body);
