import test from 'node:test';
import assert from 'node:assert/strict';

import tunnelWorker from '../../cloudflare-tunnel/worker.js';
import edgeWorker from '../../cloudflare-edge/edge_cdn_worker.js';

const BANNED_LEGACY_RE = new RegExp(
  ['hg' + '552', 'esim' + 'matrix', 'esim-' + 'matrix', 'esim_' + 'matrix'].join('|'),
  'i',
);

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

test('cloudflare-tunnel HTML obeys V3 ui-ux-pro-max rules (no user-scalable=no, zero emoji, 4 themes, role=alert, zero alert())', async () => {
  const resp = await tunnelWorker.fetch(new Request('https://sms-kv.example.com/'), {}, {});
  assert.equal(resp.status, 200);
  const html = await resp.text();

  // Viewport must not disable zoom
  assert.ok(!html.includes('user-scalable=no'), 'must not disable user zoom');
  assert.ok(!html.includes('maximum-scale=1.0'), 'must not lock maximum-scale');

  // 4 signature themes & reduced-motion support
  for (const theme of ['tactical', 'bento', 'aurora', 'nomad']) {
    assert.ok(html.includes(`data-set-theme="${theme}"`), `missing theme switcher for ${theme}`);
  }
  assert.ok(html.includes('prefers-reduced-motion: reduce'));
  assert.ok(html.includes('tabular-nums'));
  assert.ok(html.includes('role="alert"'));
  assert.ok(html.includes('renderSplitKeycaps'));
  assert.ok(html.includes('tryExtractShareUrl'));

  // Zero window.alert() calls, zero emojis & zero legacy identifiers
  assert.ok(!/\balert\(/.test(html), 'must not use blocking window.alert()');
  assert.ok(!/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(html), 'must have zero structural emojis');
  assert.ok(!BANNED_LEGACY_RE.test(html), 'must have zero legacy identifiers');
});

test('cloudflare-tunnel API push + incremental poll works with zero recurring kv.list calls', async () => {
  const kv = createMockKv();
  const env = { SMS_KV: kv };
  const token = 'a'.repeat(64);
  const ts = Date.now() - 2000;

  const pushResp = await tunnelWorker.fetch(
    new Request('https://sms-kv.example.com/api/push', {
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
  const poll2 = await tunnelWorker.fetch(
    new Request(`https://sms-kv.example.com/api/poll?channel=ch_v3_test&token=${token}&since=${ts}`),
    env,
    {},
  );
  const poll2Json = await poll2.json();
  assert.equal(poll2Json.items.length, 0);
  assert.equal(kv.listCalls, callsAfterFirst, 'must make zero recurring kv.list calls');
});

test('cloudflare-edge serves HTML portal ONLY when path === / and Accept includes text/html, preserving JSON for curl & /api/health', async () => {
  // 1. curl / API client without text/html -> JSON health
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

  // 2. /api/health even with text/html -> JSON health
  const healthResp = await edgeWorker.fetch(
    new Request('https://esim-cdn.example.com/api/health', {
      headers: { Accept: 'text/html,application/xhtml+xml' },
    }),
    {},
    {},
  );
  assert.equal(healthResp.status, 200);
  assert.match(healthResp.headers.get('Content-Type') || '', /application\/json/);

  // 3. Browser GET / with Accept: text/html -> Visual Portal HTML with SVG QR encoder & 4 themes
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
});

test('cloudflare-edge isolates /roampilot/* to eSIM-RoamPilot while routing root /update_feed.json & /releases/download/* to ROOT_UPSTREAM_REPO', async () => {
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

    // 1. /roampilot/update_feed.json -> always wangskaa/eSIM-RoamPilot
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

    // 2. Root /update_feed.json -> routes to env.ROOT_UPSTREAM_REPO & rewrites to root /releases/download/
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

    // 3. Release binary assets hit their respective repos without cross-talk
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
    // 4. Default root '/' & '/api/health' belong to ROOT_UPSTREAM_REPO, while '/roampilot' belongs to eSIM-RoamPilot
    const rpPortal = await edgeWorker.fetch(
      new Request('https://esim-cdn.example.com/roampilot'),
      env,
      {},
    );
    assert.equal(rpPortal.status, 200);
    const rpHtml = await rpPortal.text();
    assert.ok(rpHtml.includes('eSIM-RoamPilot 边缘加速直装门户'));
    assert.ok(rpHtml.includes('/roampilot/update_feed.json'));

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
    assert.ok(rootHtml.includes('"/update_feed.json"'));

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
