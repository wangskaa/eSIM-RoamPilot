import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

import tunnelWorker from '../../cloudflare-tunnel/worker.js';
import edgeWorker from '../../cloudflare-edge/edge_cdn_worker.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');

const BANNED_LEGACY_RE = new RegExp(
  ['hg' + '552', 'esim' + 'matrix', 'esim-' + 'matrix', 'esim_' + 'matrix'].join('|'),
  'i',
);

function parseJsonc(raw) {
  const withoutBlockComments = raw.replace(/\/\*[\s\S]*?\*\//g, '');
  const withoutLineComments = withoutBlockComments.replace(/^\s*\/\/.*$/gm, '');
  return JSON.parse(withoutLineComments);
}

function createMockKv() {
  const store = new Map();
  let listCalls = 0;
  return {
    get listCalls() {
      return listCalls;
    },
    async get(key, type) {
      const entry = store.get(key);
      if (!entry) return null;
      return type === 'json' ? JSON.parse(entry.value) : entry.value;
    },
    async getWithMetadata(key) {
      const entry = store.get(key);
      if (!entry) return { value: null, metadata: null };
      return { value: entry.value, metadata: entry.metadata || null };
    },
    async put(key, value, opts = {}) {
      store.set(key, { value: String(value), metadata: opts.metadata || null });
    },
    async list() {
      listCalls += 1;
      return { keys: [] };
    },
  };
}

test('both wrangler.jsonc configs enforce keep_vars: true to protect dual-project cloud variables', () => {
  for (const rel of ['cloudflare-edge/wrangler.jsonc', 'cloudflare-tunnel/wrangler.jsonc']) {
    const raw = fs.readFileSync(path.join(REPO_ROOT, rel), 'utf8');
    const cfg = parseJsonc(raw);
    assert.equal(
      cfg.keep_vars,
      true,
      `${rel} MUST retain "keep_vars": true so deploying never wipes ROOT_UPSTREAM_REPO`,
    );
    assert.equal(cfg.observability?.enabled, true);
    assert.equal(cfg.observability?.traces?.enabled, true);
  }
});

test('cloudflare-tunnel HTML obeys V3 ui-ux-pro-max rules and dual-project branding isolation', async () => {
  // 1. Default without env -> eSIM-RoamPilot
  const resp = await tunnelWorker.fetch(new Request('https://sms-kv.example.com/'), {}, {});
  assert.equal(resp.status, 200);
  const html = await resp.text();

  assert.ok(!html.includes('user-scalable=no'), 'must not disable user zoom');
  assert.ok(!html.includes('maximum-scale=1.0'), 'must not lock maximum-scale');

  for (const theme of ['tactical', 'bento', 'aurora', 'nomad']) {
    assert.ok(html.includes(`data-set-theme="${theme}"`), `missing theme switcher for ${theme}`);
  }
  assert.ok(html.includes('prefers-reduced-motion: reduce'));
  assert.ok(html.includes('tabular-nums'));
  assert.ok(html.includes('role="alert"'));
  assert.ok(html.includes('renderSplitKeycaps'));
  assert.ok(html.includes('tryExtractShareUrl'));
  assert.ok(!/\balert\(/.test(html), 'must not use blocking window.alert()');
  assert.ok(!/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(html), 'must have zero structural emojis');
  assert.ok(!BANNED_LEGACY_RE.test(html), 'must have zero legacy identifiers');

  const inlineScript = html.match(/<script>([\s\S]*?)<\/script>/)?.[1] || '';
  assert.ok(inlineScript.length > 1000, 'must contain inline dashboard script');
  assert.doesNotThrow(() => new vm.Script(inlineScript), 'inline dashboard JS must compile without SyntaxError');

  // 2. With ROOT_UPSTREAM_REPO set: '/' serves sibling brand, '/roampilot' serves eSIM-RoamPilot, HEAD works
  const dualEnv = { ROOT_UPSTREAM_REPO: 'wangskaa/other-sibling-app' };
  const rootHtml = await (
    await tunnelWorker.fetch(new Request('https://sms-kv.example.com/'), dualEnv, {})
  ).text();
  assert.ok(rootHtml.includes('<title>other-sibling-app 零知识接码中枢</title>'));
  assert.ok(rootHtml.includes('切换至 eSIM-RoamPilot'));

  const rpHtml = await (
    await tunnelWorker.fetch(new Request('https://sms-kv.example.com/roampilot'), dualEnv, {})
  ).text();
  assert.ok(rpHtml.includes('<title>eSIM-RoamPilot 零知识接码中枢</title>'));
  assert.ok(rpHtml.includes('切换至 other-sibling-app'));

  const headRp = await tunnelWorker.fetch(
    new Request('https://sms-kv.example.com/roampilot', { method: 'HEAD' }),
    dualEnv,
    {},
  );
  assert.equal(headRp.status, 200);
});

test('cloudflare-tunnel API push + incremental poll works on both /api/* and /roampilot/api/* with zero recurring kv.list calls', async () => {
  const kv = createMockKv();
  const env = { SMS_KV: kv, ROOT_UPSTREAM_REPO: 'wangskaa/other-sibling-app' };
  const token = 'a'.repeat(64);
  const ts = Date.now() - 2000;

  // Push via /roampilot/api/push
  const pushResp = await tunnelWorker.fetch(
    new Request('https://sms-kv.example.com/roampilot/api/push', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Channel-Id': 'ch_v3_test',
        'X-Channel-Token': token,
      },
      body: JSON.stringify({ id: 'm1', iv: 'aXYxMjM0NTY=', ciphertext: 'Y2lwaGVy', timestamp: ts }),
    }),
    env,
    {},
  );
  assert.equal(pushResp.status, 200);

  // Poll via root /api/poll
  const pollResp = await tunnelWorker.fetch(
    new Request(`https://sms-kv.example.com/api/poll?channel=ch_v3_test&token=${token}`),
    env,
    {},
  );
  assert.equal(pollResp.status, 200);
  const pollJson = await pollResp.json();
  assert.equal(pollJson.items.length, 1);
  assert.equal(pollJson.items[0].id, 'm1');

  const callsAfterFirst = kv.listCalls;
  // Poll via /roampilot/api/poll
  const poll2 = await tunnelWorker.fetch(
    new Request(`https://sms-kv.example.com/roampilot/api/poll?channel=ch_v3_test&token=${token}&since=${ts}`),
    env,
    {},
  );
  const poll2Json = await poll2.json();
  assert.equal(poll2Json.items.length, 0);
  assert.equal(kv.listCalls, callsAfterFirst, 'must make zero recurring kv.list calls');

  // SSE /api/stream & /roampilot/api/stream must succeed with header auth and include CORS headers
  const ac = new AbortController();
  const streamResp = await tunnelWorker.fetch(
    new Request('https://sms-kv.example.com/roampilot/api/stream?channel=ch_v3_test', {
      headers: { 'X-Channel-Token': token },
      signal: ac.signal,
    }),
    env,
    {},
  );
  assert.equal(streamResp.status, 200);
  assert.equal(streamResp.headers.get('Access-Control-Allow-Origin'), '*');
  assert.ok(streamResp.headers.get('Access-Control-Allow-Headers')?.includes('X-Channel-Token'));
  ac.abort();

  // Unauthorized /api/stream must return 400/403 with CORS headers (never 500 ReferenceError)
  const unauthStream = await tunnelWorker.fetch(
    new Request('https://sms-kv.example.com/api/stream?channel=ch_v3_test'),
    env,
    {},
  );
  assert.equal(unauthStream.status, 400);
  assert.equal(unauthStream.headers.get('Access-Control-Allow-Origin'), '*');
});

test('cloudflare-edge serves HTML portal ONLY when path === / and Accept includes text/html, preserving JSON for curl & /api/health', async () => {
  const apiRoot = await edgeWorker.fetch(
    new Request('https://esim-cdn.example.com/', { headers: { Accept: '*/*' } }),
    {},
    {},
  );
  assert.equal(apiRoot.status, 200);
  assert.match(apiRoot.headers.get('Content-Type') || '', /application\/json/);
  const apiJson = await apiRoot.json();
  assert.equal(apiJson.status, 'ok');
  assert.equal(apiJson.service, 'esim-roampilot-cdn');

  const healthResp = await edgeWorker.fetch(
    new Request('https://esim-cdn.example.com/api/health', {
      headers: { Accept: 'text/html,application/xhtml+xml' },
    }),
    {},
    {},
  );
  assert.equal(healthResp.status, 200);
  assert.match(healthResp.headers.get('Content-Type') || '', /application\/json/);

  const htmlResp = await edgeWorker.fetch(
    new Request('https://esim-cdn.example.com/', {
      headers: { Accept: 'text/html,application/xhtml+xml' },
    }),
    {},
    {},
  );
  assert.equal(htmlResp.status, 200);
  assert.match(htmlResp.headers.get('Content-Type') || '', /text\/html/);
  const html = await htmlResp.text();
  assert.ok(!html.includes('user-scalable=no'));
  assert.ok(html.includes('renderQrSvg'));
  assert.ok(html.includes('C47350C7BA682B34A3E584A0D58463EA42B1AD73'));
  assert.ok(!/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(html), 'must have zero structural emojis');
  assert.ok(!BANNED_LEGACY_RE.test(html));

  const edgeInlineScript = html.match(/<script>([\s\S]*?)<\/script>/)?.[1] || '';
  assert.ok(edgeInlineScript.length > 500, 'must contain inline portal script');
  assert.doesNotThrow(() => new vm.Script(edgeInlineScript), 'inline portal JS must compile without SyntaxError');
});

test('cloudflare-edge isolates /roampilot/* (GET+HEAD, self QR, health probe) while routing root to ROOT_UPSTREAM_REPO', async () => {
  const originalFetch = globalThis.fetch;
  const seenUpstreams = [];
  globalThis.fetch = async (input) => {
    const urlStr = typeof input === 'string' ? input : input.url;
    seenUpstreams.push(urlStr);
    if (urlStr.endsWith('/update_feed.json')) {
      const repoMatch = /^https:\/\/github\.com\/([^/]+\/[^/]+)\//.exec(urlStr);
      const slug = repoMatch ? repoMatch[1] : 'unknown/repo';
      return new Response(
        JSON.stringify({
          android: {
            multi: [
              {
                version: '2.0.0',
                download_url: `https://github.com/${slug}/releases/download/v2.0.0/app.apk`,
              },
            ],
          },
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    return new Response('APK_BYTES', {
      status: 200,
      headers: { 'Content-Type': 'application/vnd.android.package-archive' },
    });
  };

  try {
    const env = { ROOT_UPSTREAM_REPO: 'wangskaa/other-sibling-app' };

    const rpFeedResp = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/roampilot/update_feed.json'),
      env,
      {},
    );
    assert.equal(rpFeedResp.status, 200);
    const rpFeed = await rpFeedResp.json();
    assert.equal(
      rpFeed.android.multi[0].download_url,
      'https://esim-cdn.example.com/roampilot/releases/download/v2.0.0/app.apk',
    );

    const rootFeedResp = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/update_feed.json'),
      env,
      {},
    );
    assert.equal(rootFeedResp.status, 200);
    const rootFeed = await rootFeedResp.json();
    assert.equal(
      rootFeed.android.multi[0].download_url,
      'https://esim-cdn.example.com/releases/download/v2.0.0/app.apk',
    );

    await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/roampilot/releases/download/v1.0.0/roam.apk'),
      env,
      {},
    );
    await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/releases/download/v2.0.0/sibling.apk'),
      env,
      {},
    );

    assert.deepEqual(seenUpstreams, [
      'https://github.com/wangskaa/eSIM-RoamPilot/releases/download/update-feed/update_feed.json',
      'https://github.com/wangskaa/other-sibling-app/releases/download/update-feed/update_feed.json',
      'https://github.com/wangskaa/eSIM-RoamPilot/releases/download/v1.0.0/roam.apk',
      'https://github.com/wangskaa/other-sibling-app/releases/download/v2.0.0/sibling.apk',
    ]);

    // GET & HEAD on /roampilot
    const rpHead = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/roampilot', { method: 'HEAD' }),
      env,
      {},
    );
    assert.equal(rpHead.status, 200);
    assert.match(rpHead.headers.get('Content-Type') || '', /text\/html/);

    const rpPortal = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/roampilot'),
      env,
      {},
    );
    assert.equal(rpPortal.status, 200);
    const rpHtml = await rpPortal.text();
    assert.ok(rpHtml.includes('eSIM-RoamPilot 边缘加速直装门户'));
    assert.ok(rpHtml.includes('PORTAL_SELF_URL = "https://esim-cdn.example.com/roampilot"'));
    assert.ok(rpHtml.includes('PORTAL_HEALTH_PATH = "/roampilot/api/health"'));
    assert.ok(rpHtml.includes('切换至 other-sibling-app'));

    const rootPortal = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/', {
        headers: { Accept: 'text/html,application/xhtml+xml' },
      }),
      env,
      {},
    );
    assert.equal(rootPortal.status, 200);
    const rootHtml = await rootPortal.text();
    assert.ok(rootHtml.includes('other-sibling-app 边缘加速直装门户'));
    assert.ok(rootHtml.includes('PORTAL_HEALTH_PATH = "/api/health"'));
    assert.ok(rootHtml.includes('切换至 eSIM-RoamPilot'));

    const rootHealth = await (
      await edgeWorker.fetch(new Request('https://esim-cdn.example.com/api/health'), env, {})
    ).json();
    assert.equal(rootHealth.service, 'other-sibling-app-cdn');

    const rpHealth = await (
      await edgeWorker.fetch(
        new Request('https://esim-cdn.example.com/roampilot/api/health'),
        env,
        {},
      )
    ).json();
    assert.equal(rpHealth.service, 'esim-roampilot-cdn');
  } finally {
    globalThis.fetch = originalFetch;
  }
});
