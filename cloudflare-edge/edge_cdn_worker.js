/**
 * Multi-Project Cloudflare Edge CDN & Direct-Install Portal Worker (esim-cdn.758777.xyz)
 *
 * =============================================================================
 * [IMPORTANT] DUAL-PROJECT COMPATIBILITY CONTRACT — DO NOT OVERWRITE OR REMOVE
 * 重要架构约束：本 Worker 同时兼容并隔离承载「原并行项目」与「eSIM-RoamPilot」两个项目！
 * 后续任何迭代修改或部署时，严禁合并以下两套路由，且 wrangler.jsonc 必须保留 keep_vars: true：
 *
 * 1. 根命名空间（服务云端环境变量 env.ROOT_UPSTREAM_REPO 指定的原项目；未配置时回退本仓库）：
 *    - GET|HEAD  / (Accept: text/html), /legacy, /<rootRepo>, /<rootShort> -> 原项目直装门户 HTML
 *    - GET|HEAD  / (非 HTML / curl) & /api/health                          -> 原项目健康检查 JSON
 *    - GET|HEAD  /update_feed.json                                         -> 原项目更新源 (重写至 /releases/download/*)
 *    - GET|HEAD  /releases/download/<tag>/<asset>                          -> 原项目安装包边缘加速流
 *
 * 2. /roampilot 独立命名空间（固定服务 wangskaa/eSIM-RoamPilot，严禁改回根路径）：
 *    - GET|HEAD  /roampilot                                                -> eSIM-RoamPilot 直装门户 HTML
 *    - GET|HEAD  /roampilot/api/health                                     -> eSIM-RoamPilot 健康检查 JSON
 *    - GET|HEAD  /roampilot/update_feed.json                               -> eSIM-RoamPilot 更新源 (重写至 /roampilot/releases/download/*)
 *    - GET|HEAD  /roampilot/releases/download/<tag>/<asset>                -> eSIM-RoamPilot 安装包边缘加速流
 *
 * 3. 双项目共享静态加速路由（零鉴权纯白名单，不可被滥用为开放代理）：
 *    - GET|HEAD  /catalog/<3-digit-mcc>.toml                               -> operator-icons.pages.dev (12h cache)
 *    - GET|HEAD  /icons/<scope>/<name>.png                                 -> operator-icons.pages.dev (30d cache)
 *    - GET|HEAD  /flags/u<hex>_u<hex>.png                                  -> static.toss.im 2d-emojis (30d cache)
 * =============================================================================
 */

const GITHUB_OWNER = 'wangskaa';
const GITHUB_REPO = 'eSIM-RoamPilot';
const ROAMPILOT_FULL_REPO = `${GITHUB_OWNER}/${GITHUB_REPO}`;
const VALID_REPO_SLUG_RE = /^[A-Za-z0-9_.-]{1,64}\/[A-Za-z0-9_.-]{1,100}$/;

function escapeRegExp(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function buildRepoEndpoints(repoSlug) {
  const releasePrefix = `https://github.com/${repoSlug}/releases/download/`;
  const releasePrefixRe = new RegExp(
    `^https:\\/\\/github\\.com\\/${escapeRegExp(repoSlug)}\\/releases\\/download\\/`,
    'i',
  );
  return {
    repoSlug,
    releasePrefix,
    releasePrefixRe,
    feedUrl: `${releasePrefix}update-feed/update_feed.json`,
  };
}

function resolveRootRepoEndpoints(env) {
  const candidate =
    env && typeof env.ROOT_UPSTREAM_REPO === 'string' ? env.ROOT_UPSTREAM_REPO.trim() : '';
  const slug = VALID_REPO_SLUG_RE.test(candidate) ? candidate : ROAMPILOT_FULL_REPO;
  return buildRepoEndpoints(slug);
}

function escapeHtml(value) {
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

function resolvePortalTarget(path, env) {
  const clean = path.length > 1 ? path.replace(/\/+$/, '') : path;
  const rootEndpoints = resolveRootRepoEndpoints(env);
  const rootRepoName = rootEndpoints.repoSlug.split('/')[1] || GITHUB_REPO;
  const hasDistinctRootApp = rootEndpoints.repoSlug !== ROAMPILOT_FULL_REPO;
  const rootLower = rootRepoName.toLowerCase();
  const rootShort = rootLower.replace(/^esim[-_]?/, '');
  const rootAliasPath = rootShort ? `/${rootShort}` : '/legacy';

  if (clean === '/roampilot') {
    return {
      appName: GITHUB_REPO,
      repoSlug: ROAMPILOT_FULL_REPO,
      portalPath: '/roampilot',
      feedPath: '/roampilot/update_feed.json',
      healthPath: '/roampilot/api/health',
      siblingLabel: hasDistinctRootApp ? rootRepoName : '',
      siblingHref: hasDistinctRootApp ? rootAliasPath : '',
      alwaysHtml: true,
    };
  }
  if (
    clean === '/legacy' ||
    (hasDistinctRootApp &&
      (clean === `/${rootLower}` || (rootShort && clean === `/${rootShort}`)))
  ) {
    return {
      appName: rootRepoName,
      repoSlug: rootEndpoints.repoSlug,
      portalPath: clean,
      feedPath: '/update_feed.json',
      healthPath: '/api/health',
      siblingLabel: hasDistinctRootApp ? GITHUB_REPO : '',
      siblingHref: hasDistinctRootApp ? '/roampilot' : '',
      alwaysHtml: true,
    };
  }
  if (clean === '/') {
    return {
      appName: rootRepoName,
      repoSlug: rootEndpoints.repoSlug,
      portalPath: '/',
      feedPath: '/update_feed.json',
      healthPath: '/api/health',
      siblingLabel: hasDistinctRootApp ? GITHUB_REPO : '',
      siblingHref: hasDistinctRootApp ? '/roampilot' : '',
      alwaysHtml: false,
    };
  }
  return null;
}

const ROAMPILOT_ENDPOINTS = buildRepoEndpoints(ROAMPILOT_FULL_REPO);

const OPERATOR_ICONS_ORIGIN = 'https://operator-icons.pages.dev';
const FLAGS_UPSTREAM_PREFIX = 'https://static.toss.im/2d-emojis/png/4x/';

const CATALOG_RE = /^\/catalog\/([0-9]{3})\.toml$/;
const ICON_RE = /^\/icons\/([A-Za-z0-9._%-]{1,64})\/([A-Za-z0-9._%-]{1,128})\.png$/;
const FLAG_RE = /^\/flags\/u([0-9A-Fa-f]{4,6})_u([0-9A-Fa-f]{4,6})\.png$/;
const NAMESPACED_RELEASE_ASSET_RE =
  /^\/(roampilot\/)?releases\/download\/((?:[A-Za-z0-9._+-]|%2[Bb]){1,128})\/([A-Za-z0-9._-]{1,180}\.(?:apk|json|exe|msi|zip|tar\.gz|AppImage|dmg|sha256))$/;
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

function rewriteReleaseDownloadUrls(node, releasePrefixRe, rewriteBase) {
  if (Array.isArray(node)) {
    return node.map((item) => rewriteReleaseDownloadUrls(item, releasePrefixRe, rewriteBase));
  }
  if (node && typeof node === 'object') {
    const out = {};
    for (const [k, v] of Object.entries(node)) {
      if (k === 'download_url' && typeof v === 'string' && releasePrefixRe.test(v)) {
        const suffix = v.replace(releasePrefixRe, '');
        out[k] = `${rewriteBase}${suffix}`;
      } else {
        out[k] = rewriteReleaseDownloadUrls(v, releasePrefixRe, rewriteBase);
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
  transformReleasePrefixRe,
  transformRewriteBase,
  cacheNamespace = 'v2',
  binaryStream = false,
}) {
  const isHead = request.method === 'HEAD';
  const reqUrl = new URL(request.url);
  const cache = typeof caches !== 'undefined' && caches.default ? caches.default : null;
  const cacheKey = new Request(
    `${reqUrl.origin}${reqUrl.pathname}?_ns=${encodeURIComponent(cacheNamespace)}`,
    { method: 'GET' },
  );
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

  if (transformRewriteBase && transformReleasePrefixRe) {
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
    const bodyText = JSON.stringify(
      rewriteReleaseDownloadUrls(parsed, transformReleasePrefixRe, transformRewriteBase),
    );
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

  if (
    !binaryStream &&
    !isHead &&
    responseStatus === 200 &&
    cache &&
    ctx &&
    typeof ctx.waitUntil === 'function'
  ) {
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
      // Visual Edge Direct-Install Portals (GET & HEAD supported):
      // - '/' (with Accept: text/html), '/legacy' (& root-repo slug aliases) -> root project portal
      // - '/roampilot' -> eSIM-RoamPilot portal
      const portalTarget = resolvePortalTarget(path, env);
      if (portalTarget) {
        const accept = (request.headers.get('Accept') || '').toLowerCase();
        if (portalTarget.alwaysHtml || accept.includes('text/html')) {
          const htmlBody =
            request.method === 'HEAD' ? null : renderPortalHtml(url.origin, portalTarget);
          return new Response(htmlBody, {
            status: 200,
            headers: {
              'Content-Type': 'text/html; charset=utf-8',
              'Cache-Control': 'no-cache',
              'Content-Security-Policy':
                "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
              ...COMMON_HEADERS,
            },
          });
        }
      }

      if (path === '/roampilot/api/health' || path === '/api/health' || path === '/') {
        const isRoamPilotHealth = path === '/roampilot/api/health';
        const target = isRoamPilotHealth ? ROAMPILOT_ENDPOINTS : resolveRootRepoEndpoints(env);
        const targetName = (target.repoSlug.split('/')[1] || GITHUB_REPO).toLowerCase();
        return jsonResponse({
          status: 'ok',
          service: `${targetName}-cdn`,
          repo: target.repoSlug,
          routes: [
            '/catalog/<mcc>.toml',
            '/icons/<scope>/<name>.png',
            '/flags/uXXXX_uYYYY.png',
            '/update_feed.json',
            '/releases/download/<tag>/<asset>',
            '/roampilot',
            '/roampilot/update_feed.json',
            '/roampilot/releases/download/<tag>/<asset>',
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
        const isRoamPilot = path === '/roampilot/update_feed.json';
        const target = isRoamPilot ? ROAMPILOT_ENDPOINTS : resolveRootRepoEndpoints(env);
        const prefix = isRoamPilot ? '/roampilot' : '';
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: target.feedUrl,
          cacheControl: 'public, max-age=60, s-maxage=300, stale-while-revalidate=600',
          edgeTtlSeconds: 300,
          fallbackContentType: 'application/json; charset=utf-8',
          transformReleasePrefixRe: target.releasePrefixRe,
          transformRewriteBase: `${url.origin}${prefix}/releases/download/`,
          cacheNamespace: `v2:${target.repoSlug}`,
        });
      }

      const releaseMatch = NAMESPACED_RELEASE_ASSET_RE.exec(path);
      if (releaseMatch) {
        const isRoamPilot = Boolean(releaseMatch[1]);
        const tag = releaseMatch[2];
        const asset = releaseMatch[3];
        if (hasTraversal(tag) || hasTraversal(asset)) {
          return jsonResponse({ error: 'invalid_path' }, 400);
        }
        const target = isRoamPilot ? ROAMPILOT_ENDPOINTS : resolveRootRepoEndpoints(env);
        return await cachedProxy({
          request,
          ctx,
          upstreamUrl: `${target.releasePrefix}${tag}/${asset}`,
          cacheControl: 'public, max-age=3600, s-maxage=86400',
          edgeTtlSeconds: 86400,
          fallbackContentType: asset.endsWith('.apk')
            ? 'application/vnd.android.package-archive'
            : 'application/octet-stream',
          cacheNamespace: `v2:${target.repoSlug}`,
          binaryStream: true,
        });
      }

      return jsonResponse({ error: 'not_found' }, 404);
    } catch (_) {
      return jsonResponse({ error: 'internal_error' }, 500);
    }
  },
};

// -----------------------------------------------------------------------------
// V3 Pro Max Edge Direct-Install Portal HTML
// - 4 Signature Themes + Light/Dark Dual Mode
// - Zero-Dependency Pure-Frontend ISO/IEC 18004 SVG QR Code Generator
// - APK SHA-256 + Triple ARA-M Certificate SHA-1 Copy Matrix
// - Live Edge Route X-Edge-Cache & Millisecond Latency Benchmark
// -----------------------------------------------------------------------------

function renderPortalHtml(origin, portal = {}) {
  const safeAppName = escapeHtml(portal.appName || GITHUB_REPO);
  const safeRepoSlug = escapeHtml(portal.repoSlug || ROAMPILOT_FULL_REPO);
  const portalPath = portal.portalPath || '/roampilot';
  const portalSelfUrl = `${origin}${portalPath === '/' ? '' : portalPath}`;
  const feedPath = portal.feedPath || '/roampilot/update_feed.json';
  const healthPath = portal.healthPath || '/roampilot/api/health';
  const safeFeedPath = escapeHtml(feedPath);
  const siblingSwitchHtml =
    portal.siblingLabel && portal.siblingHref
      ? `<a class="btn-mini-copy" style="text-decoration:none;min-height:38px;" href="${escapeHtml(portal.siblingHref)}" title="切换至另一并行项目直装门户"><span>切换至 ${escapeHtml(portal.siblingLabel)}</span></a>`
      : '';
  const faviconSvg = encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" fill="none"><rect x="3" y="4" width="26" height="24" rx="7" fill="#131824" stroke="#6366F1" stroke-width="2"/><path d="M10 8h8l5 5v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z" stroke="#818CF8" stroke-width="1.75"/><path d="M20 14l-7 3.2 2.8 1.1 1.1 2.8L20 14z" fill="#F8FAFC"/></svg>',
  );
  return `<!doctype html>
<html lang="zh-CN" data-theme="titanium" data-mode="dark">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
  <title>${safeAppName} 边缘加速直装门户</title>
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
      --card-shadow: 0 10px 26px rgba(2, 6, 23, 0.42), inset 0 1px 0 rgba(255, 255, 255, 0.05);
    }
    html[data-theme="titanium"][data-mode="light"] {
      --bg: #F3F4F8; --surface: #FFFFFF; --surface-elevated: #E7EAF2;
      --text-primary: #0F172A; --text-secondary: #475569;
      --border: #DFE3EC; --border-active: #4F46E5; --primary: #4F46E5; --primary-solid: #4F46E5; --on-primary: #FFFFFF;
      --secondary: #059669; --warning: #B45309; --danger: #DC2626;
      --card-shadow: 0 2px 6px rgba(15, 23, 42, 0.04), 0 10px 24px rgba(15, 23, 42, 0.05);
    }
    html[data-theme="titanium"] .btn-cta:not(.secondary),
    html[data-theme="titanium"] .theme-pill[aria-pressed="true"] {
      background: var(--primary-solid, var(--primary));
      color: #FFFFFF;
    }
    html[data-theme="bento"] {
      --radius-card: 20px; --radius-sm: 12px;
      --bg: #0B1120; --surface: #141D30; --surface-elevated: #1A2640;
      --text-primary: #F8FAFC; --text-secondary: #94A3B8;
      --border: #25334D; --border-active: #3B82F6; --primary: #3B82F6; --on-primary: #FFFFFF;
      --secondary: #10B981; --warning: #F59E0B; --danger: #EF4444;
      --card-shadow: 0 10px 28px rgba(2, 6, 23, 0.36), inset 0 1px 0 rgba(255, 255, 255, 0.07);
    }
    html[data-theme="bento"][data-mode="light"] {
      --bg: #F4F6FA; --surface: #FFFFFF; --surface-elevated: #F8FAFC;
      --text-primary: #0F172A; --text-secondary: #475569;
      --border: #E2E8F0; --border-active: #2563EB; --primary: #2563EB; --on-primary: #FFFFFF;
      --secondary: #15803D; --warning: #B45309; --danger: #DC2626;
      --card-shadow: 0 2px 6px rgba(15, 23, 42, 0.04), 0 12px 28px rgba(15, 23, 42, 0.06);
    }
    html[data-theme="tactical"] {
      --radius-card: 12px; --radius-sm: 8px;
      --bg: #030712; --bg-pattern: radial-gradient(rgba(16, 185, 129, 0.16) 1px, transparent 1px);
      --surface: #0B1220; --surface-elevated: #111C2E;
      --text-primary: #F1F5F9; --text-secondary: #94A3B8;
      --border: #1E293B; --border-active: #10B981; --primary: #10B981; --on-primary: #022C22;
      --secondary: #06B6D4; --card-shadow: 0 8px 24px rgba(0, 0, 0, 0.55);
    }
    html[data-theme="tactical"][data-mode="light"] {
      --bg: #F1F5F4; --surface: #FFFFFF; --surface-elevated: #F0FDF4;
      --text-primary: #0F172A; --text-secondary: #334155;
      --border: #CBD5E1; --border-active: #059669; --primary: #059669; --on-primary: #FFFFFF;
    }
    html[data-theme="aurora"] {
      --radius-card: 24px; --radius-sm: 14px; --blur-amount: 16px;
      --bg: #060814;
      --bg-pattern:
        radial-gradient(circle at 12% 16%, rgba(56, 189, 248, 0.18) 0%, transparent 42%),
        radial-gradient(circle at 86% 24%, rgba(168, 85, 247, 0.16) 0%, transparent 45%);
      --surface: rgba(15, 23, 42, 0.78); --surface-elevated: rgba(30, 41, 59, 0.84);
      --text-primary: #F8FAFC; --text-secondary: #CBD5E1;
      --border: rgba(255, 255, 255, 0.16); --border-active: #38BDF8;
      --primary: #38BDF8; --on-primary: #082F49; --secondary: #C084FC;
    }
    html[data-theme="aurora"][data-mode="light"] {
      --bg: #EEF2FF; --surface: rgba(255, 255, 255, 0.88); --surface-elevated: rgba(248, 250, 252, 0.94);
      --text-primary: #0F172A; --text-secondary: #334155;
      --border: rgba(15, 23, 42, 0.12); --border-active: #0284C7; --primary: #0284C7; --on-primary: #FFFFFF;
    }
    html[data-theme="nomad"] {
      --radius-card: 18px; --radius-sm: 10px;
      --bg: #0B101B; --surface: #151E30; --surface-elevated: #1C263B;
      --text-primary: #FAF8F5; --text-secondary: #A8B3C7;
      --border: #28354E; --border-active: #F59E0B; --primary: #F59E0B; --on-primary: #1C1917; --secondary: #38BDF8;
    }
    html[data-theme="nomad"][data-mode="light"] {
      --bg: #F6F3EC; --surface: #FFFFFF; --surface-elevated: #FAF7F0;
      --text-primary: #1C1917; --text-secondary: #57534E;
      --border: #E7E0D3; --border-active: #B45309; --primary: #B45309; --on-primary: #FFFFFF;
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
    }
    html[data-theme="aurora"] body { background-size: 100% 100%; }
    .tabular { font-family: var(--font-mono); font-variant-numeric: tabular-nums; }
    .svg-icon {
      width: 18px; height: 18px; stroke: currentColor; stroke-width: 1.75;
      stroke-linecap: round; stroke-linejoin: round; fill: none; flex-shrink: 0;
    }
    .svg-icon.sm { width: 15px; height: 15px; }
    .svg-icon.lg { width: 22px; height: 22px; }
    button, a { touch-action: manipulation; }
    button { font: inherit; cursor: pointer; }
    :focus-visible { outline: 2px solid var(--primary); outline-offset: 2px; }

    .container { width: 100%; max-width: 960px; display: flex; flex-direction: column; gap: 14px; }
    .surface-card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: var(--radius-card);
      box-shadow: var(--card-shadow);
      backdrop-filter: blur(var(--blur-amount));
      -webkit-backdrop-filter: blur(var(--blur-amount));
    }

    .header {
      padding: 16px 20px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      flex-wrap: wrap;
      gap: 12px;
    }
    .brand { display: flex; align-items: center; gap: 12px; }
    .chip-mark {
      width: 42px; height: 42px; border-radius: 12px;
      background: var(--surface-elevated); border: 1px solid var(--border-active);
      display: flex; align-items: center; justify-content: center; color: var(--primary);
    }
    .brand h1 { font-size: 1.14rem; font-weight: 700; letter-spacing: -0.02em; }
    .brand p { font-size: 0.78rem; color: var(--text-secondary); }

    .header-controls { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
    .theme-pills {
      display: inline-flex; background: var(--surface-elevated);
      border: 1px solid var(--border); border-radius: 999px; padding: 3px; gap: 2px;
      max-width: 100%; overflow-x: auto; scrollbar-width: none;
    }
    .theme-pills::-webkit-scrollbar { display: none; }
    .theme-pill {
      background: transparent; border: none; color: var(--text-secondary);
      padding: 6px 11px; min-height: 36px; border-radius: 999px; font-size: 0.76rem; font-weight: 600;
      white-space: nowrap; flex-shrink: 0;
    }
    .theme-pill[aria-pressed="true"] { background: var(--primary); color: var(--on-primary); }
    .icon-btn {
      min-width: 44px; min-height: 44px; border-radius: var(--radius-sm);
      border: 1px solid var(--border); background: var(--surface-elevated);
      color: var(--text-primary); display: inline-flex; align-items: center; justify-content: center;
    }

    .bento-grid {
      display: grid;
      grid-template-columns: 1.45fr 0.95fr;
      gap: 14px;
    }
    @media (max-width: 780px) { .bento-grid { grid-template-columns: 1fr; } }

    .release-card { padding: 22px; display: flex; flex-direction: column; justify-content: space-between; gap: 16px; }
    .badge-row { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
    .pill-badge {
      font-size: 0.76rem; font-weight: 700; padding: 4px 10px; border-radius: 999px;
      background: var(--surface-elevated); border: 1px solid var(--border-active); color: var(--primary);
    }
    .release-title { font-size: 1.45rem; font-weight: 800; letter-spacing: -0.02em; margin-top: 6px; }
    .release-notes {
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: var(--radius-sm);
      padding: 12px 14px;
      font-size: 0.86rem;
      color: var(--text-secondary);
      white-space: pre-wrap;
      max-height: 180px;
      overflow-y: auto;
    }
    .cta-row { display: flex; flex-wrap: wrap; gap: 10px; }
    .btn-cta {
      min-height: 48px;
      padding: 12px 20px;
      border-radius: var(--radius-sm);
      background: var(--primary);
      color: var(--on-primary);
      text-decoration: none;
      font-weight: 700;
      font-size: 0.92rem;
      display: inline-flex;
      align-items: center;
      gap: 8px;
      border: none;
    }
    .btn-cta.secondary {
      background: var(--surface-elevated);
      color: var(--text-primary);
      border: 1px solid var(--border);
    }
    .btn-cta[aria-disabled="true"] { opacity: 0.55; pointer-events: none; }

    .qr-card {
      padding: 22px;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      text-align: center;
      gap: 12px;
    }
    .qr-frame {
      width: 188px;
      height: 188px;
      padding: 12px;
      border-radius: 16px;
      background: #FFFFFF;
      border: 2px solid var(--border-active);
      display: flex;
      align-items: center;
      justify-content: center;
    }
    .qr-frame svg { width: 100%; height: 100%; display: block; }

    .section-card { padding: 20px 22px; }
    .section-head {
      display: flex; justify-content: space-between; align-items: center;
      flex-wrap: wrap; gap: 10px; margin-bottom: 14px;
    }
    .section-head h2 { font-size: 1rem; font-weight: 700; display: flex; align-items: center; gap: 8px; }

    .hash-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 260px), 1fr)); gap: 10px; }
    .hash-item {
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: var(--radius-sm);
      padding: 12px 14px;
      display: flex;
      flex-direction: column;
      gap: 6px;
    }
    .hash-top { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
    .hash-label { font-size: 0.78rem; font-weight: 700; color: var(--text-secondary); }
    .hash-val {
      font-size: 0.78rem;
      color: var(--text-primary);
      overflow-wrap: anywhere;
      line-height: 1.45;
    }
    .btn-mini-copy {
      min-height: 36px;
      padding: 4px 10px;
      border-radius: 8px;
      border: 1px solid var(--border);
      background: var(--surface);
      color: var(--primary);
      font-size: 0.76rem;
      font-weight: 700;
      display: inline-flex;
      align-items: center;
      gap: 5px;
    }

    .route-list { display: flex; flex-direction: column; gap: 8px; }
    .route-row {
      background: var(--surface-elevated);
      border: 1px solid var(--border);
      border-radius: var(--radius-sm);
      padding: 10px 14px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      flex-wrap: wrap;
      gap: 10px;
    }
    .route-path { font-size: 0.83rem; font-weight: 600; }
    .route-metrics { display: flex; align-items: center; gap: 8px; }
    .cache-tag {
      font-size: 0.72rem; font-weight: 700; padding: 2px 8px; border-radius: 6px;
      background: rgba(16, 185, 129, 0.14); color: var(--secondary); border: 1px solid rgba(16, 185, 129, 0.35);
    }
    .cache-tag.miss { background: rgba(245, 158, 11, 0.14); color: var(--warning); border-color: rgba(245, 158, 11, 0.35); }

    .inline-alert {
      display: none;
      padding: 12px 16px;
      border-radius: var(--radius-sm);
      border: 1px solid rgba(245, 158, 11, 0.45);
      background: rgba(245, 158, 11, 0.12);
      font-size: 0.84rem;
    }
    .inline-alert.show { display: block; }

    .toast {
      position: fixed; bottom: 24px; left: 50%; transform: translateX(-50%) translateY(90px);
      background: #0F172A; color: #F8FAFC; border: 1px solid var(--border-active);
      font-weight: 700; font-size: 0.85rem; box-shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
      padding: 10px 20px; border-radius: 999px; opacity: 0; transition: all 0.22s ease; pointer-events: none;
    }
    .toast.show { transform: translateX(-50%) translateY(0); opacity: 1; }

    @media (prefers-reduced-motion: reduce) {
      *, *::before, *::after { animation-duration: 0.01ms !important; transition-duration: 0.01ms !important; }
      .surface-card { backdrop-filter: none !important; -webkit-backdrop-filter: none !important; }
    }
  </style>
</head>
<body>
  <svg xmlns="http://www.w3.org/2000/svg" style="display:none" aria-hidden="true">
    <symbol id="ic-chip" viewBox="0 0 24 24">
      <rect x="3" y="5" width="18" height="14" rx="3"/><rect x="7.5" y="8.5" width="9" height="7" rx="1.5"/>
      <path d="M10.5 8.5v7M13.5 8.5v7M7.5 12h9"/>
    </symbol>
    <symbol id="ic-download" viewBox="0 0 24 24">
      <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><path d="m7 10 5 5 5-5"/><path d="M12 15V3"/>
    </symbol>
    <symbol id="ic-shield" viewBox="0 0 24 24">
      <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/>
    </symbol>
    <symbol id="ic-gauge" viewBox="0 0 24 24">
      <path d="m12 14 4-4"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/>
    </symbol>
    <symbol id="ic-copy" viewBox="0 0 24 24">
      <rect x="9" y="9" width="13" height="13" rx="2"/>
      <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>
    </symbol>
    <symbol id="ic-sun" viewBox="0 0 24 24">
      <circle cx="12" cy="12" r="4"/>
      <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/>
    </symbol>
    <symbol id="ic-moon" viewBox="0 0 24 24">
      <path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>
    </symbol>
  </svg>

  <div class="container">
    <header class="header surface-card">
      <div class="brand">
        <div class="chip-mark" aria-hidden="true">
          <svg class="svg-icon lg"><use href="#ic-chip"></use></svg>
        </div>
        <div>
          <h1>${safeAppName} 边缘加速直装门户</h1>
          <p>Cloudflare Global Edge Cache · 免存储零密钥高可用镜像</p>
        </div>
      </div>
      <div class="header-controls">
        ${siblingSwitchHtml}
        <div class="theme-pills" role="group" aria-label="视觉主题切换">
          <button type="button" class="theme-pill" data-set-theme="titanium" aria-pressed="true">钛金</button>
          <button type="button" class="theme-pill" data-set-theme="bento" aria-pressed="false">精工</button>
          <button type="button" class="theme-pill" data-set-theme="tactical" aria-pressed="false">战术</button>
          <button type="button" class="theme-pill" data-set-theme="aurora" aria-pressed="false">极光</button>
          <button type="button" class="theme-pill" data-set-theme="nomad" aria-pressed="false">护照</button>
        </div>
        <button type="button" id="btnMode" class="icon-btn" aria-label="切换明暗模式">
          <svg class="svg-icon" id="modeIcon"><use href="#ic-sun"></use></svg>
        </button>
      </div>
    </header>

    <div id="portalAlert" class="inline-alert" role="alert"></div>

    <div class="bento-grid">
      <section class="release-card surface-card" aria-labelledby="releaseHeading">
        <div>
          <div class="badge-row">
            <span class="pill-badge tabular" id="verBadge">正在读取版本源...</span>
            <span class="pill-badge tabular" id="dateBadge">Edge Feed</span>
          </div>
          <h2 class="release-title" id="releaseHeading">${safeAppName} Multi 全通道联合签名版</h2>
          <p style="font-size:0.86rem;color:var(--text-secondary);margin-top:6px;">
            集成 OMAPI / Root QRTR / USB CCID / BLE 蓝牙读卡器、全通道 eSIM 管理与离线工具集。
          </p>
        </div>

        <div class="release-notes" id="releaseNotes">正在从边缘节点同步 ${safeFeedPath} ...</div>

        <div class="cta-row">
          <a id="btnDownloadApk" class="btn-cta" href="${safeFeedPath}" aria-disabled="true">
            <svg class="svg-icon" aria-hidden="true"><use href="#ic-download"></use></svg>
            <span id="btnDownloadText">等待发布包就绪</span>
          </a>
          <a class="btn-cta secondary" href="https://github.com/${safeRepoSlug}/releases" target="_blank" rel="noopener noreferrer">
            <span>GitHub Release 源站</span>
          </a>
        </div>
      </section>

      <aside class="qr-card surface-card" aria-label="备用机相机扫码直装">
        <div class="qr-frame" id="qrContainer" role="img" aria-label="APK 直装二维码"></div>
        <div style="font-weight:700;font-size:0.9rem;">备用机相机扫码直装</div>
        <p style="font-size:0.78rem;color:var(--text-secondary);" id="qrCaption">
          纯前端零依赖生成矢量二维码，扫码直连当前边缘节点下载
        </p>
      </aside>
    </div>

    <!-- APK SHA-256 & ARA-M Joint Certificate SHA-1 Matrix -->
    <section class="section-card surface-card" aria-labelledby="certHeading">
      <div class="section-head">
        <h2 id="certHeading">
          <svg class="svg-icon" style="color:var(--primary)" aria-hidden="true"><use href="#ic-shield"></use></svg>
          <span>安装包 SHA-256 与可写 eUICC 卡 ARA-M 白名单指纹矩阵</span>
        </h2>
      </div>
      <div class="hash-grid">
        <div class="hash-item">
          <div class="hash-top">
            <span class="hash-label">当前 APK SHA-256 校验值</span>
            <button type="button" class="btn-mini-copy" data-copy-target="apkSha256">
              <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>复制
            </button>
          </div>
          <code class="hash-val tabular" id="apkSha256">待版本源返回 sha256 字段</code>
        </div>
        <div class="hash-item">
          <div class="hash-top">
            <span class="hash-label">ARA-M Signer #1 (Community / ESTKme)</span>
            <button type="button" class="btn-mini-copy" data-copy-val="C47350C7BA682B34A3E584A0D58463EA42B1AD73">
              <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>复制 SHA-1
            </button>
          </div>
          <code class="hash-val tabular">C47350C7BA682B34A3E584A0D58463EA42B1AD73</code>
        </div>
        <div class="hash-item">
          <div class="hash-top">
            <span class="hash-label">ARA-M Signer #2 (9eSIM Compatible)</span>
            <button type="button" class="btn-mini-copy" data-copy-val="D1C0F48B370E74D4EA4770ED4C3CD70A3198D31F">
              <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>复制 SHA-1
            </button>
          </div>
          <code class="hash-val tabular">D1C0F48B370E74D4EA4770ED4C3CD70A3198D31F</code>
        </div>
        <div class="hash-item">
          <div class="hash-top">
            <span class="hash-label">ARA-M Signer #3 (SakuraSIM Compatible)</span>
            <button type="button" class="btn-mini-copy" data-copy-val="65D0571854AFEC519A90F92D7C5D8CF8148DA373">
              <svg class="svg-icon sm" aria-hidden="true"><use href="#ic-copy"></use></svg>复制 SHA-1
            </button>
          </div>
          <code class="hash-val tabular">65D0571854AFEC519A90F92D7C5D8CF8148DA373</code>
        </div>
      </div>
    </section>

    <!-- Live Edge Route Cache & Latency Probe -->
    <section class="section-card surface-card" aria-labelledby="probeHeading">
      <div class="section-head">
        <h2 id="probeHeading">
          <svg class="svg-icon" style="color:var(--primary)" aria-hidden="true"><use href="#ic-gauge"></use></svg>
          <span>白名单加速路由实时 X-Edge-Cache 与延迟测速</span>
        </h2>
        <button type="button" class="btn-mini-copy" id="btnReprobe">重新测速</button>
      </div>
      <div class="route-list" id="routeList"></div>
    </section>
  </div>

  <div class="toast" id="toast" role="status" aria-live="polite">已复制</div>

  <script>
    const PORTAL_ORIGIN = ${JSON.stringify(origin)};
    const PORTAL_SELF_URL = ${JSON.stringify(portalSelfUrl)};
    const PORTAL_FEED_PATH = ${JSON.stringify(feedPath)};
    const PORTAL_HEALTH_PATH = ${JSON.stringify(healthPath)};
    const PREF_KEY = 'esim_roampilot_portal_prefs_v3';

    function loadPrefs() {
      try { return JSON.parse(localStorage.getItem(PREF_KEY) || '{}') || {}; } catch (_) { return {}; }
    }
    function savePrefs(patch) {
      try { localStorage.setItem(PREF_KEY, JSON.stringify({ ...loadPrefs(), ...patch })); } catch (_) {}
    }

    const prefs = loadPrefs();
    let curTheme = prefs.theme || 'titanium';
    let curMode = prefs.mode || 'dark';

    function applyTheme(t, m) {
      curTheme = ['titanium', 'tactical', 'bento', 'aurora', 'nomad'].includes(t) ? t : 'titanium';
      curMode = m === 'light' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', curTheme);
      document.documentElement.setAttribute('data-mode', curMode);
      document.getElementById('modeIcon').innerHTML =
        curMode === 'dark' ? '<use href="#ic-sun"></use>' : '<use href="#ic-moon"></use>';
      document.querySelectorAll('[data-set-theme]').forEach((b) => {
        b.setAttribute('aria-pressed', b.getAttribute('data-set-theme') === curTheme ? 'true' : 'false');
      });
      savePrefs({ theme: curTheme, mode: curMode });
    }

    let toastTimer = null;
    function showToast(msg) {
      const el = document.getElementById('toast');
      el.textContent = msg;
      el.classList.add('show');
      if (toastTimer) clearTimeout(toastTimer);
      toastTimer = setTimeout(() => el.classList.remove('show'), 2200);
    }

    // -------------------------------------------------------------------------
    // Minimal Pure-JS ISO/IEC 18004 QR Code SVG Encoder (Versions 1..7, ECC-L)
    // -------------------------------------------------------------------------
    function renderQrSvg(text) {
      const bytes = Array.from(new TextEncoder().encode(text));
      // [version, totalCodewords, ecPerBlock, numBlocks, alignCenters]
      const VERSIONS = [
        [1, 26, 7, 1, []],
        [2, 44, 10, 1, [6, 18]],
        [3, 70, 15, 1, [6, 22]],
        [4, 100, 20, 1, [6, 26]],
        [5, 134, 26, 1, [6, 30]],
        [6, 172, 18, 2, [6, 34]],
        [7, 196, 20, 2, [6, 22, 38]],
      ];
      let spec = null;
      for (const v of VERSIONS) {
        const dataCap = v[1] - v[2] * v[3];
        if (bytes.length + 2 <= dataCap) { spec = v; break; }
      }
      if (!spec) spec = VERSIONS[VERSIONS.length - 1];
      const [ver, totalCw, ecLen, blocks, align] = spec;
      const dataTotal = totalCw - ecLen * blocks;
      const payload = bytes.slice(0, dataTotal - 2);

      const bits = [];
      const pushBits = (val, len) => {
        for (let i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1);
      };
      pushBits(0b0100, 4); // Byte mode
      pushBits(payload.length, 8);
      for (const b of payload) pushBits(b, 8);
      pushBits(0, Math.min(4, dataTotal * 8 - bits.length));
      while (bits.length % 8 !== 0) bits.push(0);
      const dataCw = [];
      for (let i = 0; i < bits.length; i += 8) {
        let byte = 0;
        for (let j = 0; j < 8; j++) byte = (byte << 1) | bits[i + j];
        dataCw.push(byte);
      }
      let padToggle = 0;
      while (dataCw.length < dataTotal) {
        dataCw.push(padToggle % 2 === 0 ? 0xEC : 0x11);
        padToggle++;
      }

      // GF(256) tables (0x11D)
      const exp = new Uint8Array(512);
      const log = new Uint8Array(256);
      let x = 1;
      for (let i = 0; i < 255; i++) {
        exp[i] = x; log[x] = i;
        x <<= 1; if (x & 0x100) x ^= 0x11D;
      }
      for (let i = 255; i < 512; i++) exp[i] = exp[i - 255];
      const gfMul = (a, b) => (a === 0 || b === 0 ? 0 : exp[log[a] + log[b]]);

      let gen = [1];
      for (let i = 0; i < ecLen; i++) {
        const next = new Array(gen.length + 1).fill(0);
        for (let j = 0; j < gen.length; j++) {
          next[j] ^= gen[j];
          next[j + 1] ^= gfMul(gen[j], exp[i]);
        }
        gen = next;
      }

      const dataBlocks = [];
      const ecBlocks = [];
      const blockLen = Math.floor(dataTotal / blocks);
      for (let b = 0; b < blocks; b++) {
        const slice = dataCw.slice(b * blockLen, (b + 1) * blockLen);
        dataBlocks.push(slice);
        const rem = new Uint8Array(ecLen);
        for (const d of slice) {
          const factor = d ^ rem[0];
          for (let i = 0; i < ecLen - 1; i++) rem[i] = rem[i + 1] ^ gfMul(gen[i + 1], factor);
          rem[ecLen - 1] = gfMul(gen[ecLen], factor);
        }
        ecBlocks.push(Array.from(rem));
      }

      const finalCw = [];
      for (let i = 0; i < blockLen; i++) for (let b = 0; b < blocks; b++) finalCw.push(dataBlocks[b][i]);
      for (let i = 0; i < ecLen; i++) for (let b = 0; b < blocks; b++) finalCw.push(ecBlocks[b][i]);

      const size = ver * 4 + 17;
      const mat = Array.from({ length: size }, () => new Int8Array(size));
      const used = Array.from({ length: size }, () => new Uint8Array(size));
      const setMod = (r, c, val) => {
        if (r >= 0 && r < size && c >= 0 && c < size) { mat[r][c] = val ? 1 : 0; used[r][c] = 1; }
      };

      const drawFinder = (r0, c0) => {
        for (let dr = -1; dr <= 7; dr++) {
          for (let dc = -1; dc <= 7; dc++) {
            const inside = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
            const ring = dr === 0 || dr === 6 || dc === 0 || dc === 6;
            const core = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
            setMod(r0 + dr, c0 + dc, inside && (ring || core));
          }
        }
      };
      drawFinder(0, 0);
      drawFinder(0, size - 7);
      drawFinder(size - 7, 0);

      for (let i = 8; i < size - 8; i++) {
        setMod(6, i, i % 2 === 0);
        setMod(i, 6, i % 2 === 0);
      }

      for (const ar of align) {
        for (const ac of align) {
          if (used[ar][ac]) continue;
          for (let dr = -2; dr <= 2; dr++) {
            for (let dc = -2; dc <= 2; dc++) {
              setMod(ar + dr, ac + dc, Math.max(Math.abs(dr), Math.abs(dc)) !== 1);
            }
          }
        }
      }

      // Reserve format info & dark module
      for (let i = 0; i < 9; i++) {
        if (i !== 6) { used[8][i] = 1; used[i][8] = 1; }
      }
      for (let i = 0; i < 8; i++) {
        used[8][size - 1 - i] = 1;
        used[size - 1 - i][8] = 1;
      }
      setMod(size - 8, 8, 1);

      if (ver >= 7) {
        let vRem = ver << 12;
        for (let i = 5; i >= 0; i--) if ((vRem >>> (i + 12)) & 1) vRem ^= 0x1F25 << i;
        const vInfo = (ver << 12) | vRem;
        for (let i = 0; i < 18; i++) {
          const bit = (vInfo >>> i) & 1;
          const r = Math.floor(i / 3), c = size - 11 + (i % 3);
          setMod(r, c, bit);
          setMod(c, r, bit);
        }
      }

      // Place data bits with Mask 0 ((r + c) % 2 === 0)
      const streamBits = [];
      for (const cw of finalCw) for (let b = 7; b >= 0; b--) streamBits.push((cw >>> b) & 1);
      let bitIdx = 0;
      let upward = true;
      for (let col = size - 1; col >= 1; col -= 2) {
        if (col === 6) col--;
        for (let step = 0; step < size; step++) {
          const r = upward ? size - 1 - step : step;
          for (let dx = 0; dx < 2; dx++) {
            const c = col - dx;
            if (!used[r][c]) {
              const rawBit = bitIdx < streamBits.length ? streamBits[bitIdx++] : 0;
              mat[r][c] = rawBit ^ ((r + c) % 2 === 0 ? 1 : 0);
            }
          }
        }
        upward = !upward;
      }

      // Format info for ECC-L (01) + Mask 0 (000) -> data5 = 0b01000 = 8
      const data5 = 0b01000;
      let fRem = data5 << 10;
      for (let i = 4; i >= 0; i--) if ((fRem >>> (i + 10)) & 1) fRem ^= 0x537 << i;
      const fmt = ((data5 << 10) | fRem) ^ 0x5412;
      const fCoordsA = [[8,0],[8,1],[8,2],[8,3],[8,4],[8,5],[8,7],[8,8],[7,8],[5,8],[4,8],[3,8],[2,8],[1,8],[0,8]];
      for (let i = 0; i < 15; i++) {
        const bit = (fmt >>> i) & 1;
        const [r, c] = fCoordsA[14 - i];
        mat[r][c] = bit;
        if (i < 8) mat[8][size - 1 - i] = bit;
        else mat[size - 15 + i][8] = bit;
      }

      const quiet = 2;
      const dim = size + quiet * 2;
      let path = '';
      for (let r = 0; r < size; r++) {
        for (let c = 0; c < size; c++) {
          if (mat[r][c]) path += 'M' + (c + quiet) + ',' + (r + quiet) + 'h1v1h-1z';
        }
      }
      return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + dim + ' ' + dim + '" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="#FFFFFF"/><path d="' + path + '" fill="#0F172A"/></svg>';
    }

    async function loadUpdateFeed() {
      const verBadge = document.getElementById('verBadge');
      const dateBadge = document.getElementById('dateBadge');
      const notesEl = document.getElementById('releaseNotes');
      const btnApk = document.getElementById('btnDownloadApk');
      const btnText = document.getElementById('btnDownloadText');
      const shaEl = document.getElementById('apkSha256');
      const qrBox = document.getElementById('qrContainer');
      const alertBox = document.getElementById('portalAlert');

      qrBox.innerHTML = renderQrSvg(PORTAL_SELF_URL);

      try {
        const resp = await fetch(PORTAL_FEED_PATH);
        if (!resp.ok) throw new Error('HTTP ' + resp.status);
        const feed = await resp.json();
        const multiList =
          feed && feed.android && Array.isArray(feed.android.multi) ? feed.android.multi : [];
        const latest = multiList.length > 0 ? multiList[0] : null;

        if (!latest) {
          verBadge.textContent = 'v1.0.0 准备中';
          dateBadge.textContent = 'Edge Ready';
          notesEl.textContent =
            '当前仓库 update_feed.json 尚未推送首个 Release 资产记录。边缘缓存加速路由已全部就绪；发布首个 GitHub Release 后，此处将自动展示高速直装按钮与 APK 直装二维码。';
          return;
        }

        const version = latest.version || latest.tag || 'v1.0.0';
        const build = latest.build_number ? ' (Build ' + latest.build_number + ')' : '';
        verBadge.textContent = version + build;
        if (latest.published_at || latest.date) {
          dateBadge.textContent = String(latest.published_at || latest.date).slice(0, 10);
        }
        notesEl.textContent =
          latest.changelog || latest.release_notes || latest.notes || '包含最新全通道 eSIM 管理与 VoWiFi 稳定性更新。';

        const dlUrl = latest.download_url || '';
        if (dlUrl) {
          btnApk.href = dlUrl;
          btnApk.removeAttribute('aria-disabled');
          btnText.textContent = '高速下载 APK (' + version + ')';
          qrBox.innerHTML = renderQrSvg(dlUrl);
          document.getElementById('qrCaption').textContent = '扫码直连边缘节点下载 ' + version + ' 安装包';
        }
        if (latest.sha256) {
          shaEl.textContent = String(latest.sha256).toUpperCase();
        }
      } catch (e) {
        verBadge.textContent = 'Feed 同步待就绪';
        notesEl.textContent = '暂未读取到远端 update_feed.json（若仓库尚未创建 update-feed Release 属正常现象）。';
        alertBox.textContent = '提示：远端版本清单尚未发布或暂时不可达，您仍可先通过下方测速面板验证各边缘加速路由连通性。';
        alertBox.classList.add('show');
      }
    }

    async function runEdgeProbe() {
      const routes = [
        { label: '当前项目节点健康探针', path: PORTAL_HEALTH_PATH },
        { label: '当前项目版本更新源', path: PORTAL_FEED_PATH },
        { label: '运营商图标清单 (UK 234)', path: '/catalog/234.toml' },
        { label: '高清国旗矢量贴图缓存', path: '/flags/u1F1EC_u1F1E7.png' },
      ];
      const listEl = document.getElementById('routeList');
      listEl.innerHTML = routes
        .map(
          (r) =>
            '<div class="route-row">' +
            '<div><div class="route-path tabular">' +
            r.path +
            '</div><div style="font-size:0.75rem;color:var(--text-secondary)">' +
            r.label +
            '</div></div>' +
            '<div class="route-metrics"><span class="cache-tag tabular">测速中...</span></div>' +
            '</div>',
        )
        .join('');

      const rows = listEl.querySelectorAll('.route-row');
      for (let i = 0; i < routes.length; i++) {
        const r = routes[i];
        const metricEl = rows[i].querySelector('.route-metrics');
        const t0 = performance.now();
        try {
          const resp = await fetch(r.path, { method: r.path.endsWith('.png') ? 'HEAD' : 'GET' });
          const ms = Math.max(1, Math.round(performance.now() - t0));
          const cacheHdr = resp.headers.get('X-Edge-Cache') || 'DYNAMIC';
          const cls = cacheHdr === 'HIT' ? 'cache-tag' : 'cache-tag miss';
          metricEl.innerHTML =
            '<span class="' +
            cls +
            ' tabular">' +
            cacheHdr +
            ' · HTTP ' +
            resp.status +
            '</span>' +
            '<strong class="tabular" style="font-size:0.84rem;">' +
            ms +
            ' ms</strong>';
        } catch (_) {
          metricEl.innerHTML = '<span class="cache-tag miss tabular">ERROR</span>';
        }
      }
    }

    document.addEventListener('DOMContentLoaded', () => {
      applyTheme(curTheme, curMode);
      document.querySelectorAll('[data-set-theme]').forEach((b) => {
        b.addEventListener('click', () => applyTheme(b.getAttribute('data-set-theme'), curMode));
      });
      document.getElementById('btnMode').addEventListener('click', () => {
        applyTheme(curTheme, curMode === 'dark' ? 'light' : 'dark');
      });
      document.getElementById('btnReprobe').addEventListener('click', runEdgeProbe);

      document.addEventListener('click', async (e) => {
        const btn = e.target.closest ? e.target.closest('[data-copy-val],[data-copy-target]') : null;
        if (!btn) return;
        let val = btn.getAttribute('data-copy-val') || '';
        const targetId = btn.getAttribute('data-copy-target');
        if (targetId) {
          val = (document.getElementById(targetId)?.textContent || '').trim();
          if (targetId === 'apkSha256' && !/^[A-Fa-f0-9]{64}$/.test(val)) {
            showToast('当前版本源暂未返回 SHA-256 指纹');
            return;
          }
        }
        if (!val) return;
        try {
          await navigator.clipboard.writeText(val);
          showToast('已复制指纹');
        } catch (_) {}
      });

      loadUpdateFeed();
      runEdgeProbe();
    });
  </script>
</body>
</html>`;
}
