/**
 * eSIM-RoamPilot Self-Hosted Cloudflare Edge CDN & Update Accelerator Worker
 *
 * Zero-storage (no KV / R2 / secrets required): uses Cloudflare's built-in
 * Edge Cache (caches.default) to accelerate & mirror static resources while
 * automatically staying in sync with upstream releases.
 *
 * Strictly whitelisted routes (cannot be abused as an open proxy):
 *   GET       /api/health
 *   GET       /catalog/<3-digit-mcc>.toml                    -> operator-icons.pages.dev (12h cache)
 *   GET       /icons/<scope>/<name>.png                      -> operator-icons.pages.dev (30d cache)
 *   GET       /flags/u<hex>_u<hex>.png                       -> static.toss.im 2d-emojis (30d cache)
 *   GET|HEAD  /roampilot/update_feed.json                    -> github.com/wangskaa/eSIM-RoamPilot update-feed (5m cache)
 *   GET|HEAD  /roampilot/releases/download/<tag>/<asset>     -> github.com/wangskaa/eSIM-RoamPilot releases (24h cache)
 *   GET|HEAD  /update_feed.json                              -> github.com/wangskaa/eSIM-RoamPilot update-feed (5m cache)
 *   GET|HEAD  /releases/download/<tag>/<asset>               -> github.com/wangskaa/eSIM-RoamPilot releases (24h cache)
 */

const GITHUB_OWNER = 'wangskaa';
const GITHUB_REPO = 'eSIM-RoamPilot';
const GITHUB_RELEASE_PREFIX = `https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/releases/download/`;
const GITHUB_RELEASE_PREFIX_RE = /^https:\/\/github\.com\/wangskaa\/esim-roampilot\/releases\/download\//i;
const GITHUB_FEED_URL = `${GITHUB_RELEASE_PREFIX}update-feed/update_feed.json`;

const OPERATOR_ICONS_ORIGIN = 'https://operator-icons.pages.dev';
const FLAGS_UPSTREAM_PREFIX = 'https://static.toss.im/2d-emojis/png/4x/';

const CATALOG_RE = /^\/catalog\/([0-9]{3})\.toml$/;
const ICON_RE = /^\/icons\/([A-Za-z0-9._%-]{1,64})\/([A-Za-z0-9._%-]{1,128})\.png$/;
const FLAG_RE = /^\/flags\/u([0-9A-Fa-f]{4,6})_u([0-9A-Fa-f]{4,6})\.png$/;
const ROAMPILOT_RELEASE_ASSET_RE =
  /^\/(?:roampilot\/)?releases\/download\/((?:[A-Za-z0-9._+-]|%2[Bb]){1,128})\/([A-Za-z0-9._-]{1,180}\.(?:apk|json|exe|msi|zip|tar\.gz|AppImage|dmg|sha256))$/;
const VALID_RANGE_RE = /^bytes=\d*-\d*(?:,\s*\d*-\d*)*$/;

const COMMON_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
};

function hasTraversal(segment) {
  let decoded = segment;
  try {
    decoded = decodeURIComponent(segment);
  } catch (_) {
    return true;
  }
  return (
    decoded === '.' ||
    decoded === '..' ||
    decoded.includes('/') ||
    decoded.includes('\\') ||
    decoded.includes('..')
  );
}

function jsonResponse(payload, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      ...COMMON_HEADERS,
      ...extraHeaders,
    },
  });
}

function rewriteReleaseDownloadUrls(node, rewriteBase) {
  if (Array.isArray(node)) {
    return node.map((item) => rewriteReleaseDownloadUrls(item, rewriteBase));
  }
  if (node && typeof node === 'object') {
    const out = {};
    for (const [k, v] of Object.entries(node)) {
      if (
        k === 'download_url' &&
        typeof v === 'string' &&
        GITHUB_RELEASE_PREFIX_RE.test(v)
      ) {
        const suffix = v.replace(GITHUB_RELEASE_PREFIX_RE, '');
        out[k] = `${rewriteBase}${suffix}`;
      } else {
        out[k] = rewriteReleaseDownloadUrls(v, rewriteBase);
      }
    }
    return out;
  }
  return node;
}

function etagMatches(ifNoneMatch, etag) {
  if (!ifNoneMatch || !etag) return false;
  const normalize = (v) => v.trim().replace(/^W\//i, '');
  const target = normalize(etag);
  return ifNoneMatch
    .split(',')
    .some((candidate) => candidate.trim() === '*' || normalize(candidate) === target);
}

async function cachedProxy({
  request,
  ctx,
  upstreamUrl,
  cacheControl,
  edgeTtlSeconds,
  fallbackContentType,
  transformRewriteBase,
  binaryStream = false,
}) {
  const isHead = request.method === 'HEAD';
  const reqUrl = new URL(request.url);
  const cache = typeof caches !== 'undefined' && caches.default ? caches.default : null;
  // Strip query strings so ?random=... cannot fragment Edge Cache keys.
  const cacheKey = new Request(`${reqUrl.origin}${reqUrl.pathname}`, { method: 'GET' });
  const rawRange = binaryStream ? request.headers.get('Range')?.trim() : null;
  const rangeHeader = rawRange && VALID_RANGE_RE.test(rawRange) ? rawRange : null;

  if (cache && !rangeHeader) {
    const hit = await cache.match(cacheKey);
    if (hit) {
      const headers = new Headers(hit.headers);
      headers.set('X-Edge-Cache', 'HIT');
      if (etagMatches(request.headers.get('If-None-Match'), headers.get('ETag'))) {
        if (hit.body && typeof hit.body.cancel === 'function') {
          await hit.body.cancel().catch(() => {});
        }
        return new Response(null, { status: 304, headers });
      }
      if (isHead) {
        if (hit.body && typeof hit.body.cancel === 'function') {
          await hit.body.cancel().catch(() => {});
        }
        return new Response(null, { status: hit.status, headers });
      }
      return new Response(hit.body, { status: hit.status, headers });
    }
  }

  const upstreamHeaders = {
    'User-Agent': 'eSIM-RoamPilot-Edge-CDN/1.0',
  };
  if (rangeHeader) {
    upstreamHeaders.Range = rangeHeader;
  }

  // For HEAD on JSON feeds, fetch GET so rewritten JSON Content-Length matches GET.
  const upstreamMethod = isHead && !transformRewriteBase ? 'HEAD' : 'GET';
  const upstream = await fetch(upstreamUrl, {
    method: upstreamMethod,
    redirect: 'follow',
    headers: upstreamHeaders,
    cf: {
      cacheTtlByStatus: {
        '200-299': edgeTtlSeconds,
        '404': 30,
        '500-599': 0,
      },
    },
  });

  if (!upstream.ok) {
    if (upstream.body && typeof upstream.body.cancel === 'function') {
      await upstream.body.cancel().catch(() => {});
    }
    if (upstream.status === 416 && rangeHeader) {
      const errHeaders = {};
      const contentRange = upstream.headers.get('Content-Range');
      if (contentRange) errHeaders['Content-Range'] = contentRange;
      return jsonResponse({ error: 'range_not_satisfiable' }, 416, errHeaders);
    }
    const status = upstream.status === 404 ? 404 : 502;
    return jsonResponse(
      { error: status === 404 ? 'not_found' : 'upstream_error', upstreamStatus: upstream.status },
      status,
    );
  }

  const headers = new Headers(COMMON_HEADERS);
  headers.set('Cache-Control', cacheControl);
  headers.set('X-Edge-Cache', 'MISS');

  if (transformRewriteBase) {
    const text = await upstream.text();
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch (_) {
      return jsonResponse({ error: 'invalid_upstream_json' }, 502);
    }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return jsonResponse({ error: 'invalid_upstream_json' }, 502);
    }
    const bodyText = JSON.stringify(rewriteReleaseDownloadUrls(parsed, transformRewriteBase));
    const byteLength = new TextEncoder().encode(bodyText).byteLength;
    headers.set('Content-Type', 'application/json; charset=utf-8');
    headers.set('Content-Length', String(byteLength));
    const fullResponse = new Response(bodyText, { status: 200, headers });
    if (cache && ctx && typeof ctx.waitUntil === 'function') {
      ctx.waitUntil(cache.put(cacheKey, fullResponse.clone()).catch(() => {}));
    }
    if (isHead) {
      return new Response(null, { status: 200, headers });
    }
    return fullResponse;
  }

  const contentType = upstream.headers.get('Content-Type') || fallbackContentType;
  if (contentType) headers.set('Content-Type', contentType);
  const contentLength = upstream.headers.get('Content-Length');
  if (contentLength) headers.set('Content-Length', contentLength);
  const etag = upstream.headers.get('ETag');
  if (etag) headers.set('ETag', etag);
  if (binaryStream) {
    const acceptRanges = upstream.headers.get('Accept-Ranges');
    if (acceptRanges) headers.set('Accept-Ranges', acceptRanges);
    const contentRange = upstream.headers.get('Content-Range');
    if (contentRange) headers.set('Content-Range', contentRange);
  }

  const responseStatus = upstream.status === 206 ? 206 : 200;
  const response = new Response(isHead ? null : upstream.body, {
    status: responseStatus,
    headers,
  });

  if (!binaryStream && !isHead && responseStatus === 200 && cache && ctx && typeof ctx.waitUntil === 'function') {
    ctx.waitUntil(cache.put(cacheKey, response.clone()).catch(() => {}));
  }

  return response;
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: COMMON_HEADERS });
    }
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return jsonResponse({ error: 'method_not_allowed' }, 405);
    }

    const url = new URL(request.url);
    const path = url.pathname;

    try {
      if (path === '/api/health' || path === '/') {
        return jsonResponse({
          status: 'ok',
          service: 'esim-roampilot-cdn',
          repo: `${GITHUB_OWNER}/${GITHUB_REPO}`,
          routes: [
            '/catalog/<mcc>.toml',
            '/icons/<scope>/<name>.png',
            '/flags/uXXXX_uYYYY.png',
            '/roampilot/update_feed.json',
            '/roampilot/releases/download/<tag>/<asset>',
            '/update_feed.json',
            '/releases/download/<tag>/<asset>',
          ],
          time: Date.now(),
        });
      }

      const catalogMatch = CATALOG_RE.exec(path);
      if (catalogMatch) {
        const mcc = catalogMatch[1];
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: `${OPERATOR_ICONS_ORIGIN}/catalog/${mcc}.toml`,
          cacheControl: 'public, max-age=3600, s-maxage=43200, stale-while-revalidate=86400',
          edgeTtlSeconds: 43200,
          fallbackContentType: 'text/plain; charset=utf-8',
        });
      }

      const iconMatch = ICON_RE.exec(path);
      if (iconMatch) {
        const scope = iconMatch[1];
        const name = iconMatch[2];
        if (hasTraversal(scope) || hasTraversal(name)) {
          return jsonResponse({ error: 'invalid_path' }, 400);
        }
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: `${OPERATOR_ICONS_ORIGIN}/icons/${scope}/${name}.png`,
          cacheControl: 'public, max-age=86400, s-maxage=2592000',
          edgeTtlSeconds: 2592000,
          fallbackContentType: 'image/png',
        });
      }

      const flagMatch = FLAG_RE.exec(path);
      if (flagMatch) {
        const filename = `u${flagMatch[1].toUpperCase()}_u${flagMatch[2].toUpperCase()}.png`;
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: `${FLAGS_UPSTREAM_PREFIX}${filename}`,
          cacheControl: 'public, max-age=604800, s-maxage=2592000',
          edgeTtlSeconds: 2592000,
          fallbackContentType: 'image/png',
        });
      }

      if (path === '/roampilot/update_feed.json' || path === '/update_feed.json') {
        const prefix = path.startsWith('/roampilot/') ? '/roampilot' : '';
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: GITHUB_FEED_URL,
          cacheControl: 'public, max-age=60, s-maxage=300, stale-while-revalidate=600',
          edgeTtlSeconds: 300,
          fallbackContentType: 'application/json; charset=utf-8',
          transformRewriteBase: `${url.origin}${prefix}/releases/download/`,
        });
      }

      const releaseMatch = ROAMPILOT_RELEASE_ASSET_RE.exec(path);
      if (releaseMatch) {
        const tag = releaseMatch[1];
        const asset = releaseMatch[2];
        if (hasTraversal(tag) || hasTraversal(asset)) {
          return jsonResponse({ error: 'invalid_path' }, 400);
        }
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: `${GITHUB_RELEASE_PREFIX}${tag}/${asset}`,
          cacheControl: 'public, max-age=3600, s-maxage=86400',
          edgeTtlSeconds: 86400,
          fallbackContentType: asset.endsWith('.apk')
            ? 'application/vnd.android.package-archive'
            : 'application/octet-stream',
          binaryStream: true,
        });
      }

      return jsonResponse({ error: 'not_found' }, 404);
    } catch (_) {
      return jsonResponse({ error: 'internal_error' }, 500);
    }
  },
};
