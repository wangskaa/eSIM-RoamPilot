import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');

test('remote_gateway_service.dart extractOtpJs & stripOtpTag match shared 4-end OTP corpus', () => {
  const gatewayDart = fs.readFileSync(
    path.join(repoRoot, 'lib', 'services', 'remote_gateway_service.dart'),
    'utf8',
  );
  const startIdx = gatewayDart.indexOf('function extractOtpJs(body){');
  assert.notEqual(startIdx, -1, 'extractOtpJs not found in remote_gateway_service.dart');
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
