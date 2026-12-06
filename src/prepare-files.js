// flowkeeper - Prepare files
// Cleans every workflow fetched from the n8n API and outputs one GitHub Contents API
// request per file that must be created, updated or deleted. Unchanged files are skipped
// by comparing git blob SHA-1s, so the nightly run commits nothing when nothing changed.
const cfg = $('Config').first().json;
const folder = String(cfg.folder || 'workflows').replace(/^\/+|\/+$/g, '');
const branch = cfg.githubBranch || 'main';
const keepActive = cfg.keepActive !== false;
const deleteRemoved = cfg.deleteRemoved !== false;

// --- helpers -----------------------------------------------------------------
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object') {
    const o = {};
    for (const k of Object.keys(v).sort()) o[k] = sortKeys(v[k]);
    return o;
  }
  return v;
}
function slug(s) {
  const x = String(s || '').toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 60);
  return x || 'workflow';
}
// Minimal SHA-1 (no built-in modules needed in the Code node sandbox)
function sha1(bytes) {
  const ml = bytes.length, words = [];
  const withPad = new Uint8Array(((ml + 9 + 63) >> 6) << 6);
  withPad.set(bytes); withPad[ml] = 0x80;
  const bitLen = ml * 8, dv = new DataView(withPad.buffer);
  dv.setUint32(withPad.length - 4, bitLen >>> 0); dv.setUint32(withPad.length - 8, Math.floor(bitLen / 0x100000000));
  let h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE, h3 = 0x10325476, h4 = 0xC3D2E1F0;
  const w = new Uint32Array(80);
  for (let off = 0; off < withPad.length; off += 64) {
    for (let i = 0; i < 16; i++) w[i] = dv.getUint32(off + i * 4);
    for (let i = 16; i < 80; i++) { const t = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]; w[i] = (t << 1) | (t >>> 31); }
    let a = h0, b = h1, c = h2, d = h3, e = h4;
    for (let i = 0; i < 80; i++) {
      let f, k;
      if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
      else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
      else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
      else { f = b ^ c ^ d; k = 0xCA62C1D6; }
      const t = (((a << 5) | (a >>> 27)) + f + e + k + w[i]) >>> 0;
      e = d; d = c; c = (b << 30) | (b >>> 2); b = a; a = t;
    }
    h0 = (h0 + a) >>> 0; h1 = (h1 + b) >>> 0; h2 = (h2 + c) >>> 0; h3 = (h3 + d) >>> 0; h4 = (h4 + e) >>> 0;
  }
  return [h0, h1, h2, h3, h4].map(x => x.toString(16).padStart(8, '0')).join('');
}
function gitBlobSha(buf) {
  const head = Buffer.from('blob ' + buf.length + '\0', 'utf8');
  return sha1(new Uint8Array(Buffer.concat([head, buf])));
}

// --- existing files in the repository -----------------------------------------
const existing = {};
for (const it of $('List repo folder').all()) {
  const j = it.json || {};
  if (j.type === 'file' && j.name && j.name.endsWith('.json')) existing[j.path] = j.sha;
}

// --- workflows from n8n ----------------------------------------------------------
const workflows = [];
for (const it of $('Fetch workflows').all()) {
  const j = it.json || {};
  if (Array.isArray(j.data)) workflows.push(...j.data);
  else if (j.id && j.nodes) workflows.push(j);
}

const DROP = ['staticData', 'pinData', 'shared', 'versionId', 'activeVersionId', 'activeVersion',
  'triggerCount', 'createdAt', 'updatedAt', 'meta', 'isArchived'];
const out = [], seen = new Set();
const stamp = new Date().toISOString().slice(0, 16).replace('T', ' ');

for (const wf of workflows) {
  const w = { ...wf };
  for (const k of DROP) delete w[k];
  if (!keepActive) delete w.active;
  w.tags = (w.tags || []).map(t => (t && t.name) || t);
  w.nodes = (w.nodes || []).map(n => { const c = { ...n }; delete c.credentials; return c; });
  const path = `${folder}/${slug(w.name)}--${w.id}.json`;
  seen.add(path);
  const buf = Buffer.from(JSON.stringify(sortKeys(w), null, 2) + '\n', 'utf8');
  const sha = existing[path];
  if (sha && sha === gitBlobSha(buf)) continue;           // unchanged
  const body = { message: `n8n backup ${stamp}: ${sha ? 'update' : 'add'} ${w.name}`, content: buf.toString('base64'), branch };
  if (sha) body.sha = sha;
  out.push({ json: { method: 'PUT', path, body } });
}

if (deleteRemoved && workflows.length > 0) {                // never wipe the folder on an empty API answer
  for (const [path, sha] of Object.entries(existing)) {
    if (seen.has(path)) continue;
    out.push({ json: { method: 'DELETE', path, body: { message: `n8n backup ${stamp}: remove ${path.split('/').pop()}`, sha, branch } } });
  }
}

if (out.length === 0) return [{ json: { method: 'NONE', path: '', body: {}, summary: `${workflows.length} workflows, no change` } }];
return out;
