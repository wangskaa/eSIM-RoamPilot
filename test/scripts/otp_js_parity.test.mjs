import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');

test('remote_gateway_dashboard.dart extractOtpJs & stripOtpTag match shared 4-end OTP corpus', () => {
  const dashboardPath = path.join(repoRoot, 'lib', 'services', 'remote_gateway_dashboard.dart');
  const servicePath = path.join(repoRoot, 'lib', 'services', 'remote_gateway_service.dart');
  const gatewayDart = fs.existsSync(dashboardPath)
    ? fs.readFileSync(dashboardPath, 'utf8')
    : fs.readFileSync(servicePath, 'utf8');
  const startIdx = gatewayDart.indexOf('function extractOtpJs(body){');
  assert.notEqual(startIdx, -1, 'extractOtpJs not found in remote_gateway_dashboard.dart');
  const endMarker = '\nasync function api(';
  const endIdx = gatewayDart.indexOf(endMarker, startIdx);
  assert.notEqual(endIdx, -1, 'end of extractOtpJs/stripOtpTag block not found');

  // Dart raw-ish multiline string escapes `\$` inside `_dashboardHtml`; unescape `\$` -> `$`
  const jsSource = gatewayDart.slice(startIdx, endIdx).replace(/\\\$/g, '$');
  const ctx = {};
  vm.createContext(ctx);
  vm.runInContext(
    `${jsSource}\nglobalThis.extractOtpJs = extractOtpJs;\nglobalThis.stripOtpTag = stripOtpTag;`,
    ctx,
  );

  const corpus = JSON.parse(
    fs.readFileSync(
      path.join(repoRoot, 'test', 'fixtures', 'otp_shared_cases.json'),
      'utf8',
    ),
  );

  for (const item of corpus.extract) {
    const got = ctx.extractOtpJs(item.body) || null;
    assert.equal(
      got,
      item.otp,
      `JS extractOtpJs("${item.body}") => ${JSON.stringify(got)}, expected ${JSON.stringify(item.otp)}`,
    );
  }

  for (const item of corpus.stripPrefix) {
    assert.equal(ctx.stripOtpTag(item.raw), item.digits);
  }
});

test('cloudflare-tunnel/worker.js extractOtp & stripOtpPrefix match shared 5-end OTP corpus', async () => {
  const { default: tunnelWorker } = await import('../../cloudflare-tunnel/worker.js');
  const resp = await tunnelWorker.fetch(new Request('https://sms-kv.example.com/roampilot'), {}, {});
  const html = await resp.text();

  const startIdx = html.indexOf('function normalizeMatchedOtp(raw)');
  assert.notEqual(startIdx, -1, 'normalizeMatchedOtp not found in cloudflare-tunnel HTML');
  const endMarker = 'function inferIsoBadge(';
  const endIdx = html.indexOf(endMarker, startIdx);
  assert.notEqual(endIdx, -1, 'inferIsoBadge marker not found in cloudflare-tunnel HTML');

  const jsSource = html.slice(startIdx, endIdx);
  const ctx = {};
  vm.createContext(ctx);
  vm.runInContext(
    `${jsSource}\nglobalThis.extractOtp = extractOtp;\nglobalThis.stripOtpPrefix = stripOtpPrefix;`,
    ctx,
  );

  const corpus = JSON.parse(
    fs.readFileSync(
      path.join(repoRoot, 'test', 'fixtures', 'otp_shared_cases.json'),
      'utf8',
    ),
  );

  for (const item of corpus.extract) {
    const got = ctx.extractOtp(item.body) || null;
    assert.equal(
      got,
      item.otp,
      `Worker extractOtp("${item.body}") => ${JSON.stringify(got)}, expected ${JSON.stringify(item.otp)}`,
    );
  }

  for (const item of corpus.stripPrefix) {
    assert.equal(ctx.stripOtpPrefix(item.raw), item.digits);
  }
});
