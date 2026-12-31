/**
 * Multi-Project Cloudflare Worker End-to-End Encrypted SMS Tunnel & Web Console (sms-kv.758777.xyz)
 *
 * =============================================================================
 * [IMPORTANT] DUAL-PROJECT COMPATIBILITY CONTRACT — DO NOT OVERWRITE OR REMOVE
 * 重要架构约束：本 Worker 与 SMS_KV 命名空间同时服务「原并行项目」与「eSIM-RoamPilot」两个项目！
 * 后续任何迭代或部署时，严禁破坏以下双项目兼容契约，且 wrangler.jsonc 必须保留 keep_vars: true：
 *
 * 1. API 路由双路径与存储兼容（零 kv.list 免费配额安全架构）：
 *    - 同时接受根路径 /api/{push,heartbeat,poll,stream,health}
 *      与命名空间子路径 /roampilot/api/{push,heartbeat,poll,stream,health}；
 *    - 两个项目的 App 按各自 X-Channel-Id 在 SMS_KV 中独立存储为 auth:<ch> 与 feed:<ch>，
 *      互不覆盖；且必须永久保留旧版 m2:<ch>:* / msgs:<ch> / hb:<ch> 自动单次迁移逻辑。
 *
 * 2. Web 门户双品牌与无损切换（零源码旧标识泄露）：
 *    - GET|HEAD /roampilot (或 ?app=roampilot) -> 固定渲染 eSIM-RoamPilot 品牌与「通信接码」引导；
 *    - GET|HEAD /、/legacy 及原项目短路径     -> 优先读取云端环境变量 env.ROOT_APP_NAME 或
 *      env.ROOT_UPSTREAM_REPO 渲染原项目品牌与兼容引导（未配置环境变量时默认回退 eSIM-RoamPilot）；
 *    - 顶栏提供一键切换另一项目门户入口，切换时前端自动保留 ?channel=...#key=... 本地密钥片段。
 * =============================================================================
 */

const ROAMPILOT_APP_NAME = 'eSIM-RoamPilot';
const VALID_REPO_SLUG_RE = /^[A-Za-z0-9_.-]{1,64}\/[A-Za-z0-9_.-]{1,100}$/;
const VALID_APP_NAME_RE = /^[A-Za-z0-9_.-]{2,64}$/;

function escapeHtmlServer(value) {
  return String(value).replace(/[&<>"']/g, (ch) => {
    switch (ch) {
      case '&':
        return '&amp;';
      case '<':
        return '&lt;';
      case '>':
        return '&gt;';
      case '"':
        return '&quot;';
      default:
        return '&#39;';
    }
  });
}

function resolveRootAppName(env) {
  const direct =
    env && typeof env.ROOT_APP_NAME === 'string' ? env.ROOT_APP_NAME.trim() : '';
  if (VALID_APP_NAME_RE.test(direct)) return direct;
  const repo =
    env && typeof env.ROOT_UPSTREAM_REPO === 'string' ? env.ROOT_UPSTREAM_REPO.trim() : '';
  if (VALID_REPO_SLUG_RE.test(repo)) {
    return repo.split('/')[1] || ROAMPILOT_APP_NAME;
  }
  return ROAMPILOT_APP_NAME;
}

function resolveSmsPortalTarget(url, env) {
  const rawPath = url.pathname;
  const clean = rawPath.length > 1 ? rawPath.replace(/\/+$/, '') : rawPath;
  const appParam = (url.searchParams.get('app') || '').trim().toLowerCase();
  const rootAppName = resolveRootAppName(env);
  const hasDistinctRootApp = rootAppName !== ROAMPILOT_APP_NAME;
  const rootLower = rootAppName.toLowerCase();
  const rootShort = rootLower.replace(/^esim[-_]?/, '');
  const rootAliasPath = rootShort ? `/${rootShort}` : '/legacy';

  if (clean === '/roampilot' || appParam === 'roampilot') {
    return {
      appName: ROAMPILOT_APP_NAME,
      menuGuidePath: '通信接码 → CF 加密隧道',
      siblingLabel: hasDistinctRootApp ? rootAppName : '',
      siblingPath: hasDistinctRootApp ? rootAliasPath : '',
    };
  }
  return {
    appName: rootAppName,
    menuGuidePath: hasDistinctRootApp
      ? '短信转发 / 通信接码 → CF 加密隧道'
      : '通信接码 → CF 加密隧道',
    siblingLabel: hasDistinctRootApp ? ROAMPILOT_APP_NAME : '',
    siblingPath: hasDistinctRootApp ? '/roampilot' : '',
  };
}

const AUTH_REFRESH_INTERVAL_MS = 86400 * 1000;
const MAX_STORED_MESSAGES = 35;
const MESSAGE_RETENTION_MS = 7 * 86400 * 1000;
const HEARTBEAT_RETENTION_MS = 3600 * 1000;
const AUTH_MEM_TTL_MS = 10 * 60 * 1000;
const AUTH_NEG_MEM_TTL_MS = 30 * 1000;
const FEED_CACHE_TTL_SECONDS = 20;
const FEED_MEM_TTL_MS = FEED_CACHE_TTL_SECONDS * 1000;
const KV_MIN_WRITE_INTERVAL_MS = 1050;

// Per-isolate caches & write serialization to protect Workers KV Free-tier quotas
// and KV's 1-write/sec/key burst limit.
const authMemCache = new Map();
const feedMemCache = new Map();
const channelWriteChains = new Map();
const channelLastKvPutAt = new Map();

function pruneMap(map, maxEntries = 256) {
  if (map.size <= maxEntries) return;
  const now = Date.now();
  for (const [k, v] of map.entries()) {
    if (!v || v.expiresAt <= now) map.delete(k);
  }
  while (map.size > maxEntries) {
    const oldestKey = map.keys().next().value;
    if (oldestKey === undefined) break;
    map.delete(oldestKey);
  }
}

export default {
  async fetch(request, env, ctx) {
    return handleRequest(request, env, ctx);
  },
};

async function handleRequest(request, env, ctx) {
  const kv = env && env.SMS_KV ? env.SMS_KV : null;
  const url = new URL(request.url);
  const rawPath = url.pathname;
  // Support both root `/api/*` and namespaced `/roampilot/api/*` identically
  // so either project or custom endpoint path works seamlessly.
  const apiPath = rawPath.startsWith('/roampilot/api/')
    ? rawPath.slice('/roampilot'.length)
    : rawPath;

  const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, HEAD, POST, OPTIONS',
    'Access-Control-Allow-Headers':
      'Content-Type, Authorization, X-Channel-Id, X-Channel-Token',
  };

  if (request.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  try {
    if (apiPath === '/api/push' && request.method === 'POST') {
      return await handlePush(request, kv, corsHeaders, ctx);
    }
    if (apiPath === '/api/heartbeat' && request.method === 'POST') {
      return await handleHeartbeat(request, kv, corsHeaders, ctx);
    }
    if (apiPath === '/api/poll' && request.method === 'GET') {
      return await handlePoll(request, url, kv, corsHeaders, ctx);
    }
    if (apiPath === '/api/stream' && request.method === 'GET') {
      return await handleStream(request, url, kv, corsHeaders);
    }
    if (apiPath === '/api/health' && (request.method === 'GET' || request.method === 'HEAD')) {
      const isRoamPilotHealth = rawPath.startsWith('/roampilot/');
      const appName = isRoamPilotHealth ? ROAMPILOT_APP_NAME : resolveRootAppName(env);
      const body =
        request.method === 'HEAD'
          ? null
          : JSON.stringify({
              status: 'ok',
              service: `${appName.toLowerCase()}-sms-tunnel`,
              app: appName,
              time: Date.now(),
            });
      return new Response(body, {
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'no-store',
          ...corsHeaders,
        },
      });
    }

    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return new Response(JSON.stringify({ error: 'method_not_allowed' }), {
        status: 405,
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'no-store',
          ...corsHeaders,
        },
      });
    }

    // Serve V3 Multi-Theme Web Console (CSP allows Telegram Mini App framing only)
    const portal = resolveSmsPortalTarget(url, env);
    const htmlBody = request.method === 'HEAD' ? null : renderDashboardHtml(portal);
    return new Response(htmlBody, {
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-cache, no-store',
        'X-Content-Type-Options': 'nosniff',
        'Referrer-Policy': 'no-referrer',
        'Content-Security-Policy':
          "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'self' https://web.telegram.org https://*.telegram.org; base-uri 'none'",
      },
    });
  } catch (_) {
    return new Response(JSON.stringify({ error: 'internal_error' }), {
      status: 500,
      headers: {
        'Content-Type': 'application/json',
        'Cache-Control': 'no-store',
        ...corsHeaders,
      },
    });
  }
}

// -----------------------------------------------------------------------------
// API Handlers (Zero kv.list Quota-Safe Architecture)
// -----------------------------------------------------------------------------

function constantTimeEqual(a, b) {
  const left = String(a || '').toLowerCase();
  const right = String(b || '').toLowerCase();
  if (left.length !== right.length) return false;
  let diff = 0;
  for (let i = 0; i < left.length; i++) {
    diff |= left.charCodeAt(i) ^ right.charCodeAt(i);
  }
  return diff === 0;
}

function isValidCipherField(val, maxLen) {
  return (
    typeof val === 'string' &&
    val.length >= 8 &&
    val.length <= maxLen &&
    /^[A-Za-z0-9+/=_-]+$/.test(val)
  );
}

async function verifyAuth(
  kv,
  channelId,
  token,
  { allowCreate = true, createTtlSeconds = 86400 * 30 } = {},
) {
  if (!kv) return false;
  if (!channelId || !token) return false;
  if (!/^[a-zA-Z0-9_-]{4,64}$/.test(channelId)) return false;
  if (!/^[a-fA-F0-9]{64}$/.test(token)) return false;

  const now = Date.now();
  const cachedAuth = authMemCache.get(channelId);
  if (cachedAuth && cachedAuth.expiresAt > now) {
    if (cachedAuth.token === null) {
      if (!allowCreate) return false;
    } else {
      return constantTimeEqual(cachedAuth.token, token);
    }
  }

  const authKey = `auth:${channelId}`;
  let stored = null;
  let refreshedAt = 0;
  if (typeof kv.getWithMetadata === 'function') {
    const res = await kv.getWithMetadata(authKey);
    stored = res ? res.value : null;
    refreshedAt =
      res && res.metadata && typeof res.metadata.refreshedAt === 'number'
        ? res.metadata.refreshedAt
        : 0;
  } else {
    stored = await kv.get(authKey);
  }

  if (!stored) {
    if (!allowCreate) {
      pruneMap(authMemCache);
      authMemCache.set(channelId, { token: null, expiresAt: now + AUTH_NEG_MEM_TTL_MS });
      return false;
    }
    const normalized = token.toLowerCase();
    await kv.put(authKey, normalized, {
      expirationTtl: createTtlSeconds,
      metadata: { refreshedAt: now },
    });
    pruneMap(authMemCache);
    authMemCache.set(channelId, { token: normalized, expiresAt: now + AUTH_MEM_TTL_MS });
    return true;
  }
  const matched = constantTimeEqual(stored, token);
  if (matched) {
    const normalized = String(stored).toLowerCase();
    pruneMap(authMemCache);
    authMemCache.set(channelId, { token: normalized, expiresAt: now + AUTH_MEM_TTL_MS });
    if (allowCreate && now - refreshedAt > AUTH_REFRESH_INTERVAL_MS) {
      await kv.put(authKey, normalized, {
        expirationTtl: 86400 * 30,
        metadata: { refreshedAt: now },
      });
    }
  }
  return matched;
}

async function parseJsonObject(request) {
  try {
    const parsed = await request.json();
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    return parsed;
  } catch (_) {
    return null;
  }
}

function getEdgeCache() {
  return typeof caches !== 'undefined' && caches.default ? caches.default : null;
}

function buildFeedEdgeCacheRequest(channelId) {
  return new Request(`https://sms-kv.internal/_edge_feed/v2/${encodeURIComponent(channelId)}`, {
    method: 'GET',
  });
}

function normalizeFeedDoc(raw, now = Date.now()) {
  const cutoff = now - MESSAGE_RETENTION_MS;
  const byId = new Map();
  const list = raw && Array.isArray(raw.items) ? raw.items : [];
  for (const msg of list) {
    if (!msg || typeof msg.id !== 'string' || !msg.id) continue;
    const ts = typeof msg.timestamp === 'number' && Number.isFinite(msg.timestamp) ? msg.timestamp : 0;
    if (ts > 0 && ts < cutoff) continue;
    if (!byId.has(msg.id)) byId.set(msg.id, msg);
  }
  const items = Array.from(byId.values())
    .sort((a, b) => (b.timestamp || 0) - (a.timestamp || 0))
    .slice(0, MAX_STORED_MESSAGES);

  let heartbeat = raw && raw.heartbeat && typeof raw.heartbeat === 'object' ? raw.heartbeat : null;
  if (heartbeat) {
    const hbTs = typeof heartbeat.timestamp === 'number' ? heartbeat.timestamp : 0;
    if (!hbTs || now - hbTs > HEARTBEAT_RETENTION_MS) {
      heartbeat = null;
    }
  }
  return { v: 2, items, heartbeat };
}

async function writeFeedCaches(channelId, doc, ctx) {
  const now = Date.now();
  pruneMap(feedMemCache);
  feedMemCache.set(channelId, { doc, expiresAt: now + FEED_MEM_TTL_MS });

  const edgeCache = getEdgeCache();
  if (edgeCache) {
    const cacheReq = buildFeedEdgeCacheRequest(channelId);
    const cacheResp = new Response(JSON.stringify(doc), {
      status: 200,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': `public, max-age=${FEED_CACHE_TTL_SECONDS}`,
      },
    });
    const op = edgeCache.put(cacheReq, cacheResp).catch(() => {});
    if (ctx && typeof ctx.waitUntil === 'function') {
      ctx.waitUntil(op);
    } else {
      await op;
    }
  }
}

async function loadChannelFeed(kv, channelId, ctx, { bypassCache = false } = {}) {
  const now = Date.now();
  if (!bypassCache) {
    const mem = feedMemCache.get(channelId);
    if (mem && mem.expiresAt > now) {
      return { doc: normalizeFeedDoc(mem.doc, now), source: 'MEM' };
    }
    const edgeCache = getEdgeCache();
    if (edgeCache) {
      const hit = await edgeCache.match(buildFeedEdgeCacheRequest(channelId));
      if (hit) {
        try {
          const parsed = await hit.json();
          const doc = normalizeFeedDoc(parsed, now);
          pruneMap(feedMemCache);
          feedMemCache.set(channelId, { doc, expiresAt: now + FEED_MEM_TTL_MS });
          return { doc, source: 'EDGE' };
        } catch (_) {}
      }
    }
  }

  const feedKey = `feed:${channelId}`;
  const stored = await kv.get(feedKey, 'json');
  if (stored && typeof stored === 'object' && !Array.isArray(stored)) {
    const doc = normalizeFeedDoc(stored, now);
    await writeFeedCaches(channelId, doc, ctx);
    return { doc, source: 'KV' };
  }

  const byId = new Map();
  if (typeof kv.list === 'function') {
    const listed = await kv.list({
      prefix: `m2:${channelId}:`,
      limit: MAX_STORED_MESSAGES,
    });
    const keys = listed && Array.isArray(listed.keys) ? listed.keys : [];
    for (const entry of keys) {
      let msg = entry && entry.metadata && entry.metadata.item ? entry.metadata.item : null;
      if (!msg && entry && entry.name) {
        msg = await kv.get(entry.name, 'json');
      }
      if (msg && msg.id) byId.set(msg.id, msg);
    }
  }
  const packed = await kv.get(`msgs:${channelId}`, 'json');
  if (Array.isArray(packed)) {
    for (const msg of packed) {
      if (msg && msg.id && !byId.has(msg.id)) byId.set(msg.id, msg);
    }
  }
  const legacyHb = await kv.get(`hb:${channelId}`, 'json');
  const migrated = normalizeFeedDoc(
    { items: Array.from(byId.values()), heartbeat: legacyHb },
    now,
  );
  await kv.put(feedKey, JSON.stringify(migrated), { expirationTtl: 86400 * 30 });
  await writeFeedCaches(channelId, migrated, ctx);
  return { doc: migrated, source: 'MIGRATED' };
}

function sleepMs(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function enqueueChannelWrite(channelId, task) {
  const prev = channelWriteChains.get(channelId) || Promise.resolve();
  const next = prev.catch(() => {}).then(task);
  channelWriteChains.set(channelId, next);
  next.finally(() => {
    if (channelWriteChains.get(channelId) === next) {
      channelWriteChains.delete(channelId);
    }
  });
  return next;
}

async function persistChannelFeed(kv, channelId, doc, ctx) {
  const normalized = normalizeFeedDoc(doc, Date.now());
  await writeFeedCaches(channelId, normalized, ctx);

  const lastPut = channelLastKvPutAt.get(channelId) || 0;
  const elapsed = Date.now() - lastPut;
  if (elapsed < KV_MIN_WRITE_INTERVAL_MS) {
    await sleepMs(KV_MIN_WRITE_INTERVAL_MS - elapsed);
  }
  const payload = JSON.stringify(normalized);
  try {
    await kv.put(`feed:${channelId}`, payload, { expirationTtl: 86400 * 30 });
  } catch (_) {
    await sleepMs(1100);
    await kv.put(`feed:${channelId}`, payload, { expirationTtl: 86400 * 30 });
  }
  pruneMap(channelLastKvPutAt);
  channelLastKvPutAt.set(channelId, Date.now());
  return normalized;
}

async function mutateChannelFeed(kv, channelId, ctx, mutator) {
  return enqueueChannelWrite(channelId, async () => {
    const memEntry = feedMemCache.get(channelId);
    const { doc: kvDoc } = await loadChannelFeed(kv, channelId, ctx, { bypassCache: true });
    const combinedItems = [
      ...(memEntry && memEntry.doc && Array.isArray(memEntry.doc.items) ? memEntry.doc.items : []),
      ...kvDoc.items,
    ];
    const baseDoc = normalizeFeedDoc({
      items: combinedItems,
      heartbeat: (memEntry && memEntry.doc && memEntry.doc.heartbeat) || kvDoc.heartbeat,
    });
    const nextDoc = mutator(baseDoc);
    return persistChannelFeed(kv, channelId, nextDoc, ctx);
  });
}

async function handlePush(request, kv, corsHeaders, ctx) {
  if (!kv) {
    return new Response(JSON.stringify({ error: 'storage_unconfigured' }), {
      status: 503,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const channelId = request.headers.get('X-Channel-Id');
  const token = request.headers.get('X-Channel-Token');

  if (!channelId || !token) {
    return new Response(JSON.stringify({ error: 'missing_auth_headers' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const body = await parseJsonObject(request);
  if (!body) {
    return new Response(JSON.stringify({ error: 'invalid_json' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }
  const rawId =
    typeof body.id === 'string' && /^[a-zA-Z0-9_-]{1,64}$/.test(body.id) ? body.id : null;
  const id = rawId || `msg_${Date.now()}_${Math.random().toString(36).substring(2, 8)}`;
  const item = {
    id,
    iv: body.iv,
    ciphertext: body.ciphertext,
    timestamp:
      typeof body.timestamp === 'number' && Number.isFinite(body.timestamp)
        ? body.timestamp
        : Date.now(),
  };

  if (!isValidCipherField(item.iv, 128) || !isValidCipherField(item.ciphertext, 32768)) {
    return new Response(JSON.stringify({ error: 'invalid_payload' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const authed = await verifyAuth(kv, channelId, token, { allowCreate: true });
  if (!authed) {
    return new Response(JSON.stringify({ error: 'unauthorized_channel' }), {
      status: 403,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  await mutateChannelFeed(kv, channelId, ctx, (doc) => ({
    items: [item, ...doc.items.filter((m) => m && m.id !== id)],
    heartbeat: doc.heartbeat,
  }));

  return new Response(JSON.stringify({ success: true, id }), {
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
  });
}

async function handleHeartbeat(request, kv, corsHeaders, ctx) {
  if (!kv) {
    return new Response(JSON.stringify({ error: 'storage_unconfigured' }), {
      status: 503,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const channelId = request.headers.get('X-Channel-Id');
  const token = request.headers.get('X-Channel-Token');

  if (!channelId || !token) {
    return new Response(JSON.stringify({ error: 'missing_auth_headers' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const payload = await parseJsonObject(request);
  if (!payload) {
    return new Response(JSON.stringify({ error: 'invalid_json' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }
  if (!isValidCipherField(payload.iv, 128) || !isValidCipherField(payload.ciphertext, 8192)) {
    return new Response(JSON.stringify({ error: 'invalid_payload' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const authed = await verifyAuth(kv, channelId, token, {
    allowCreate: true,
    createTtlSeconds: 86400,
  });
  if (!authed) {
    return new Response(JSON.stringify({ error: 'unauthorized_channel' }), {
      status: 403,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }
  const hbData = {
    iv: payload.iv,
    ciphertext: payload.ciphertext,
    timestamp:
      typeof payload.timestamp === 'number' && Number.isFinite(payload.timestamp)
        ? payload.timestamp
        : Date.now(),
  };

  await mutateChannelFeed(kv, channelId, ctx, (doc) => ({
    items: doc.items,
    heartbeat: hbData,
  }));

  return new Response(JSON.stringify({ success: true }), {
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
  });
}

async function handlePoll(request, url, kv, corsHeaders, ctx) {
  if (!kv) {
    return new Response(JSON.stringify({ error: 'storage_unconfigured' }), {
      status: 503,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const authHeader = (request.headers.get('Authorization') || '').trim();
  const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
  const bearerToken = bearerMatch ? bearerMatch[1].trim() : '';
  const channelId =
    (request.headers.get('X-Channel-Id') || '').trim() ||
    (url.searchParams.get('channel') || '').trim();
  const token =
    (request.headers.get('X-Channel-Token') || '').trim() ||
    bearerToken ||
    (url.searchParams.get('token') || '').trim();
  const since = parseInt(url.searchParams.get('since') || '0', 10);

  if (!channelId || !token) {
    return new Response(JSON.stringify({ error: 'missing_params' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const authed = await verifyAuth(kv, channelId, token, { allowCreate: false });
  if (!authed) {
    return new Response(JSON.stringify({ error: 'unauthorized_channel' }), {
      status: 403,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...corsHeaders },
    });
  }

  const { doc, source } = await loadChannelFeed(kv, channelId, ctx, { bypassCache: false });
  const items =
    since > 0 ? doc.items.filter((msg) => msg && (msg.timestamp || 0) > since) : doc.items;

  return new Response(JSON.stringify({ success: true, items, heartbeat: doc.heartbeat || null }), {
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      'X-Feed-Cache': source,
      ...corsHeaders,
    },
  });
}

async function handleStream(request, url, kv, corsHeaders) {
  const errHeaders = {
    'Content-Type': 'text/plain; charset=utf-8',
    'Cache-Control': 'no-store',
    ...corsHeaders,
  };
  if (!kv) {
    return new Response('storage_unconfigured', { status: 503, headers: errHeaders });
  }

  const authHeader = (request.headers.get('Authorization') || '').trim();
  const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
  const bearerToken = bearerMatch ? bearerMatch[1].trim() : '';
  const channelId =
    (request.headers.get('X-Channel-Id') || '').trim() ||
    (url.searchParams.get('channel') || '').trim();
  const token =
    (request.headers.get('X-Channel-Token') || '').trim() ||
    bearerToken;

  if (!channelId || !token) {
    return new Response('channel and header token required', { status: 400, headers: errHeaders });
  }

  const authed = await verifyAuth(kv, channelId, token, { allowCreate: false });
  if (!authed) {
    return new Response('unauthorized_channel', { status: 403, headers: errHeaders });
  }

  const encoder = new TextEncoder();
  let pingTimer = null;
  const readable = new ReadableStream({
    start(controller) {
      controller.enqueue(
        encoder.encode(`event: connected\ndata: ${JSON.stringify({ channel: channelId })}\n\n`),
      );
      pingTimer = setInterval(() => {
        try {
          controller.enqueue(encoder.encode(': ping\n\n'));
        } catch (_) {
          if (pingTimer) clearInterval(pingTimer);
        }
      }, 25000);
      request.signal.addEventListener('abort', () => {
        if (pingTimer) clearInterval(pingTimer);
        try {
          controller.close();
        } catch (_) {}
      });
    },
    cancel() {
      if (pingTimer) clearInterval(pingTimer);
    },
  });

  return new Response(readable, {
    headers: {
      'Content-Type': 'text/event-stream',
      'Cache-Control': 'no-cache, no-store, no-transform',
      'Connection': 'keep-alive',
      ...corsHeaders,
    },
  });
}

// -----------------------------------------------------------------------------
// V3 Pro Max Web Console HTML & Client-Side E2EE Decryptor
// - 4 Signature Industrial Themes (Tactical, Bento Swiss, Spatial Aurora, Nomad)
// - 100% Zero-Emoji 1.75px Vector SVG Iconography
// - 3-3 Dimensional Split Keycap OTP Cabin + 10m Freshness Decay Bar
// - Full Share-Link Auto-Split Key Modal + Persistent Inline role="alert" Guides
// -----------------------------------------------------------------------------

function renderDashboardHtml(portal = {}) {
  const appName = portal.appName || ROAMPILOT_APP_NAME;
  const safeAppName = escapeHtmlServer(appName);
  const menuGuidePath = portal.menuGuidePath || '通信接码 → CF 加密隧道';
  const siblingSwitchHtml =
    portal.siblingLabel && portal.siblingPath
      ? `<a id="btnSwitchPortal" class="btn-ctrl" style="text-decoration:none;" href="${escapeHtmlServer(portal.siblingPath)}" data-portal-path="${escapeHtmlServer(portal.siblingPath)}" title="切换至另一并行项目门户（自动保留当前通道与本地密钥）"><span>切换至 ${escapeHtmlServer(portal.siblingLabel)}</span></a>`
      : '';
  const faviconSvg = encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" fill="none"><rect x="3" y="4" width="26" height="24" rx="7" fill="#131824" stroke="#6366F1" stroke-width="2"/><path d="M10 8h8l5 5v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z" stroke="#818CF8" stroke-width="1.75"/><path d="M20 14l-7 3.2 2.8 1.1 1.1 2.8L20 14z" fill="#F8FAFC"/></svg>',
  );
  return `<!doctype html>
<html lang="zh-CN" data-theme="titanium" data-mode="dark">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
  <title>${safeAppName} 零知识接码中枢</title>
  <link rel="icon" href="data:image/svg+xml,${faviconSvg}">
  <style>
    :root {
      --font-sans: "Inter", "Outfit", -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "PingFang SC", "Microsoft YaHei", sans-serif;
      --font-mono: "IBM Plex Mono", "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      --radius-card: 18px;
      --radius-sm: 11px;
      --blur-amount: 0px;
      --bg: #07090E;
      --bg-pattern: none;
      --surface: #131824;
      --surface-elevated: #0D111A;
      --surface-active: #161F38;
      --text-primary: #F1F5F9;
      --text-secondary: #94A3B8;
      --border: #232C3F;
      --border-active: #6366F1;
      --primary: #818CF8;
      --primary-solid: #6366F1;
      --on-primary: #FFFFFF;
      --secondary: #34D399;
      --warning: #FBBF24;
      --danger: #F87171;
      --keycap-bg: #0C1019;
      --keycap-border: #2A354B;
      --keycap-shadow: 0 2px 0 rgba(0, 0, 0, 0.45), inset 0 1px 0 rgba(255, 255, 255, 0.06);
      --card-shadow: 0 10px 26px rgba(2, 6, 23, 0.42), inset 0 1px 0 rgba(255, 255, 255, 0.05);
    }

    /* 00 · Flagship Titanium Cockpit (Ceramic Light) */
    html[data-theme="titanium"][data-mode="light"] {
      --bg: #F3F4F8;
      --surface: #FFFFFF;
      --surface-elevated: #E7EAF2;
      --surface-active: #EEF2FF;
      --text-primary: #0F172A;
      --text-secondary: #475569;
      --border: #DFE3EC;
      --border-active: #4F46E5;
      --primary: #4F46E5;
      --primary-solid: #4F46E5;
      --on-primary: #FFFFFF;
      --secondary: #059669;
      --warning: #B45309;
      --danger: #DC2626;
      --keycap-bg: #FFFFFF;
      --keycap-border: #CBD5E1;
      --keycap-shadow: 0 2px 0 #CBD5E1, inset 0 1px 0 #FFFFFF;
      --card-shadow: 0 2px 6px rgba(15, 23, 42, 0.04), 0 10px 24px rgba(15, 23, 42, 0.05);
    }

    /* 02 · Bento Precision Swiss (Dark & Light) */
    html[data-theme="bento"] {
      --radius-card: 20px;
      --radius-sm: 12px;
      --bg: #0B1120;
      --surface: #141D30;
      --surface-elevated: #1A2640;
      --surface-active: #172554;
      --text-primary: #F8FAFC;
      --text-secondary: #94A3B8;
      --border: #25334D;
      --border-active: #3B82F6;
      --primary: #3B82F6;
      --primary-solid: #3B82F6;
      --on-primary: #FFFFFF;
      --secondary: #10B981;
    }

    /* 02 · Bento Precision Swiss (Light) */
    html[data-theme="bento"][data-mode="light"] {
      --bg: #F4F6FA;
      --surface: #FFFFFF;
      --surface-elevated: #F8FAFC;
      --surface-active: #EFF6FF;
      --text-primary: #0F172A;
      --text-secondary: #475569;
      --border: #E2E8F0;
      --border-active: #2563EB;
      --primary: #2563EB;
      --on-primary: #FFFFFF;
      --secondary: #15803D;
      --warning: #B45309;
      --danger: #DC2626;
      --keycap-bg: #F8FAFC;
      --keycap-border: #CBD5E1;
      --keycap-shadow: 0 3px 0 #CBD5E1, inset 0 1px 0 #FFFFFF;
      --card-shadow: 0 2px 6px rgba(15, 23, 42, 0.04), 0 12px 28px rgba(15, 23, 42, 0.06);
    }

    /* 01 · Tactical Matrix OLED (Hardware Spectrum) */
    html[data-theme="tactical"] {
      --radius-card: 12px;
      --radius-sm: 8px;
      --bg: #030712;
      --bg-pattern: radial-gradient(rgba(16, 185, 129, 0.16) 1px, transparent 1px);
      --surface: #0B1220;
      --surface-elevated: #111C2E;
      --surface-active: #091E1A;
      --text-primary: #F1F5F9;
      --text-secondary: #94A3B8;
      --border: #1E293B;
      --border-active: #10B981;
      --primary: #10B981;
      --on-primary: #022C22;
      --secondary: #06B6D4;
      --warning: #F59E0B;
      --danger: #EF4444;
      --keycap-bg: #050B14;
      --keycap-border: #1E3A34;
      --keycap-shadow: 0 3px 0 #020617, 0 0 12px rgba(16, 185, 129, 0.14);
      --card-shadow: 0 8px 24px rgba(0, 0, 0, 0.55);
    }
    html[data-theme="tactical"][data-mode="light"] {
      --bg: #F1F5F4;
      --bg-pattern: radial-gradient(rgba(5, 150, 105, 0.18) 1px, transparent 1px);
      --surface: #FFFFFF;
      --surface-elevated: #F0FDF4;
      --surface-active: #ECFDF5;
      --text-primary: #0F172A;
      --text-secondary: #334155;
      --border: #CBD5E1;
      --border-active: #059669;
      --primary: #059669;
      --on-primary: #FFFFFF;
      --secondary: #0E7490;
      --keycap-bg: #F0FDF4;
      --keycap-border: #86EFAC;
      --keycap-shadow: 0 3px 0 #BBF7D0;
      --card-shadow: 0 4px 16px rgba(15, 23, 42, 0.06);
    }

    /* 03 · Spatial Aurora Glass 2.0 */
    html[data-theme="aurora"] {
      --radius-card: 24px;
      --radius-sm: 14px;
      --blur-amount: 16px;
      --bg: #060814;
      --bg-pattern:
        radial-gradient(circle at 12% 16%, rgba(56, 189, 248, 0.18) 0%, transparent 42%),
        radial-gradient(circle at 86% 24%, rgba(168, 85, 247, 0.16) 0%, transparent 45%),
        radial-gradient(circle at 50% 92%, rgba(16, 185, 129, 0.12) 0%, transparent 45%);
      --surface: rgba(15, 23, 42, 0.78);
      --surface-elevated: rgba(30, 41, 59, 0.84);
      --surface-active: rgba(30, 41, 59, 0.90);
      --text-primary: #F8FAFC;
      --text-secondary: #CBD5E1;
      --border: rgba(255, 255, 255, 0.16);
      --border-active: #38BDF8;
      --primary: #38BDF8;
      --on-primary: #082F49;
      --secondary: #C084FC;
      --keycap-bg: rgba(8, 15, 32, 0.88);
      --keycap-border: rgba(56, 189, 248, 0.38);
      --keycap-shadow: 0 3px 0 rgba(2, 6, 23, 0.9), inset 0 1px 0 rgba(255, 255, 255, 0.16);
      --card-shadow: 0 14px 36px rgba(2, 6, 23, 0.55), inset 0 1px 0 rgba(255, 255, 255, 0.15);
    }
    html[data-theme="aurora"][data-mode="light"] {
      --bg: #EEF2FF;
      --bg-pattern:
        radial-gradient(circle at 14% 16%, rgba(56, 189, 248, 0.22) 0%, transparent 42%),
        radial-gradient(circle at 86% 22%, rgba(168, 85, 247, 0.18) 0%, transparent 44%);
      --surface: rgba(255, 255, 255, 0.88);
      --surface-elevated: rgba(248, 250, 252, 0.94);
      --surface-active: rgba(240, 249, 255, 0.95);
      --text-primary: #0F172A;
      --text-secondary: #334155;
      --border: rgba(15, 23, 42, 0.12);
      --border-active: #0284C7;
      --primary: #0284C7;
      --on-primary: #FFFFFF;
      --secondary: #7E22CE;
      --keycap-bg: #FFFFFF;
      --keycap-border: #BAE6FD;
      --keycap-shadow: 0 3px 0 #BAE6FD;
      --card-shadow: 0 8px 28px rgba(15, 23, 42, 0.08);
    }

    /* 04 · Nomad Passport Vault */
    html[data-theme="nomad"] {
      --radius-card: 18px;
      --radius-sm: 10px;
      --bg: #0B101B;
      --surface: #151E30;
      --surface-elevated: #1C263B;
      --surface-active: #222E47;
      --text-primary: #FAF8F5;
      --text-secondary: #A8B3C7;
      --border: #28354E;
      --border-active: #F59E0B;
      --primary: #F59E0B;
      --on-primary: #1C1917;
      --secondary: #38BDF8;
      --keycap-bg: #0F1624;
      --keycap-border: #4A3B22;
      --keycap-shadow: 0 3px 0 #060911, inset 0 1px 0 rgba(245, 158, 11, 0.16);
      --card-shadow: 0 10px 28px rgba(3, 7, 18, 0.48), inset 0 1px 0 rgba(245, 158, 11, 0.08);
    }
    html[data-theme="nomad"][data-mode="light"] {
      --bg: #F6F3EC;
      --surface: #FFFFFF;
      --surface-elevated: #FAF7F0;
      --surface-active: #FEF3C7;
      --text-primary: #1C1917;
      --text-secondary: #57534E;
      --border: #E7E0D3;
      --border-active: #B45309;
      --primary: #B45309;
      --on-primary: #FFFFFF;
      --secondary: #0369A1;
      --keycap-bg: #FFFBEB;
      --keycap-border: #FCD34D;
      --keycap-shadow: 0 3px 0 #FDE68A;
      --card-shadow: 0 6px 20px rgba(28, 25, 23, 0.06);
    }

    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      background-color: var(--bg);
      background-image: var(--bg-pattern);
      background-size: 20px 20px;
      color: var(--text-primary);
      font-family: var(--font-sans);
      font-size: 16px;
      line-height: 1.55;
      min-height: 100dvh;
      display: flex;
      flex-direction: column;
      align-items: center;
      padding: max(16px, env(safe-area-inset-top)) 16px max(48px, env(safe-area-inset-bottom));
      transition: background-color 0.2s ease, color 0.2s ease;
    }
    html[data-theme="aurora"] body { background-size: 100% 100%; background-attachment: fixed; }

    .tabular {
      font-family: var(--font-mono);
      font-variant-numeric: tabular-nums;
    }
    .svg-icon {
      width: 18px;
      height: 18px;
      stroke: currentColor;
      stroke-width: 1.75;
      stroke-linecap: round;
      stroke-linejoin: round;
      fill: none;
      flex-shrink: 0;
    }
    .svg-icon.sm { width: 15px; height: 15px; }
    .svg-icon.lg { width: 22px; height: 22px; }

    button, input {
      font: inherit;
      touch-action: manipulation;
    }
    button { cursor: pointer; }
    :focus-visible {
      outline: 2px solid var(--primary);
      outline-offset: 2px;
    }

    .container { width: 100%; max-width: 820px; }

    /* Surface Base & Theme Industrial Geometry */
    .surface-card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: var(--radius-card);
      box-shadow: var(--card-shadow);
      backdrop-filter: blur(var(--blur-amount));
      -webkit-backdrop-filter: blur(var(--blur-amount));
      position: relative;
    }
    body.is-scrolling .surface-card {
      backdrop-filter: none;
      -webkit-backdrop-filter: none;
    }

    /* Tactical corner reticles on OTP cards */
    html[data-theme="tactical"] .sms-card.has-otp::before,
    html[data-theme="tactical"] .sms-card.has-otp::after {
      content: "";
      position: absolute;
      width: 10px;
      height: 10px;
      border-color: var(--primary);
      border-style: solid;
      pointer-events: none;
    }
    html[data-theme="tactical"] .sms-card.has-otp::before {
      top: 6px; left: 6px; border-width: 2px 0 0 2px;
    }
    html[data-theme="tactical"] .sms-card.has-otp::after {
      bottom: 6px; right: 6px; border-width: 0 2px 2px 0;
    }

    /* Titanium Cockpit brushed Hero tint on OTP cards */
    html[data-theme="titanium"] .sms-card.has-otp {
      border-color: var(--border-active);
      background-image: linear-gradient(135deg, rgba(99, 102, 241, 0.12) 0%, transparent 56%);
    }
    html[data-theme="titanium"] .iso-badge {
      background: var(--surface-elevated);
      border-color: var(--border);
      color: var(--text-secondary);
    }
    html[data-theme="titanium"] .btn-copy-otp,
    html[data-theme="titanium"] .btn-primary,
    html[data-theme="titanium"] .theme-pill[aria-pressed="true"],
    html[data-theme="titanium"] .filter-chip.active {
      background: var(--primary-solid, var(--primary));
      border-color: var(--primary-solid, var(--primary));
      color: #FFFFFF;
    }

    /* Bento SIM bevel corner on OTP cards */
    html[data-theme="bento"] .sms-card.has-otp {
      background-image: linear-gradient(225deg, rgba(59, 130, 246, 0.12) 0%, transparent 72px);
    }

    /* Nomad boarding-pass perforation notch */
    html[data-theme="nomad"] .otp-cabin {
      border-bottom: 1.5px dashed var(--border-active);
      border-bottom-left-radius: 4px;
      border-bottom-right-radius: 4px;
    }

    /* Header */
    .header {
      padding: 16px 20px;
      margin-bottom: 12px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 12px;
      flex-wrap: wrap;
    }
    .brand {
      display: flex;
      align-items: center;
      gap: 12px;
    }
    .euicc-chip-mark {
      width: 40px;
      height: 40px;
      border-radius: 11px;
      background: var(--surface-elevated);
      border: 1px solid var(--border-active);
      display: flex;
      align-items: center;
      justify-content: center;
      color: var(--primary);
    }
    .brand-title { font-weight: 700; font-size: 1.1rem; letter-spacing: -0.02em; }
    .brand-sub { font-size: 0.76rem; color: var(--text-secondary); }

    .header-right {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }
    .theme-pills {
      display: inline-flex;
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: 999px;
      padding: 3px;
      gap: 2px;
      max-width: 100%;
      overflow-x: auto;
      scrollbar-width: none;
    }
    .theme-pills::-webkit-scrollbar { display: none; }
    .theme-pill {
      background: transparent;
      border: none;
      color: var(--text-secondary);
      padding: 6px 11px;
      min-height: 36px;
      border-radius: 999px;
      font-size: 0.76rem;
      font-weight: 600;
      white-space: nowrap;
      flex-shrink: 0;
      transition: background-color 0.16s ease, color 0.16s ease;
    }
    .theme-pill[aria-pressed="true"] {
      background: var(--primary);
      color: var(--on-primary);
    }
    .icon-btn {
      min-width: 44px;
      min-height: 44px;
      border-radius: var(--radius-sm);
      border: 1px solid var(--border);
      background: var(--surface-elevated);
      color: var(--text-primary);
      display: inline-flex;
      align-items: center;
      justify-content: center;
      padding: 0 10px;
      gap: 6px;
      transition: border-color 0.16s ease, background-color 0.16s ease;
    }
    .icon-btn:hover { border-color: var(--primary); }

    .status-badge {
      display: inline-flex;
      align-items: center;
      gap: 7px;
      font-size: 0.8rem;
      font-weight: 600;
      min-height: 38px;
      padding: 6px 12px;
      border-radius: 999px;
      background: rgba(16, 185, 129, 0.14);
      border: 1px solid rgba(16, 185, 129, 0.38);
      color: var(--secondary);
    }
    html[data-mode="light"] .status-badge { color: #047857; background: #ECFDF5; border-color: #6EE7B7; }
    .status-badge.warn {
      background: rgba(245, 158, 11, 0.14);
      border-color: rgba(245, 158, 11, 0.42);
      color: var(--warning);
    }
    html[data-mode="light"] .status-badge.warn { color: #92400E; background: #FFFBEB; border-color: #FCD34D; }
    .status-badge.offline {
      background: rgba(239, 68, 68, 0.14);
      border-color: rgba(239, 68, 68, 0.42);
      color: var(--danger);
    }
    html[data-mode="light"] .status-badge.offline { color: #B91C1C; background: #FEF2F2; border-color: #FCA5A5; }
    .status-dot {
      width: 8px; height: 8px; border-radius: 50%;
      background: currentColor;
      flex-shrink: 0;
    }

    /* Action & Channel Strip */
    .control-strip {
      display: flex;
      justify-content: space-between;
      align-items: center;
      flex-wrap: wrap;
      gap: 10px;
      margin-bottom: 12px;
    }
    .channel-btn {
      min-height: 44px;
      padding: 8px 14px;
      border-radius: var(--radius-sm);
      background: var(--surface);
      border: 1px solid var(--border);
      color: var(--text-primary);
      display: inline-flex;
      align-items: center;
      gap: 8px;
      font-size: 0.83rem;
      transition: border-color 0.16s ease;
    }
    .channel-btn:hover { border-color: var(--primary); }
    .controls { display: flex; flex-wrap: wrap; gap: 8px; }
    .btn-ctrl {
      min-height: 44px;
      padding: 8px 12px;
      border-radius: var(--radius-sm);
      background: var(--surface);
      border: 1px solid var(--border);
      color: var(--text-secondary);
      font-size: 0.81rem;
      font-weight: 600;
      display: inline-flex;
      align-items: center;
      gap: 6px;
      transition: border-color 0.16s ease, color 0.16s ease, background-color 0.16s ease;
    }
    .btn-ctrl:hover, .btn-ctrl[aria-pressed="true"] {
      border-color: var(--primary);
      color: var(--primary);
      background: var(--surface-elevated);
    }
    .btn-ctrl.spinning .spin-icon { animation: spin 0.75s linear infinite; }
    @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }

    /* Persistent Security & Guide Banners (Zero blocking dialogs) */
    .guide-banner {
      border-radius: var(--radius-sm);
      padding: 12px 16px;
      margin-bottom: 12px;
      font-size: 0.84rem;
      display: flex;
      align-items: flex-start;
      justify-content: space-between;
      gap: 12px;
      border: 1px solid rgba(16, 185, 129, 0.35);
      background: rgba(16, 185, 129, 0.10);
      color: var(--text-primary);
    }
    .guide-banner.warn {
      border-color: rgba(245, 158, 11, 0.45);
      background: rgba(245, 158, 11, 0.12);
    }
    .guide-banner.error {
      border-color: rgba(239, 68, 68, 0.48);
      background: rgba(239, 68, 68, 0.12);
    }
    .guide-lead { display: flex; align-items: flex-start; gap: 10px; }
    .guide-action {
      background: transparent;
      border: 1px solid currentColor;
      color: var(--primary);
      font-weight: 700;
      font-size: 0.8rem;
      padding: 6px 12px;
      min-height: 36px;
      border-radius: 8px;
      flex-shrink: 0;
    }

    /* Search & Filter Toolbar */
    .toolbar {
      padding: 14px 16px;
      margin-bottom: 16px;
      display: flex;
      flex-direction: column;
      gap: 12px;
    }
    .search-wrap { position: relative; width: 100%; }
    .search-icon {
      position: absolute;
      left: 12px;
      top: 50%;
      transform: translateY(-50%);
      color: var(--text-secondary);
      pointer-events: none;
    }
    .search-input {
      width: 100%;
      min-height: 44px;
      padding: 10px 42px 10px 40px;
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: var(--radius-sm);
      color: var(--text-primary);
      font-size: 1rem;
      transition: border-color 0.16s ease;
    }
    .search-input::placeholder { color: var(--text-secondary); opacity: 0.85; }
    .search-input:focus { outline: none; border-color: var(--primary); }
    .search-clear {
      position: absolute;
      right: 4px;
      top: 50%;
      transform: translateY(-50%);
      min-width: 38px;
      min-height: 38px;
      background: transparent;
      border: none;
      color: var(--text-secondary);
      display: none;
      align-items: center;
      justify-content: center;
      border-radius: 8px;
    }
    .search-clear.show { display: inline-flex; }

    .filter-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      flex-wrap: wrap;
      gap: 8px;
    }
    .filter-chips { display: flex; flex-wrap: wrap; gap: 8px; }
    .filter-chip {
      min-height: 38px;
      padding: 6px 13px;
      border-radius: 999px;
      border: 1px solid var(--border);
      background: var(--surface-elevated);
      color: var(--text-secondary);
      font-size: 0.8rem;
      font-weight: 600;
      transition: all 0.16s ease;
    }
    .filter-chip:hover { border-color: var(--primary); color: var(--text-primary); }
    .filter-chip.active {
      background: var(--primary);
      border-color: var(--primary);
      color: var(--on-primary);
    }
    .toolbar-meta {
      font-size: 0.8rem;
      color: var(--text-secondary);
      display: flex;
      align-items: center;
      gap: 10px;
    }

    /* SMS Cards & 3-3 Split Keycap OTP Cabin */
    .sms-list { display: flex; flex-direction: column; gap: 14px; }
    .sms-card {
      padding: 18px 20px;
      transition: border-color 0.18s ease;
      animation: cardEnter 0.22s ease-out;
    }
    .sms-card:hover { border-color: var(--border-active); }
    @keyframes cardEnter {
      from { opacity: 0; transform: translateY(-4px); }
      to { opacity: 1; transform: translateY(0); }
    }
    .card-head {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
      flex-wrap: wrap;
      margin-bottom: 12px;
    }
    .sender-group { display: flex; align-items: center; flex-wrap: wrap; gap: 8px; }
    .iso-badge {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      min-width: 30px;
      height: 22px;
      padding: 0 6px;
      border-radius: 6px;
      font-size: 0.72rem;
      font-weight: 700;
      letter-spacing: 0.04em;
      background: var(--surface-active);
      border: 1px solid var(--border-active);
      color: var(--primary);
    }
    .sender { font-size: 1rem; font-weight: 700; color: var(--text-primary); }
    .slot-tag {
      font-size: 0.75rem;
      font-weight: 600;
      padding: 2px 8px;
      border-radius: 6px;
      background: var(--surface-elevated);
      color: var(--text-secondary);
      border: 1px solid var(--border);
    }
    .card-head-right { display: flex; align-items: center; gap: 8px; }
    .time { font-size: 0.8rem; color: var(--text-secondary); }
    .btn-copy-body {
      min-height: 38px;
      padding: 6px 10px;
      border-radius: 8px;
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      color: var(--text-secondary);
      font-size: 0.78rem;
      font-weight: 600;
      display: inline-flex;
      align-items: center;
      gap: 5px;
    }
    .btn-copy-body:hover { border-color: var(--primary); color: var(--primary); }
    .btn-copy-body.copied { border-color: var(--secondary); color: var(--secondary); }

    /* 3-3 Split Keycaps + 10-Min Freshness Decay Bar */
    .otp-cabin {
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: var(--radius-sm);
      padding: 14px 16px 12px;
      margin-bottom: 12px;
    }
    .otp-top {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 12px;
      flex-wrap: wrap;
    }
    .keycap-row {
      display: inline-flex;
      align-items: center;
      flex-wrap: wrap;
      gap: 6px;
      user-select: all;
    }
    .keycap {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 38px;
      height: 44px;
      border-radius: 9px;
      background: var(--keycap-bg);
      border: 1px solid var(--keycap-border);
      box-shadow: var(--keycap-shadow);
      color: var(--primary);
      font-family: var(--font-mono);
      font-variant-numeric: tabular-nums;
      letter-spacing: 0;
      font-size: 1.38rem;
      font-weight: 800;
    }
    .keycap-prefix {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      height: 44px;
      padding: 0 10px;
      border-radius: 9px;
      background: var(--surface-active);
      border: 1px solid var(--border-active);
      color: var(--primary);
      font-family: var(--font-mono);
      font-variant-numeric: tabular-nums;
      letter-spacing: 0;
      font-size: 1.05rem;
      font-weight: 800;
    }
    .call-cabin {
      background: var(--surface-elevated);
      border: 1px solid var(--border-active);
      border-radius: var(--radius-sm);
      padding: 13px 16px;
      margin-bottom: 12px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 12px;
      flex-wrap: wrap;
    }
    .call-lead {
      display: flex;
      align-items: center;
      gap: 11px;
      min-width: 0;
    }
    .call-icon-box {
      width: 38px;
      height: 38px;
      border-radius: 10px;
      background: var(--surface-active);
      border: 1px solid var(--border-active);
      color: var(--primary);
      display: inline-flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
    }
    .call-number {
      font-size: 1.08rem;
      font-weight: 800;
      color: var(--text-primary);
      overflow-wrap: anywhere;
    }
    .call-tag {
      font-size: 0.71rem;
      font-weight: 800;
      letter-spacing: 0.06em;
      color: var(--primary);
    }
    .keycap-sep {
      color: var(--text-secondary);
      font-weight: 800;
      padding: 0 3px;
      user-select: none;
    }
    .btn-copy-otp {
      min-height: 44px;
      padding: 10px 18px;
      border-radius: 10px;
      border: none;
      background: var(--primary);
      color: var(--on-primary);
      font-weight: 700;
      font-size: 0.88rem;
      display: inline-flex;
      align-items: center;
      gap: 7px;
      transition: opacity 0.16s ease;
    }
    .btn-copy-otp:hover { opacity: 0.92; }
    .btn-copy-otp.copied { background: var(--secondary); color: #FFFFFF; }

    .freshness-wrap {
      margin-top: 12px;
      display: flex;
      flex-direction: column;
      gap: 5px;
    }
    .freshness-meta {
      display: flex;
      justify-content: space-between;
      align-items: center;
      font-size: 0.74rem;
      color: var(--text-secondary);
    }
    .freshness-track {
      width: 100%;
      height: 5px;
      border-radius: 999px;
      background: rgba(148, 163, 184, 0.18);
      overflow: hidden;
    }
    .freshness-fill {
      height: 100%;
      border-radius: 999px;
      background: var(--secondary);
      transition: width 0.5s linear, background-color 0.3s ease;
    }
    .freshness-fill.aging { background: var(--warning); }
    .freshness-fill.expired { background: #64748B; }

    .sms-body {
      color: var(--text-primary);
      font-size: 0.93rem;
      line-height: 1.62;
      overflow-wrap: anywhere;
      white-space: pre-wrap;
      background: rgba(15, 23, 42, 0.14);
      padding: 11px 13px;
      border-radius: 10px;
      border-left: 3px solid var(--primary);
    }
    html[data-mode="light"] .sms-body { background: rgba(15, 23, 42, 0.04); }
    .highlight-otp {
      background: rgba(59, 130, 246, 0.20);
      color: var(--primary);
      font-family: var(--font-mono);
      font-weight: 700;
      padding: 1px 5px;
      border-radius: 4px;
    }

    /* Empty State */
    .empty-state {
      text-align: center;
      padding: 54px 20px;
      color: var(--text-secondary);
    }
    .radar-ring {
      width: 58px;
      height: 58px;
      border-radius: 50%;
      border: 2px solid var(--primary);
      margin: 0 auto 16px;
      display: flex;
      align-items: center;
      justify-content: center;
      color: var(--primary);
      animation: radarPulse 2.4s infinite ease-in-out;
    }
    @keyframes radarPulse {
      0%, 100% { transform: scale(1); opacity: 0.72; }
      50% { transform: scale(1.08); opacity: 1; }
    }

    .footer-hints {
      margin-top: 22px;
      text-align: center;
      font-size: 0.76rem;
      color: var(--text-secondary);
    }
    .footer-hints code {
      font-family: var(--font-mono);
      padding: 2px 6px;
      border-radius: 5px;
      background: var(--surface);
      border: 1px solid var(--border);
    }

    /* Modal */
    .modal-backdrop {
      position: fixed;
      inset: 0;
      background: rgba(2, 6, 23, 0.72);
      backdrop-filter: blur(6px);
      display: none;
      align-items: center;
      justify-content: center;
      padding: 16px;
      z-index: 100;
    }
    .modal-backdrop.show { display: flex; }
    .modal {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: var(--radius-card);
      max-width: 500px;
      width: 100%;
      max-height: calc(100dvh - 32px);
      overflow-y: auto;
      padding: 22px 24px;
      box-shadow: 0 20px 48px rgba(0, 0, 0, 0.55);
    }
    .modal-head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      margin-bottom: 10px;
    }
    .modal-head-title {
      display: flex;
      align-items: center;
      gap: 10px;
    }
    .modal h2 { font-size: 1.12rem; color: var(--text-primary); }
    .modal-desc { font-size: 0.86rem; color: var(--text-secondary); margin-bottom: 16px; }
    .input-group { margin-bottom: 14px; }
    .input-group label {
      display: block;
      font-size: 0.8rem;
      color: var(--text-secondary);
      margin-bottom: 6px;
      font-weight: 600;
    }
    .secret-field-wrap { position: relative; }
    .input-control {
      width: 100%;
      min-height: 46px;
      padding: 10px 44px 10px 12px;
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: 10px;
      color: var(--text-primary);
      font-family: var(--font-mono);
      font-size: 0.92rem;
    }
    .input-control:focus { outline: none; border-color: var(--primary); }
    .input-control[aria-invalid="true"] { border-color: var(--danger); }
    .eye-toggle {
      position: absolute;
      right: 4px;
      top: 50%;
      transform: translateY(-50%);
      min-width: 38px;
      min-height: 38px;
      border: none;
      background: transparent;
      color: var(--text-secondary);
      display: inline-flex;
      align-items: center;
      justify-content: center;
      border-radius: 8px;
    }
    .inline-alert {
      display: none;
      margin-top: 8px;
      padding: 10px 12px;
      border-radius: 8px;
      font-size: 0.82rem;
      border: 1px solid rgba(239, 68, 68, 0.45);
      background: rgba(239, 68, 68, 0.12);
      color: var(--text-primary);
    }
    .inline-alert.ok {
      border-color: rgba(16, 185, 129, 0.45);
      background: rgba(16, 185, 129, 0.12);
    }
    .inline-alert.show { display: block; }
    .modal-actions { display: flex; justify-content: flex-end; gap: 10px; margin-top: 18px; }
    .btn-secondary {
      min-height: 44px;
      padding: 8px 16px;
      border-radius: 10px;
      border: 1px solid var(--border);
      background: var(--surface-elevated);
      color: var(--text-primary);
      font-weight: 600;
    }
    .btn-primary {
      min-height: 44px;
      padding: 8px 20px;
      border-radius: 10px;
      border: none;
      background: var(--primary);
      color: var(--on-primary);
      font-weight: 700;
    }

    /* Non-critical confirmation toast */
    .toast {
      position: fixed;
      bottom: 24px;
      left: 50%;
      transform: translateX(-50%) translateY(96px);
      background: #0F172A;
      color: #F8FAFC;
      border: 1px solid var(--border-active);
      font-weight: 700;
      font-size: 0.86rem;
      padding: 10px 20px;
      border-radius: 999px;
      box-shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
      opacity: 0;
      transition: transform 0.24s ease, opacity 0.24s ease;
      z-index: 999;
      pointer-events: none;
    }
    .toast.show { transform: translateX(-50%) translateY(0); opacity: 1; }

    @media (max-width: 600px) {
      .header { padding: 14px; }
      .sms-card { padding: 15px; }
      .keycap { width: 34px; height: 40px; font-size: 1.2rem; }
      .btn-ctrl span.lbl { display: none; }
    }

    @media (prefers-reduced-motion: reduce) {
      *, *::before, *::after {
        animation-duration: 0.01ms !important;
        animation-iteration-count: 1 !important;
        transition-duration: 0.01ms !important;
      }
      .surface-card {
        backdrop-filter: none !important;
        -webkit-backdrop-filter: none !important;
      }
    }
  </style>
</head>
<body>
  <!-- Inline SVG Sprite Definitions (1.75px stroke, zero external requests) -->
  <svg xmlns="http://www.w3.org/2000/svg" style="display:none" aria-hidden="true">
    <symbol id="ic-chip" viewBox="0 0 24 24">
      <rect x="3" y="5" width="18" height="14" rx="3"/>
      <rect x="7.5" y="8.5" width="9" height="7" rx="1.5"/>
      <path d="M10.5 8.5v7M13.5 8.5v7M7.5 12h9"/>
    </symbol>
    <symbol id="ic-link" viewBox="0 0 24 24">
      <path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/>
      <path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>
    </symbol>
    <symbol id="ic-refresh" viewBox="0 0 24 24">
      <path d="M21 12a9 9 0 1 1-2.64-6.36"/>
      <path d="M21 3v6h-6"/>
    </symbol>
    <symbol id="ic-bolt" viewBox="0 0 24 24">
      <path d="M13 2 4 14h7l-1 8 9-12h-7l1-8z"/>
    </symbol>
    <symbol id="ic-volume" viewBox="0 0 24 24">
      <path d="M11 5 6 9H2v6h4l5 4V5z"/>
      <path d="M15.54 8.46a5 5 0 0 1 0 7.07M19.07 4.93a10 10 0 0 1 0 14.14"/>
    </symbol>
    <symbol id="ic-mute" viewBox="0 0 24 24">
      <path d="M11 5 6 9H2v6h4l5 4V5z"/>
      <path d="m22 9-6 6M16 9l6 6"/>
    </symbol>
    <symbol id="ic-bell" viewBox="0 0 24 24">
      <path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/>
      <path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>
    </symbol>
    <symbol id="ic-eraser" viewBox="0 0 24 24">
      <path d="m7 21-4.3-4.3c-1-1-1-2.5 0-3.4l9.6-9.6c1-1 2.5-1 3.4 0l5.6 5.6c1 1 1 2.5 0 3.4L13 21"/>
      <path d="M22 21H7M5 11l9 9"/>
    </symbol>
    <symbol id="ic-key" viewBox="0 0 24 24">
      <circle cx="7.5" cy="15.5" r="4.5"/>
      <path d="m21 2-9.6 9.6M15.5 7.5l3 3L22 7l-3-3"/>
    </symbol>
    <symbol id="ic-shield" viewBox="0 0 24 24">
      <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>
      <path d="m9 12 2 2 4-4"/>
    </symbol>
    <symbol id="ic-alert" viewBox="0 0 24 24">
      <path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3Z"/>
      <path d="M12 9v4M12 17h.01"/>
    </symbol>
    <symbol id="ic-search" viewBox="0 0 24 24">
      <circle cx="11" cy="11" r="7"/>
      <path d="m21 21-4.35-4.35"/>
    </symbol>
    <symbol id="ic-close" viewBox="0 0 24 24">
      <path d="M18 6 6 18M6 6l12 12"/>
    </symbol>
    <symbol id="ic-copy" viewBox="0 0 24 24">
      <rect x="9" y="9" width="13" height="13" rx="2"/>
      <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>
    </symbol>
    <symbol id="ic-check" viewBox="0 0 24 24">
      <path d="M20 6 9 17l-5-5"/>
    </symbol>
    <symbol id="ic-radar" viewBox="0 0 24 24">
      <path d="M19.07 4.93A10 10 0 0 0 6.99 3.34M4 6h.01M2.29 9.62A10 10 0 1 0 21.31 8.35"/>
      <path d="M16.24 7.76A6 6 0 1 0 8.23 16.67M12 18h.01M17.99 11.66A6 6 0 0 1 15.77 16.67"/>
      <circle cx="12" cy="12" r="2"/>
      <path d="m13.41 10.59 5.66-5.66"/>
    </symbol>
    <symbol id="ic-sun" viewBox="0 0 24 24">
      <circle cx="12" cy="12" r="4"/>
      <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/>
    </symbol>
    <symbol id="ic-moon" viewBox="0 0 24 24">
      <path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>
    </symbol>
    <symbol id="ic-eye" viewBox="0 0 24 24">
      <path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7Z"/>
      <circle cx="12" cy="12" r="3"/>
    </symbol>
    <symbol id="ic-phone-call" viewBox="0 0 24 24">
      <path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72c.127.96.361 1.903.7 2.81a2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45c.907.339 1.85.573 2.81.7A2 2 0 0 1 22 16.92z"/>
      <path d="M14.5 2a7.5 7.5 0 0 1 7.5 7.5M14.5 6a3.5 3.5 0 0 1 3.5 3.5"/>
    </symbol>
  </svg>

  <div class="container">
    <!-- Top Header -->
    <header class="header surface-card">
      <div class="brand">
        <div class="euicc-chip-mark" aria-hidden="true">
          <svg class="svg-icon lg"><use href="#ic-chip"></use></svg>
        </div>
        <div>
          <div class="brand-title">${safeAppName}</div>
          <div class="brand-sub">AES-256-GCM 零知识接码中枢</div>
        </div>
      </div>

      <div class="header-right">
        ${siblingSwitchHtml}
        <div class="theme-pills" role="group" aria-label="视觉主题切换">
          <button type="button" class="theme-pill" data-set-theme="titanium" aria-pressed="true">钛金</button>
          <button type="button" class="theme-pill" data-set-theme="bento" aria-pressed="false">精工</button>
          <button type="button" class="theme-pill" data-set-theme="tactical" aria-pressed="false">战术</button>
          <button type="button" class="theme-pill" data-set-theme="aurora" aria-pressed="false">极光</button>
          <button type="button" class="theme-pill" data-set-theme="nomad" aria-pressed="false">护照</button>
        </div>
        <button type="button" id="btnModeToggle" class="icon-btn" aria-label="切换明暗外观模式" title="切换明暗模式">
          <svg class="svg-icon" id="modeIcon"><use href="#ic-sun"></use></svg>
        </button>
        <div id="deviceStatus" class="status-badge warn" role="status" aria-live="polite">
          <span class="status-dot" aria-hidden="true"></span>
          <span id="deviceStatusText" class="tabular">正在连接...</span>
        </div>
      </div>
    </header>

    <!-- Channel & Quick Controls -->
    <div class="control-strip">
      <button type="button" class="channel-btn" id="channelChip" title="点击复制带解密密钥的完整专属链接">
        <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-link"></use></svg>
        <span>通道:</span>
        <strong id="channelName" class="tabular">未配置</strong>
      </button>
      <div class="controls">
        <button type="button" id="btnRefresh" class="btn-ctrl" title="立即同步最新短信 (快捷键 R)">
          <svg class="svg-icon sm spin-icon" aria-hidden="true"><use href="#ic-refresh"></use></svg>
          <span class="lbl">刷新</span>
        </button>
        <button type="button" id="btnAutoCopy" class="btn-ctrl" aria-pressed="false" title="新验证码到达时自动写入剪贴板">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-bolt"></use></svg>
          <span class="lbl">自动复制</span>
        </button>
        <button type="button" id="btnSound" class="btn-ctrl" aria-pressed="true" title="新短信合成提示音">
          <svg class="svg-icon sm" id="soundIcon" aria-hidden="true"><use href="#ic-volume"></use></svg>
          <span class="lbl" id="soundLabel">声音</span>
        </button>
        <button type="button" id="btnNotify" class="btn-ctrl" aria-pressed="false" title="浏览器系统桌面通知">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-bell"></use></svg>
          <span class="lbl">桌面提醒</span>
        </button>
        <button type="button" id="btnClearView" class="btn-ctrl" title="仅隐藏当前已显短信（不删除云端密文）">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-eraser"></use></svg>
          <span class="lbl">清屏</span>
        </button>
        <button type="button" id="btnKey" class="btn-ctrl" title="配置通道 ID 与解密密钥">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-key"></use></svg>
          <span class="lbl">密钥</span>
        </button>
      </div>
    </div>

    <!-- Persistent Security / Onboarding / Error Alert Banner -->
    <div id="secBanner" class="guide-banner" role="status" aria-live="polite">
      <div class="guide-lead">
        <svg class="svg-icon" id="secBannerIcon" aria-hidden="true"><use href="#ic-shield"></use></svg>
        <span id="secBannerText">端到端零知识解密已激活 (AES-256-GCM · 密钥仅驻留本地浏览器)</span>
      </div>
      <button type="button" class="guide-action" id="btnChangeKey">配置密钥</button>
    </div>

    <div id="pageAlert" class="guide-banner warn" role="alert" style="display:none;">
      <div class="guide-lead">
        <svg class="svg-icon" aria-hidden="true"><use href="#ic-alert"></use></svg>
        <span id="pageAlertText"></span>
      </div>
      <button type="button" class="guide-action" id="btnDismissAlert">知道了</button>
    </div>

    <!-- Search & Filter Toolbar -->
    <section class="toolbar surface-card" aria-label="短信搜索与卡槽筛选">
      <div class="search-wrap">
        <svg class="svg-icon search-icon" aria-hidden="true"><use href="#ic-search"></use></svg>
        <input type="search" id="searchInput" class="search-input" aria-label="搜索号码、验证码、运营商或短信正文" placeholder="搜索号码、验证码、运营商或短信内容... (按 / 聚焦)" autocomplete="off">
        <button type="button" id="btnSearchClear" class="search-clear" aria-label="清除搜索词" title="清除搜索">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-close"></use></svg>
        </button>
      </div>
      <div class="filter-row">
        <div class="filter-chips" id="filterChips" role="group" aria-label="短信分类筛选"></div>
        <div class="toolbar-meta">
          <span id="msgCountMeta" class="tabular">共 0 条</span>
          <button type="button" class="guide-action" id="btnRestoreView" style="display:none;">恢复全部</button>
        </div>
      </div>
    </section>

    <!-- Live SMS Stream -->
    <main class="sms-list" id="smsContainer">
      <div class="empty-state surface-card" id="emptyState">
        <div class="radar-ring" aria-hidden="true">
          <svg class="svg-icon lg"><use href="#ic-radar"></use></svg>
        </div>
        <p><strong id="emptyTitle">等待加密短信送达...</strong></p>
        <p id="emptyDesc" style="font-size:0.84rem;margin-top:6px;">手机收到短信或来电提醒后，将经零知识加密通道实时推送并在本页本地解密</p>
      </div>
    </main>

    <footer class="footer-hints">
      快捷键：<code>/</code> 搜索 · <code>R</code> 立即同步 · <code>Esc</code> 清除/关闭 · 零知识架构，密钥永不离开本地设备
    </footer>
  </div>

  <!-- Key & Full Share Link Modal -->
  <div class="modal-backdrop" id="keyModal" role="dialog" aria-modal="true" aria-labelledby="keyModalTitle">
    <div class="modal">
      <div class="modal-head">
        <div class="modal-head-title">
          <svg class="svg-icon lg" style="color:var(--primary)" aria-hidden="true"><use href="#ic-key"></use></svg>
          <h2 id="keyModalTitle">配置加密接码通道与密钥</h2>
        </div>
        <button type="button" class="icon-btn" id="btnCloseModalX" aria-label="关闭弹窗" style="min-width:38px;min-height:38px;padding:0">
          <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-close"></use></svg>
        </button>
      </div>
      <p class="modal-desc">
        支持<strong>直接粘贴 App 复制的整条分享链接</strong>（含 <code>?channel=...#key=...</code>），系统将自动拆解通道 ID 与 256-bit 解密密钥。
      </p>

      <div class="input-group">
        <label for="inputChannel">通道 ID (Channel ID)</label>
        <input type="text" id="inputChannel" class="input-control tabular" style="padding-right:12px;" placeholder="如: ch_roam_01（粘贴完整链接可自动提取）" autocomplete="off">
      </div>

      <div class="input-group">
        <label for="inputKey">AES-256 解密密钥（64 位 Hex / 32 字节 Base64 / 完整分享链接）</label>
        <div class="secret-field-wrap">
          <input type="password" id="inputKey" class="input-control tabular" aria-describedby="modalAlert" placeholder="粘贴完整链接或 64 位 Hex 密钥" autocomplete="off">
          <button type="button" id="btnToggleKeyVis" class="eye-toggle" aria-label="显示或隐藏密钥">
            <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-eye"></use></svg>
          </button>
        </div>
        <div id="modalAlert" class="inline-alert" role="alert" aria-live="assertive"></div>
      </div>

      <p style="font-size:0.76rem;color:var(--text-secondary);">
        安全承诺：解密密钥仅写入本地 URL Fragment (<code>#key=...</code>)，浏览器发起任何网络请求时均不会携带该片段。
      </p>

      <div class="modal-actions">
        <button type="button" class="btn-secondary" id="btnCancelModal">取消</button>
        <button type="button" class="btn-primary" id="btnSaveKey">保存并激活解密</button>
      </div>
    </div>
  </div>

  <div class="toast" id="toast" role="status" aria-live="polite">已复制到剪贴板</div>

  <script>
    const APP_BRAND_NAME = ${JSON.stringify(appName)};
    const APP_MENU_GUIDE = ${JSON.stringify(menuGuidePath)};
    const BASE_TITLE = APP_BRAND_NAME + ' 零知识接码中枢';
    const PREF_KEY = 'esim_roampilot_sms_prefs_v3';
    const OTP_FRESH_WINDOW_MS = 10 * 60 * 1000;

    function loadPrefs() {
      try {
        return JSON.parse(localStorage.getItem(PREF_KEY) || '{}') || {};
      } catch (_) {
        return {};
      }
    }
    function savePrefs(patch) {
      try {
        const next = { ...loadPrefs(), ...patch };
        localStorage.setItem(PREF_KEY, JSON.stringify(next));
      } catch (_) {}
    }

    const savedPrefs = loadPrefs();
    const tgWebApp = window.Telegram && window.Telegram.WebApp ? window.Telegram.WebApp : null;

    const state = {
      theme: savedPrefs.theme || 'titanium',
      mode: savedPrefs.mode || (tgWebApp && tgWebApp.colorScheme ? tgWebApp.colorScheme : 'dark'),
      channel: '',
      keyRaw: '',
      cryptoKey: null,
      tokenHex: '',
      soundEnabled: savedPrefs.soundEnabled !== false,
      autoCopyOtp: savedPrefs.autoCopyOtp === true,
      notifyEnabled:
        savedPrefs.notifyEnabled === true &&
        'Notification' in window &&
        Notification.permission === 'granted',
      onlyOtp: false,
      slotFilter: 'all',
      searchQuery: '',
      clearedBefore: 0,
      unreadCount: 0,
      latestOtp: '',
      seenIds: new Set(),
      newestServerTs: 0,
      items: [],
      byId: new Map(),
      initialPollDone: false,
      pollInFlight: false,
      consecutiveFailures: 0,
      authPending403: false,
      lastPollOkAt: 0,
      lastHeartbeat: null,
      lastHeartbeatMeta: null,
      pollTimer: null,
      hiddenSince: document.hidden ? Date.now() : 0,
      lastActivityAt: Date.now(),
      backgroundPaused: false,
    };

    const dom = {
      html: document.documentElement,
      modeIcon: document.getElementById('modeIcon'),
      btnModeToggle: document.getElementById('btnModeToggle'),
      channelName: document.getElementById('channelName'),
      channelChip: document.getElementById('channelChip'),
      deviceStatus: document.getElementById('deviceStatus'),
      deviceStatusText: document.getElementById('deviceStatusText'),
      secBanner: document.getElementById('secBanner'),
      secBannerIcon: document.getElementById('secBannerIcon'),
      secBannerText: document.getElementById('secBannerText'),
      pageAlert: document.getElementById('pageAlert'),
      pageAlertText: document.getElementById('pageAlertText'),
      btnDismissAlert: document.getElementById('btnDismissAlert'),
      smsContainer: document.getElementById('smsContainer'),
      emptyState: document.getElementById('emptyState'),
      emptyTitle: document.getElementById('emptyTitle'),
      emptyDesc: document.getElementById('emptyDesc'),
      searchInput: document.getElementById('searchInput'),
      btnSearchClear: document.getElementById('btnSearchClear'),
      filterChips: document.getElementById('filterChips'),
      msgCountMeta: document.getElementById('msgCountMeta'),
      btnRestoreView: document.getElementById('btnRestoreView'),
      btnRefresh: document.getElementById('btnRefresh'),
      btnAutoCopy: document.getElementById('btnAutoCopy'),
      btnSound: document.getElementById('btnSound'),
      soundIcon: document.getElementById('soundIcon'),
      soundLabel: document.getElementById('soundLabel'),
      btnNotify: document.getElementById('btnNotify'),
      btnClearView: document.getElementById('btnClearView'),
      btnKey: document.getElementById('btnKey'),
      btnChangeKey: document.getElementById('btnChangeKey'),
      keyModal: document.getElementById('keyModal'),
      inputChannel: document.getElementById('inputChannel'),
      inputKey: document.getElementById('inputKey'),
      btnToggleKeyVis: document.getElementById('btnToggleKeyVis'),
      modalAlert: document.getElementById('modalAlert'),
      btnCancelModal: document.getElementById('btnCancelModal'),
      btnSaveKey: document.getElementById('btnSaveKey'),
      toast: document.getElementById('toast'),
    };

    function applyThemeAndMode(theme, mode) {
      const validThemes = ['titanium', 'tactical', 'bento', 'aurora', 'nomad'];
      state.theme = validThemes.includes(theme) ? theme : 'titanium';
      state.mode = mode === 'light' ? 'light' : 'dark';
      dom.html.setAttribute('data-theme', state.theme);
      dom.html.setAttribute('data-mode', state.mode);
      dom.modeIcon.innerHTML =
        state.mode === 'dark' ? '<use href="#ic-sun"></use>' : '<use href="#ic-moon"></use>';
      document.querySelectorAll('[data-set-theme]').forEach((btn) => {
        btn.setAttribute(
          'aria-pressed',
          btn.getAttribute('data-set-theme') === state.theme ? 'true' : 'false',
        );
      });
      if (tgWebApp) {
        try {
          const bgHex = state.mode === 'light' ? '#F3F4F8' : '#07090E';
          const hdrHex = state.mode === 'light' ? '#FFFFFF' : '#131824';
          if (typeof tgWebApp.setBackgroundColor === 'function') tgWebApp.setBackgroundColor(bgHex);
          if (typeof tgWebApp.setHeaderColor === 'function') tgWebApp.setHeaderColor(hdrHex);
        } catch (_) {}
      }
      savePrefs({ theme: state.theme, mode: state.mode });
    }

    function showPageAlert(message) {
      dom.pageAlertText.textContent = message;
      dom.pageAlert.style.display = 'flex';
    }

    function setModalAlert(message, isOk = false) {
      if (!message) {
        dom.modalAlert.textContent = '';
        dom.modalAlert.className = 'inline-alert';
        dom.inputKey.removeAttribute('aria-invalid');
        return;
      }
      dom.modalAlert.textContent = message;
      dom.modalAlert.className = isOk ? 'inline-alert ok show' : 'inline-alert show';
      if (isOk) {
        dom.inputKey.removeAttribute('aria-invalid');
      } else {
        dom.inputKey.setAttribute('aria-invalid', 'true');
      }
    }

    // Parse full share URL (?channel=...#key=...) OR raw secret key
    function tryExtractShareUrl(rawInput) {
      const text = String(rawInput || '').trim();
      if (!text) return null;
      const lower = text.toLowerCase();
      if (
        text.includes('channel=') ||
        text.includes('#key=') ||
        lower.startsWith('https://') ||
        lower.startsWith('http://')
      ) {
        try {
          const parsed = new URL(text, window.location.origin);
          const ch = (parsed.searchParams.get('channel') || '').trim();
          let hash = parsed.hash.replace(/^#/, '').trim();
          if (hash.startsWith('key=')) hash = decodeURIComponent(hash.slice(4));
          const qKey = (parsed.searchParams.get('key') || '').trim();
          const keyCandidate = hash || qKey;
          if (ch || keyCandidate) {
            return { channel: ch, key: keyCandidate };
          }
        } catch (_) {}
      }
      const inlineMatch = /(?:[?&]channel=([a-zA-Z0-9_-]{4,64}))?[^#]*#(?:key=)?([A-Za-z0-9+/=_-]{32,96})/.exec(text);
      if (inlineMatch) {
        return { channel: inlineMatch[1] || '', key: inlineMatch[2] || '' };
      }
      return null;
    }

    function triggerHapticSuccess() {
      try {
        if (tgWebApp && tgWebApp.HapticFeedback && typeof tgWebApp.HapticFeedback.notificationOccurred === 'function') {
          tgWebApp.HapticFeedback.notificationOccurred('success');
        }
      } catch (_) {}
    }

    let sharedAudioCtx = null;
    function playChime() {
      if (!state.soundEnabled) return;
      try {
        const AudioCtx = window.AudioContext || window.webkitAudioContext;
        if (!AudioCtx) return;
        if (!sharedAudioCtx || sharedAudioCtx.state === 'closed') {
          sharedAudioCtx = new AudioCtx();
        }
        if (sharedAudioCtx.state === 'suspended') {
          sharedAudioCtx.resume().catch(() => {});
        }
        const ctx = sharedAudioCtx;
        const osc = ctx.createOscillator();
        const gain = ctx.createGain();
        osc.type = 'sine';
        osc.frequency.setValueAtTime(587.33, ctx.currentTime);
        osc.frequency.exponentialRampToValueAtTime(880, ctx.currentTime + 0.12);
        gain.gain.setValueAtTime(0.18, ctx.currentTime);
        gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.4);
        osc.connect(gain);
        gain.connect(ctx.destination);
        osc.start();
        osc.stop(ctx.currentTime + 0.45);
      } catch (_) {}
    }

    let toastTimer = null;
    function showToast(text) {
      dom.toast.textContent = text;
      dom.toast.classList.add('show');
      if (toastTimer) clearTimeout(toastTimer);
      toastTimer = setTimeout(() => dom.toast.classList.remove('show'), 2400);
    }

    async function copyText(text) {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        try {
          await navigator.clipboard.writeText(text);
          triggerHapticSuccess();
          return true;
        } catch (_) {}
      }
      try {
        const ta = document.createElement('textarea');
        ta.value = text;
        ta.setAttribute('readonly', '');
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        const ok = document.execCommand('copy');
        document.body.removeChild(ta);
        if (ok) triggerHapticSuccess();
        return ok;
      } catch (_) {
        return false;
      }
    }

    async function sha256Hex(buffer) {
      const digest = await crypto.subtle.digest('SHA-256', buffer);
      return Array.from(new Uint8Array(digest))
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('');
    }

    function parseKeyBytes(str) {
      const clean = String(str || '').trim();
      if (/^[a-fA-F0-9]{64}$/.test(clean)) {
        const arr = new Uint8Array(32);
        for (let i = 0; i < 32; i++) arr[i] = parseInt(clean.substr(i * 2, 2), 16);
        return arr;
      }
      try {
        const normalized = clean.replace(/-/g, '+').replace(/_/g, '/');
        const padded = normalized + '='.repeat((4 - (normalized.length % 4)) % 4);
        const bin = atob(padded);
        if (bin.length === 32) {
          const arr = new Uint8Array(32);
          for (let i = 0; i < 32; i++) arr[i] = bin.charCodeAt(i);
          return arr;
        }
      } catch (_) {}
      return null;
    }

    function base64ToUint8(b64) {
      const bin = atob(b64);
      const arr = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);
      return arr;
    }

    async function initCryptoKey(keyBytes) {
      return await crypto.subtle.importKey('raw', keyBytes, { name: 'AES-GCM' }, false, ['decrypt']);
    }

    async function decryptPayload(ivBase64, ciphertextBase64) {
      if (!state.cryptoKey) throw new Error('no_key');
      const iv = base64ToUint8(ivBase64);
      const data = base64ToUint8(ciphertextBase64);
      const decrypted = await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, state.cryptoKey, data);
      return JSON.parse(new TextDecoder('utf-8').decode(decrypted));
    }

    const CALL_SENDER_PREFIX_RE = new RegExp(
      '^(?:' + String.fromCodePoint(0x1f4de) + '\\\\s*)?来电\\\\s*[:·：]\\\\s*',
    );
    const API_POLL_PATH =
      window.location.pathname.replace(/\\/+$/, '') === '/roampilot'
        ? '/roampilot/api/poll'
        : '/api/poll';

    function parseCallAlertMeta(msg) {
      const rawSender = String((msg && msg.sender) || '').trim();
      const rawBody = String((msg && msg.body) || '').trim();
      const isCall =
        (msg && msg.type === 'call') ||
        CALL_SENDER_PREFIX_RE.test(rawSender) ||
        /^收到(?:外接卡\\s*VoWiFi\\s*)?呼入(?:电话振铃提醒|来电)/.test(rawBody);
      if (!isCall) return null;
      const caller = rawSender.replace(CALL_SENDER_PREFIX_RE, '').trim() || '未知号码';
      return { caller, copyable: /[0-9]/.test(caller) };
    }

    function normalizeMatchedOtp(raw) {
      if (raw && raw.length > 2 && raw[1] === '-' && (raw[0] < 'A' || raw[0] > 'Z')) {
        return raw.slice(2);
      }
      return raw;
    }

    function stripOtpPrefix(raw) {
      return String(raw || '').trim().replace(/^[A-Za-z]-/, '');
    }

    function extractOtp(body) {
      if (!body) return null;
      const kw = /(?:验证码|驗證碼|校验码|动态码|安全码|认证码|認証コード|確認コード|코드|(?<![A-Za-z])(?:verification\\s*code|security\\s*code|auth(?:entication)?\\s*code|confirmation\\s*code|login\\s*code|passcode|one-time\\s*password|otp|pin|code)\\b)[^\\d\\r\\n]{0,20}?((?:(?<![A-Za-z])[A-Z]-)?[0-9]{4,8})(?![0-9])/i.exec(body);
      if (kw && kw[1]) return normalizeMatchedOtp(kw[1]);
      const pref = /\\b([A-Z]-[0-9]{4,8})\\b/.exec(body);
      if (pref && pref[1]) return pref[1];
      const stand = /(?<![0-9+¥￥$€£₩#.-])([0-9]{4,8})(?![0-9.%元圆块角分])/g;
      const currBefore = /(?:[¥￥$€£₩#]|尾号|尾號|ending\\s+in|(?:\\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD|NT\\$)))\\s*$/i;
      const currAfter = /^\\s*(?:元|圆|块|角|分|\\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD)\\b)/i;
      let match;
      const candidates = [];
      while ((match = stand.exec(body)) !== null) {
        const before = body.slice(0, match.index);
        const after = body.slice(match.index + match[0].length);
        if (currBefore.test(before) || currAfter.test(after)) continue;
        if (!/^(?:199[0-9]|20[0-2][0-9]|203[0-5])$/.test(match[1])) {
          candidates.push(match[1]);
        }
      }
      if (candidates.length === 0) return null;
      return candidates.find((c) => c.length === 6) || candidates[0];
    }

    function inferIsoBadge(sender, carrier) {
      const s = String(sender || '').replace(CALL_SENDER_PREFIX_RE, '').trim();
      const c = String(carrier || '').toUpperCase();
      if (s.startsWith('+852') || /\\bHK\\b|HONG\\s*KONG|CSL|3HK|CMHK|CLUB\\s*SIM|SMARTONE/.test(c)) return 'HK';
      if (s.startsWith('+853') || /\\bMO\\b|MACAU|CTM/.test(c)) return 'MO';
      if (s.startsWith('+886') || /\\bTW\\b|TAIWAN|CHUNGHWA|FET|TAIWAN\\s*MOBILE/.test(c)) return 'TW';
      if (s.startsWith('+44') || /\\bUK\\b|\\bGB\\b|VODAFONE|VOXI|GIFFGAFF|THREE|\\bEE\\b|\\bO2\\b/.test(c)) return 'GB';
      if (s.startsWith('+1') || /\\bUS\\b|\\bUSA\\b|T-MOBILE|AT&T|VERIZON|ULTRA|TELLO/.test(c)) return 'US';
      if (s.startsWith('+81') || /\\bJP\\b|DOCOMO|KDDI|SOFTBANK|RAKUTEN|POVO/.test(c)) return 'JP';
      if (s.startsWith('+82') || /\\bKR\\b|SKT|\\bKT\\b|LG\\s*U/.test(c)) return 'KR';
      if (s.startsWith('+65') || /\\bSG\\b|SINGTEL|STARHUB|ESKIMO|\\bM1\\b/.test(c)) return 'SG';
      if (s.startsWith('+86') || /\\bCN\\b|UNICOM|CMCC|CHINA\\s*MOBILE|CHINA\\s*TELECOM/.test(c)) return 'CN';
      if (s.startsWith('+372') || /\\bEE\\b|ELISA|TELIA|TELE2/.test(c)) return 'EE';
      if (s.startsWith('+995') || /\\bGE\\b|MAGTI|SILKNET/.test(c)) return 'GE';
      if (s.startsWith('+49') || /\\bDE\\b|TELEKOM|CONGSTAR/.test(c)) return 'DE';
      if (s.startsWith('+33') || /\\bFR\\b|ORANGE|BOUYGUES|FREE/.test(c)) return 'FR';
      if (s.startsWith('+48') || /\\bPL\\b|PLUS|PLAY/.test(c)) return 'PL';
      if (s.startsWith('+31') || /\\bNL\\b|KPN/.test(c)) return 'NL';
      if (s.startsWith('+34') || /\\bES\\b|MOVISTAR/.test(c)) return 'ES';
      if (s.startsWith('+39') || /\\bIT\\b|TIM|ILIAD/.test(c)) return 'IT';
      if (s.startsWith('+41') || /\\bCH\\b|SWISSCOM|SUNRISE/.test(c)) return 'CH';
      if (s.startsWith('+43') || /\\bAT\\b|\\bA1\\b/.test(c)) return 'AT';
      if (s.startsWith('+351') || /\\bPT\\b|MEO|NOS/.test(c)) return 'PT';
      if (s.startsWith('+353') || /\\bIE\\b|EIR/.test(c)) return 'IE';
      if (s.startsWith('+358') || /\\bFI\\b|DNA/.test(c)) return 'FI';
      if (s.startsWith('+971') || /\\bAE\\b|ETISALAT|\\bDU\\b/.test(c)) return 'AE';
      if (s.startsWith('+63') || /\\bPH\\b|GLOBE|SMART|DITO/.test(c)) return 'PH';
      if (s.startsWith('+66') || /\\bTH\\b|AIS|TRUE|DTAC/.test(c)) return 'TH';
      if (s.startsWith('+60') || /\\bMY\\b|MAXIS|CELCOM|DIGI/.test(c)) return 'MY';
      if (s.startsWith('+84') || /\\bVN\\b|VIETTEL|VINAPHONE/.test(c)) return 'VN';
      if (s.startsWith('+62') || /\\bID\\b|TELKOMSEL/.test(c)) return 'ID';
      if (s.startsWith('+61') || /\\bAU\\b|TELSTRA|OPTUS/.test(c)) return 'AU';
      if (s.startsWith('+64') || /\\bNZ\\b|SPARK/.test(c)) return 'NZ';
      return 'INTL';
    }

    function formatTime(epoch) {
      if (!epoch) return '';
      const diff = Math.max(0, Math.floor((Date.now() - epoch) / 1000));
      if (diff < 15) return '刚刚';
      if (diff < 60) return diff + 's 前';
      if (diff < 3600) return Math.floor(diff / 60) + 'm 前';
      if (diff < 86400) return Math.floor(diff / 3600) + 'h 前';
      const d = new Date(epoch);
      return (
        String(d.getMonth() + 1).padStart(2, '0') +
        '-' +
        String(d.getDate()).padStart(2, '0') +
        ' ' +
        d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hour12: false })
      );
    }

    function computeFreshness(ts) {
      const elapsed = Math.max(0, Date.now() - (Number(ts) || 0));
      if (elapsed >= OTP_FRESH_WINDOW_MS) {
        return { pct: 0, label: '已超 10m 有效期', cls: 'expired' };
      }
      const remainMs = OTP_FRESH_WINDOW_MS - elapsed;
      const pct = Math.max(2, Math.min(100, Math.round((remainMs / OTP_FRESH_WINDOW_MS) * 100)));
      const totalSec = Math.ceil(remainMs / 1000);
      const mm = String(Math.floor(totalSec / 60)).padStart(2, '0');
      const ss = String(totalSec % 60).padStart(2, '0');
      return {
        pct,
        label: '鲜活余量 ' + mm + ':' + ss,
        cls: pct < 35 ? 'aging' : '',
      };
    }

    function renderSplitKeycaps(otp) {
      const raw = String(otp || '').trim();
      const dashIdx = raw.indexOf('-');
      const out = [];
      let digitsStr = raw;
      if (dashIdx > 0 && dashIdx < raw.length - 1) {
        out.push('<span class="keycap-prefix tabular">' + escapeHtml(raw.slice(0, dashIdx + 1)) + '</span>');
        digitsStr = raw.slice(dashIdx + 1);
      }
      const digits = digitsStr.split('');
      const mid = digits.length >= 4 ? Math.ceil(digits.length / 2) : digits.length;
      for (let i = 0; i < digits.length; i++) {
        if (i === mid && digits.length >= 4) {
          out.push('<span class="keycap-sep" aria-hidden="true">&bull;</span>');
        }
        out.push('<kbd class="keycap">' + escapeHtml(digits[i]) + '</kbd>');
      }
      return out.join('');
    }

    function escapeHtml(str) {
      return String(str || '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
    }

    function getSlotLabel(msg) {
      const slotStr = msg.slot ? 'SIM ' + msg.slot : '';
      const carrierStr = msg.carrier ? (slotStr ? ' · ' : '') + msg.carrier : '';
      return (slotStr + carrierStr).trim();
    }

    function updateDocumentTitle() {
      if (state.unreadCount > 0) {
        const otpHint = state.latestOtp ? ' 验证码 ' + state.latestOtp : ' 新短信';
        document.title = '(' + state.unreadCount + ')' + otpHint + ' - ' + APP_BRAND_NAME;
      } else {
        document.title = BASE_TITLE;
      }
    }

    function setSecBanner(kind, text) {
      dom.secBanner.className =
        kind === 'ok' ? 'guide-banner' : kind === 'warn' ? 'guide-banner warn' : 'guide-banner error';
      dom.secBanner.setAttribute('role', kind === 'ok' ? 'status' : 'alert');
      dom.secBannerIcon.innerHTML =
        kind === 'ok' ? '<use href="#ic-shield"></use>' : '<use href="#ic-alert"></use>';
      dom.secBannerText.textContent = text;
    }

    function updateStatusBadge(kind, text, tooltip) {
      dom.deviceStatus.className =
        kind === 'ok'
          ? 'status-badge'
          : kind === 'warn'
            ? 'status-badge warn'
            : 'status-badge offline';
      dom.deviceStatusText.textContent = text;
      if (tooltip) dom.deviceStatus.title = tooltip;
    }

    function refreshLiveStatus() {
      if (!state.cryptoKey) {
        updateStatusBadge('warn', '待配置密钥', '请先粘贴接码分享链接或解密密钥');
        return;
      }
      if (state.authPending403) {
        if (state.items.length === 0) {
          updateStatusBadge('warn', '等待首推激活', '云端尚未收到手机首次握手推送');
          setSecBanner(
            'warn',
            '通道待手机首推激活 (HTTP 403)：请在手机 App「' +
              APP_MENU_GUIDE +
              '」点击一次『发送测试短信』建立鉴权，或核对通道 ID 与密钥。',
          );
        } else {
          updateStatusBadge('offline', '密钥不匹配 (403)', '当前密钥与云端通道不一致');
          setSecBanner(
            'error',
            '鉴权未通过 (HTTP 403)：当前浏览器密钥与云端通道不一致，请点击右侧『配置密钥』重新粘贴完整分享链接。',
          );
        }
        return;
      }
      setSecBanner('ok', '端到端零知识解密已激活 (AES-256-GCM · 密钥仅驻留本地浏览器)');
      if (state.consecutiveFailures >= 2) {
        updateStatusBadge('offline', '链路重试中', '轮询云端通道暂时超时，正在自动重连');
        return;
      }
      if (state.lastHeartbeat && Date.now() - (state.lastHeartbeat.timestamp || 0) < 90000) {
        let detail = '终端在线';
        const meta = state.lastHeartbeatMeta;
        if (meta && meta.battery) detail += ' · ' + meta.battery + '%';
        if (meta && meta.carrier) detail += ' · ' + meta.carrier;
        updateStatusBadge('ok', detail, '已收到手机加密实时心跳');
        return;
      }
      if (state.lastPollOkAt > 0) {
        const newestTs = state.items.length > 0 ? state.items[0].timestamp : 0;
        const activeHint = newestTs ? ' · ' + formatTime(newestTs) : '';
        updateStatusBadge('ok', '加密监听中' + activeHint, '通道同步正常');
      }
    }

    function getVisibleItems() {
      const q = state.searchQuery.trim().toLowerCase();
      return state.items.filter((msg) => {
        if (state.clearedBefore && (msg.timestamp || 0) <= state.clearedBefore) return false;
        if (state.onlyOtp && !msg._otp) return false;
        if (state.slotFilter !== 'all' && msg._slotLabel !== state.slotFilter) return false;
        if (q) {
          const hay = (
            (msg.sender || '') +
            ' ' +
            (msg.body || '') +
            ' ' +
            (msg._otp || '') +
            ' ' +
            (msg._slotLabel || '')
          ).toLowerCase();
          if (!hay.includes(q)) return false;
        }
        return true;
      });
    }

    function renderFilterChips() {
      const nonCleared = state.items.filter(
        (m) => !state.clearedBefore || (m.timestamp || 0) > state.clearedBefore,
      );
      const otpCount = nonCleared.filter((m) => Boolean(m._otp)).length;
      const slotCounts = new Map();
      for (const m of nonCleared) {
        if (m._slotLabel) {
          slotCounts.set(m._slotLabel, (slotCounts.get(m._slotLabel) || 0) + 1);
        }
      }
      if (state.slotFilter !== 'all' && !slotCounts.has(state.slotFilter)) {
        state.slotFilter = 'all';
      }

      const parts = [];
      parts.push(
        '<button type="button" class="filter-chip tabular ' +
          (!state.onlyOtp && state.slotFilter === 'all' ? 'active' : '') +
          '" data-filter-type="reset">全部 (' +
          nonCleared.length +
          ')</button>',
      );
      parts.push(
        '<button type="button" class="filter-chip tabular ' +
          (state.onlyOtp ? 'active' : '') +
          '" data-filter-type="otp">仅验证码 (' +
          otpCount +
          ')</button>',
      );
      for (const [slotLabel, count] of slotCounts.entries()) {
        const active = state.slotFilter === slotLabel ? 'active' : '';
        parts.push(
          '<button type="button" class="filter-chip tabular ' +
            active +
            '" data-filter-type="slot" data-slot="' +
            escapeHtml(slotLabel) +
            '">' +
            escapeHtml(slotLabel) +
            ' (' +
            count +
            ')</button>',
        );
      }
      dom.filterChips.innerHTML = parts.join('');
    }

    function buildCardHtml(msg) {
      const callMeta = msg._callMeta;
      const otp = callMeta ? null : msg._otp;
      let bodyHtml = escapeHtml(msg.body);
      if (otp) {
        const escapedOtp = escapeHtml(otp);
        bodyHtml = bodyHtml
          .split(escapedOtp)
          .join('<span class="highlight-otp">' + escapedOtp + '</span>');
      }
      const ts = Number(msg.timestamp) || Date.now();
      const fresh = otp ? computeFreshness(ts) : null;
      const callHtml = callMeta
        ? '<div class="call-cabin">' +
          '<div class="call-lead">' +
          '<span class="call-icon-box" aria-hidden="true"><svg class="svg-icon"><use href="#ic-phone-call"></use></svg></span>' +
          '<div><div class="call-tag tabular">INCOMING CALL · 呼入来电振铃</div>' +
          '<div class="call-number tabular">' +
          escapeHtml(callMeta.caller) +
          '</div></div>' +
          '</div>' +
          (callMeta.copyable
            ? '<button class="btn-copy-otp" type="button" data-action="copy-caller" data-caller="' +
              escapeHtml(callMeta.caller) +
              '"><svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg><span>复制号码</span></button>'
            : '') +
          '</div>'
        : '';
      const otpHtml = otp
        ? '<div class="otp-cabin">' +
          '<div class="otp-top">' +
          '<div class="keycap-row" aria-label="验证码 ' +
          escapeHtml(otp) +
          '">' +
          renderSplitKeycaps(otp) +
          '</div>' +
          '<button class="btn-copy-otp" type="button" data-action="copy-otp" data-otp="' +
          escapeHtml(stripOtpPrefix(otp)) +
          '">' +
          '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>' +
          '<span>复制验证码</span>' +
          '</button>' +
          '</div>' +
          '<div class="freshness-wrap" data-fresh-ts="' +
          ts +
          '">' +
          '<div class="freshness-meta">' +
          '<span>10 分钟验证码鲜活度</span>' +
          '<span class="freshness-label tabular">' +
          escapeHtml(fresh.label) +
          '</span>' +
          '</div>' +
          '<div class="freshness-track"><div class="freshness-fill ' +
          fresh.cls +
          '" style="width:' +
          fresh.pct +
          '%"></div></div>' +
          '</div>' +
          '</div>'
        : '';
      const slotTag = msg._slotLabel
        ? '<span class="slot-tag">' + escapeHtml(msg._slotLabel) + '</span>'
        : '';
      const displaySender = callMeta ? '呼入来电 · ' + callMeta.caller : (msg.sender || '未知发送方');
      const iso = inferIsoBadge(callMeta ? callMeta.caller : msg.sender, msg.carrier);
      const timeTitle = escapeHtml(new Date(ts).toLocaleString());

      return (
        '<article class="sms-card surface-card ' +
        (otp || callMeta ? 'has-otp' : '') +
        '" data-id="' +
        escapeHtml(msg.id) +
        '">' +
        '<div class="card-head">' +
        '<div class="sender-group">' +
        '<span class="iso-badge tabular">' +
        escapeHtml(iso) +
        '</span>' +
        '<span class="sender tabular">' +
        escapeHtml(displaySender) +
        '</span>' +
        slotTag +
        '</div>' +
        '<div class="card-head-right">' +
        '<span class="time tabular" data-ts="' +
        ts +
        '" title="' +
        timeTitle +
        '">' +
        escapeHtml(formatTime(ts)) +
        '</span>' +
        '<button class="btn-copy-body" type="button" data-action="copy-body" data-id="' +
        escapeHtml(msg.id) +
        '" title="复制整条原文">' +
        '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>' +
        '<span>复制全文</span>' +
        '</button>' +
        '</div>' +
        '</div>' +
        callHtml +
        otpHtml +
        '<div class="sms-body">' +
        bodyHtml +
        '</div>' +
        '</article>'
      );
    }

    function renderList() {
      renderFilterChips();
      const visible = getVisibleItems();
      const totalNonCleared = state.items.filter(
        (m) => !state.clearedBefore || (m.timestamp || 0) > state.clearedBefore,
      ).length;
      dom.msgCountMeta.textContent =
        visible.length === totalNonCleared
          ? '共 ' + visible.length + ' 条'
          : '显示 ' + visible.length + ' / ' + totalNonCleared + ' 条';
      dom.btnRestoreView.style.display = state.clearedBefore > 0 ? 'inline-flex' : 'none';

      if (visible.length === 0) {
        const hasFilter =
          Boolean(state.searchQuery.trim()) || state.onlyOtp || state.slotFilter !== 'all';
        dom.emptyTitle.textContent = hasFilter
          ? '没有匹配的短信记录'
          : state.clearedBefore > 0
            ? '当前视图已清空'
            : '等待加密短信送达...';
        dom.emptyDesc.textContent = hasFilter
          ? '尝试清空搜索词或切换上方卡槽筛选条件'
          : state.clearedBefore > 0
            ? '新到达的短信将继续实时显示，也可点击右上角「恢复全部」查看历史'
            : '手机收到短信或来电提醒后，将经零知识加密通道实时推送并在本页本地解密';
        dom.emptyState.style.display = '';
        dom.smsContainer.innerHTML = '';
        dom.smsContainer.appendChild(dom.emptyState);
        return;
      }

      dom.emptyState.style.display = 'none';
      dom.smsContainer.innerHTML = visible.map(buildCardHtml).join('');
    }

    function tickFreshnessAndTimes() {
      if (document.hidden) return;
      const freshNodes = dom.smsContainer.querySelectorAll('.freshness-wrap[data-fresh-ts]');
      for (const wrap of freshNodes) {
        const ts = Number(wrap.getAttribute('data-fresh-ts'));
        const f = computeFreshness(ts);
        const lbl = wrap.querySelector('.freshness-label');
        const fill = wrap.querySelector('.freshness-fill');
        if (lbl) lbl.textContent = f.label;
        if (fill) {
          fill.style.width = f.pct + '%';
          fill.className = 'freshness-fill' + (f.cls ? ' ' + f.cls : '');
        }
      }
      const timeNodes = dom.smsContainer.querySelectorAll('.time[data-ts]');
      for (const el of timeNodes) {
        const ts = Number(el.getAttribute('data-ts'));
        if (ts > 0) el.textContent = formatTime(ts);
      }
    }

    dom.smsContainer.addEventListener('click', async (event) => {
      const btn =
        event.target && event.target.closest ? event.target.closest('button[data-action]') : null;
      if (!btn) return;
      const action = btn.getAttribute('data-action');
      if (action === 'copy-otp') {
        const code = btn.getAttribute('data-otp');
        if (!code) return;
        if (await copyText(code)) {
          btn.innerHTML =
            '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-check"></use></svg><span>已复制</span>';
          btn.classList.add('copied');
          showToast('验证码 ' + code + ' 已复制');
          setTimeout(() => {
            btn.innerHTML =
              '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg><span>复制验证码</span>';
            btn.classList.remove('copied');
          }, 2000);
        }
      } else if (action === 'copy-caller') {
        const caller = btn.getAttribute('data-caller');
        if (!caller) return;
        if (await copyText(caller)) {
          btn.innerHTML =
            '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-check"></use></svg><span>已复制</span>';
          btn.classList.add('copied');
          showToast('主叫号码 ' + caller + ' 已复制');
          setTimeout(() => {
            btn.innerHTML =
              '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg><span>复制号码</span>';
            btn.classList.remove('copied');
          }, 2000);
        }
      } else if (action === 'copy-body') {
        const id = btn.getAttribute('data-id');
        const msg = id ? state.byId.get(id) : null;
        if (!msg) return;
        if (await copyText(msg.body || '')) {
          btn.innerHTML =
            '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-check"></use></svg><span>已复制</span>';
          btn.classList.add('copied');
          showToast('已复制整条短信');
          setTimeout(() => {
            btn.innerHTML =
              '<svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg><span>复制全文</span>';
            btn.classList.remove('copied');
          }, 1800);
        }
      }
    });

    dom.filterChips.addEventListener('click', (event) => {
      const chip =
        event.target && event.target.closest ? event.target.closest('.filter-chip') : null;
      if (!chip) return;
      const type = chip.getAttribute('data-filter-type');
      if (type === 'reset') {
        state.onlyOtp = false;
        state.slotFilter = 'all';
      } else if (type === 'otp') {
        state.onlyOtp = !state.onlyOtp;
      } else if (type === 'slot') {
        const slot = chip.getAttribute('data-slot') || 'all';
        state.slotFilter = state.slotFilter === slot ? 'all' : slot;
      }
      renderList();
    });

    async function processEncryptedItem(item, isNewArrival = false) {
      if (!item || !item.id || state.seenIds.has(item.id)) return false;
      state.seenIds.add(item.id);

      try {
        const decrypted = await decryptPayload(item.iv, item.ciphertext);
        decrypted.id = item.id;
        decrypted.timestamp = item.timestamp || decrypted.timestamp || Date.now();
        decrypted._callMeta = parseCallAlertMeta(decrypted);
        decrypted._otp = decrypted._callMeta ? null : (decrypted.otp || extractOtp(decrypted.body));
        decrypted._slotLabel = getSlotLabel(decrypted);

        state.byId.set(decrypted.id, decrypted);
        state.items.push(decrypted);
        state.items.sort((a, b) => (b.timestamp || 0) - (a.timestamp || 0));

        if (isNewArrival) {
          playChime();
          const otp = decrypted._otp;
          if (document.hidden) {
            state.unreadCount += 1;
            if (otp) state.latestOtp = otp;
            updateDocumentTitle();
          } else if (state.autoCopyOtp && otp) {
            const digitsOnly = stripOtpPrefix(otp);
            if (await copyText(digitsOnly)) showToast('已自动复制验证码 ' + digitsOnly);
          }
          if (
            state.notifyEnabled &&
            'Notification' in window &&
            Notification.permission === 'granted'
          ) {
            new Notification('新验证码: ' + (otp || decrypted.sender || '新短信'), {
              body: decrypted.body,
              icon: 'data:image/svg+xml,${faviconSvg}',
            });
          }
        }
        return true;
      } catch (e) {
        console.warn('Decryption failed for item', item.id, e);
        return false;
      }
    }

    const ACTIVE_POLL_MS = 8000;
    const IDLE_VISIBLE_POLL_MS = 25000;
    const HIDDEN_RECENT_POLL_MS = 30000;
    const HIDDEN_SLEEP_AFTER_MS = 10 * 60 * 1000;
    const IDLE_VISIBLE_AFTER_MS = 15 * 60 * 1000;

    function scheduleNextPoll() {
      if (state.pollTimer) clearTimeout(state.pollTimer);
      if (!state.cryptoKey) return;
      const now = Date.now();
      if (document.hidden) {
        if (!state.hiddenSince) state.hiddenSince = now;
        if (now - state.hiddenSince >= HIDDEN_SLEEP_AFTER_MS) {
          state.backgroundPaused = true;
          updateStatusBadge('ok', '后台省流休眠', '切回标签页后立即同步最新短信');
          return;
        }
        state.backgroundPaused = false;
        state.pollTimer = setTimeout(async () => {
          await pollRecent(false);
          scheduleNextPoll();
        }, HIDDEN_RECENT_POLL_MS);
        return;
      }
      state.hiddenSince = 0;
      state.backgroundPaused = false;
      const delayMs =
        now - state.lastActivityAt >= IDLE_VISIBLE_AFTER_MS ? IDLE_VISIBLE_POLL_MS : ACTIVE_POLL_MS;
      state.pollTimer = setTimeout(async () => {
        await pollRecent(false);
        scheduleNextPoll();
      }, delayMs);
    }

    async function pollRecent(manual = false) {
      if (!state.channel || !state.tokenHex || state.pollInFlight) return;
      state.pollInFlight = true;
      if (manual) dom.btnRefresh.classList.add('spinning');
      try {
        const sinceQuery =
          !manual && state.initialPollDone && state.newestServerTs > 5000
            ? '?since=' + Math.floor(state.newestServerTs - 5000)
            : '';
        const resp = await fetch(API_POLL_PATH + sinceQuery, {
          headers: {
            'X-Channel-Id': state.channel,
            'X-Channel-Token': state.tokenHex,
          },
        });
        if (resp.status === 403) {
          state.consecutiveFailures = 0;
          state.authPending403 = true;
          refreshLiveStatus();
          return;
        }
        if (!resp.ok) {
          state.consecutiveFailures += 1;
          refreshLiveStatus();
          if (manual) showPageAlert('云端同步返回 HTTP ' + resp.status + '，请检查网络连接后点击刷新重试。');
          return;
        }
        const res = await resp.json();
        state.authPending403 = false;
        state.consecutiveFailures = 0;
        state.lastPollOkAt = Date.now();

        let added = 0;
        if (res.items && Array.isArray(res.items)) {
          for (const rawItem of res.items) {
            if (
              rawItem &&
              typeof rawItem.timestamp === 'number' &&
              rawItem.timestamp > state.newestServerTs
            ) {
              state.newestServerTs = rawItem.timestamp;
            }
          }
          const sorted = [...res.items].sort((a, b) => (a.timestamp || 0) - (b.timestamp || 0));
          const notifyNew = Boolean(state.initialPollDone);
          for (const item of sorted) {
            const ok = await processEncryptedItem(item, notifyNew);
            if (ok) added += 1;
          }
          state.initialPollDone = true;
        }
        if (res.heartbeat) {
          state.lastHeartbeat = res.heartbeat;
          try {
            state.lastHeartbeatMeta = await decryptPayload(
              res.heartbeat.iv,
              res.heartbeat.ciphertext,
            );
          } catch (_) {
            state.lastHeartbeatMeta = null;
          }
        } else {
          state.lastHeartbeat = null;
          state.lastHeartbeatMeta = null;
        }
        if (added > 0 || manual || state.items.length === 0) {
          renderList();
        }
        refreshLiveStatus();
        if (manual) {
          showToast(added > 0 ? '已同步 ' + added + ' 条新短信' : '已是最新状态');
        }
      } catch (_) {
        state.consecutiveFailures += 1;
        refreshLiveStatus();
      } finally {
        state.pollInFlight = false;
        if (manual) dom.btnRefresh.classList.remove('spinning');
      }
    }

    function syncToggleButtons() {
      dom.btnSound.setAttribute('aria-pressed', state.soundEnabled ? 'true' : 'false');
      dom.soundIcon.innerHTML = state.soundEnabled
        ? '<use href="#ic-volume"></use>'
        : '<use href="#ic-mute"></use>';
      dom.soundLabel.textContent = state.soundEnabled ? '声音' : '静音';
      dom.btnAutoCopy.setAttribute('aria-pressed', state.autoCopyOtp ? 'true' : 'false');
      dom.btnNotify.setAttribute('aria-pressed', state.notifyEnabled ? 'true' : 'false');
    }

    function handleModalSmartInput(sourceEl) {
      const extracted = tryExtractShareUrl(sourceEl.value);
      if (extracted) {
        if (extracted.channel) dom.inputChannel.value = extracted.channel;
        if (extracted.key) dom.inputKey.value = extracted.key;
        if (extracted.key && parseKeyBytes(extracted.key)) {
          setModalAlert('已从分享链接自动识别通道 ID 与 256-bit 密钥', true);
          return;
        }
      }
      if (dom.inputKey.value.trim() && parseKeyBytes(dom.inputKey.value.trim())) {
        setModalAlert('');
      }
    }

    async function applyCredentials(channel, keyRaw, updateHistory = true) {
      const cleanChannel = /^[a-zA-Z0-9_-]{4,64}$/.test(channel) ? channel : 'ch_default';
      const keyBytes = parseKeyBytes(keyRaw);
      if (!keyBytes) return false;

      state.channel = cleanChannel;
      state.keyRaw = keyRaw.trim();
      dom.channelName.textContent = state.channel;
      state.cryptoKey = await initCryptoKey(keyBytes);
      state.tokenHex = await sha256Hex(keyBytes);
      state.authPending403 = false;

      if (updateHistory) {
        const nextUrl = new URL(window.location.href);
        nextUrl.searchParams.set('channel', state.channel);
        nextUrl.hash = 'key=' + encodeURIComponent(state.keyRaw);
        window.history.replaceState(null, '', nextUrl.toString());
      }

      state.seenIds.clear();
      state.byId.clear();
      state.items = [];
      state.newestServerTs = 0;
      state.initialPollDone = false;
      renderList();
      await pollRecent(false);
      scheduleNextPoll();
      return true;
    }

    async function boot() {
      if (tgWebApp) {
        try {
          tgWebApp.ready();
          if (typeof tgWebApp.expand === 'function') tgWebApp.expand();
          if (typeof tgWebApp.onEvent === 'function') {
            tgWebApp.onEvent('themeChanged', () => {
              if (tgWebApp.colorScheme) {
                applyThemeAndMode(state.theme, tgWebApp.colorScheme);
              }
            });
          }
        } catch (_) {}
      }

      applyThemeAndMode(state.theme, state.mode);

      document.querySelectorAll('[data-set-theme]').forEach((btn) => {
        btn.addEventListener('click', () => {
          applyThemeAndMode(btn.getAttribute('data-set-theme'), state.mode);
        });
      });
      dom.btnModeToggle.addEventListener('click', () => {
        applyThemeAndMode(state.theme, state.mode === 'dark' ? 'light' : 'dark');
      });
      dom.btnDismissAlert.addEventListener('click', () => {
        dom.pageAlert.style.display = 'none';
      });

      // Scroll blur auto-degradation for smooth 60fps scrolling
      let scrollTimer = null;
      window.addEventListener(
        'scroll',
        () => {
          document.body.classList.add('is-scrolling');
          if (scrollTimer) clearTimeout(scrollTimer);
          scrollTimer = setTimeout(() => document.body.classList.remove('is-scrolling'), 160);
        },
        { passive: true },
      );

      const switchPortalLink = document.getElementById('btnSwitchPortal');
      if (switchPortalLink) {
        switchPortalLink.addEventListener('click', (e) => {
          const targetPath = switchPortalLink.getAttribute('data-portal-path');
          if (!targetPath) return;
          e.preventDefault();
          window.location.href = targetPath + window.location.search + window.location.hash;
        });
      }

      const url = new URL(window.location.href);
      state.channel = url.searchParams.get('channel') || 'ch_default';
      let hash = window.location.hash.replace(/^#/, '').trim();
      if (hash.startsWith('key=')) hash = decodeURIComponent(hash.slice(4));
      state.keyRaw = hash;

      dom.channelName.textContent = state.channel;
      syncToggleButtons();

      dom.channelChip.onclick = async () => {
        if (await copyText(window.location.href)) showToast('已复制带密钥的完整接码链接');
      };

      const keyBytes = parseKeyBytes(state.keyRaw);
      if (keyBytes) {
        await applyCredentials(state.channel, state.keyRaw, false);
      } else {
        setSecBanner('warn', '尚未配置解密密钥：请粘贴手机 App 生成的专属接码链接或 256-bit 密钥以激活本地解密。');
        refreshLiveStatus();
        dom.inputChannel.value = state.channel;
        dom.keyModal.classList.add('show');
      }

      setInterval(tickFreshnessAndTimes, 1000);
      setInterval(refreshLiveStatus, 15000);

      dom.btnRefresh.onclick = () => pollRecent(true);

      dom.btnAutoCopy.onclick = () => {
        state.autoCopyOtp = !state.autoCopyOtp;
        savePrefs({ autoCopyOtp: state.autoCopyOtp });
        syncToggleButtons();
        showToast(state.autoCopyOtp ? '已开启新验证码自动复制' : '已关闭自动复制');
      };

      dom.btnSound.onclick = () => {
        state.soundEnabled = !state.soundEnabled;
        savePrefs({ soundEnabled: state.soundEnabled });
        syncToggleButtons();
      };

      dom.btnNotify.onclick = async () => {
        if (!('Notification' in window)) {
          showPageAlert('当前浏览器或内嵌 WebView 不支持系统桌面通知 API，可改用页面声音提醒或 Telegram 机器人推送。');
          return;
        }
        if (state.notifyEnabled) {
          state.notifyEnabled = false;
          savePrefs({ notifyEnabled: false });
          syncToggleButtons();
          showToast('桌面通知已关闭');
          return;
        }
        const perm = await Notification.requestPermission();
        if (perm === 'granted') {
          state.notifyEnabled = true;
          savePrefs({ notifyEnabled: true });
          syncToggleButtons();
          showToast('桌面通知已开启');
        } else {
          state.notifyEnabled = false;
          savePrefs({ notifyEnabled: false });
          syncToggleButtons();
          showPageAlert('浏览器桌面通知权限被拒绝，请在浏览器地址栏站点权限中允许通知后再试。');
        }
      };

      dom.btnClearView.onclick = () => {
        const newestTs =
          state.items.length > 0 ? state.items[0].timestamp || Date.now() : Date.now();
        state.clearedBefore = newestTs;
        renderList();
        showToast('已隐藏当前列表（云端密文未删）');
      };

      dom.btnRestoreView.onclick = () => {
        state.clearedBefore = 0;
        renderList();
        showToast('已恢复全部历史记录');
      };

      dom.searchInput.addEventListener('input', () => {
        state.searchQuery = dom.searchInput.value;
        dom.btnSearchClear.classList.toggle('show', state.searchQuery.length > 0);
        renderList();
      });

      dom.btnSearchClear.onclick = () => {
        state.searchQuery = '';
        dom.searchInput.value = '';
        dom.btnSearchClear.classList.remove('show');
        renderList();
        dom.searchInput.focus();
      };

      const openKeyModal = () => {
        dom.inputChannel.value = state.channel;
        dom.inputKey.value = state.keyRaw;
        setModalAlert('');
        dom.keyModal.classList.add('show');
        setTimeout(() => dom.inputKey.focus(), 30);
      };
      dom.btnKey.onclick = openKeyModal;
      dom.btnChangeKey.onclick = openKeyModal;
      dom.btnCancelModal.onclick = () => dom.keyModal.classList.remove('show');
      const btnCloseModalX = document.getElementById('btnCloseModalX');
      if (btnCloseModalX) btnCloseModalX.onclick = () => dom.keyModal.classList.remove('show');

      dom.btnToggleKeyVis.onclick = () => {
        dom.inputKey.type = dom.inputKey.type === 'password' ? 'text' : 'password';
      };

      dom.inputChannel.addEventListener('input', () => handleModalSmartInput(dom.inputChannel));
      dom.inputKey.addEventListener('input', () => handleModalSmartInput(dom.inputKey));

      dom.btnSaveKey.onclick = async () => {
        handleModalSmartInput(dom.inputKey);
        handleModalSmartInput(dom.inputChannel);

        const ch = dom.inputChannel.value.trim() || 'ch_default';
        if (!/^[a-zA-Z0-9_-]{4,64}$/.test(ch)) {
          setModalAlert('通道 ID 需为 4–64 位字母、数字、下划线或连字符。');
          dom.inputChannel.focus();
          return;
        }
        const keyCandidate = dom.inputKey.value.trim();
        if (!parseKeyBytes(keyCandidate)) {
          setModalAlert('密钥格式无效：请粘贴完整的分享链接，或输入 64 位 Hex / 32 字节 Base64 密钥。');
          dom.inputKey.focus();
          return;
        }
        setModalAlert('');
        dom.keyModal.classList.remove('show');
        await applyCredentials(ch, keyCandidate, true);
        showToast('解密密钥已激活');
      };

      document.addEventListener('visibilitychange', () => {
        if (!document.hidden) {
          state.hiddenSince = 0;
          state.lastActivityAt = Date.now();
          if (state.unreadCount > 0) {
            state.unreadCount = 0;
            state.latestOtp = '';
            updateDocumentTitle();
          }
          pollRecent(false);
        } else {
          state.hiddenSince = Date.now();
        }
        scheduleNextPoll();
      });

      const markUserActive = () => {
        const wasIdle = Date.now() - state.lastActivityAt >= IDLE_VISIBLE_AFTER_MS;
        state.lastActivityAt = Date.now();
        if (wasIdle && !document.hidden) scheduleNextPoll();
      };
      window.addEventListener('focus', markUserActive, { passive: true });
      window.addEventListener('pointerdown', markUserActive, { passive: true });

      document.addEventListener('keydown', (e) => {
        const activeTag = document.activeElement ? document.activeElement.tagName : '';
        const typing = activeTag === 'INPUT' || activeTag === 'TEXTAREA';
        if (e.key === 'Escape') {
          if (dom.keyModal.classList.contains('show')) {
            dom.keyModal.classList.remove('show');
          } else if (state.searchQuery) {
            dom.btnSearchClear.click();
          }
          return;
        }
        if (typing) return;
        if (e.key === '/') {
          e.preventDefault();
          dom.searchInput.focus();
        } else if (e.key === 'r' || e.key === 'R') {
          e.preventDefault();
          pollRecent(true);
        }
      });
    }

    window.addEventListener('DOMContentLoaded', boot);
  </script>
</body>
</html>`;
}
