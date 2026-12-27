import 'dart:typed_data';

import 'hex_utils.dart';

/// Read-only lookup metadata for known eUICC Certificate Issuer (CI) Subject
/// Key Identifiers (PKIDs) reported in `EUICCInfo2` (`euiccCiPKIdListForSigning`
/// and `euiccCiPKIdListForVerification`).
///
/// Note: This registry is strictly for human-readable UI & diagnostics display.
/// ES9+ TLS transport roots remain governed exclusively by `GsmaRootCiCerts`.
class EuiccCiEntry {
  const EuiccCiEntry({
    required this.skiHex,
    required this.displayName,
    required this.tierTag,
    this.isTestCi = false,
  });

  /// 40-character uppercase SHA-1 Subject Key Identifier hex string.
  final String skiHex;

  /// Human-readable Certificate Issuer name.
  final String displayName;

  /// Compact uppercase ASCII classification badge (`LIVE`, `CN LIVE`, `SGP.26 TEST`, etc.).
  final String tierTag;

  /// True when the CI belongs to a test/sandbox specification (e.g. GSMA SGP.26).
  final bool isTestCi;
}

class EuiccCiRegistry {
  EuiccCiRegistry._();

  static const Map<String, EuiccCiEntry> _byUpperSki = <String, EuiccCiEntry>{
    // Official GSMA SGP.21 / SGP.22 Live Production Root CIs (aligned with GsmaRootCiCerts)
    '81370F5125D0B1D408D4C3B232E6D25E795BEBFB': EuiccCiEntry(
      skiHex: '81370F5125D0B1D408D4C3B232E6D25E795BEBFB',
      displayName: 'GSMA RSP2 Root CI1 (DigiCert)',
      tierTag: 'LIVE',
    ),
    '4C27967AD20C14B391E9601E41E604AD57C0222F': EuiccCiEntry(
      skiHex: '4C27967AD20C14B391E9601E41E604AD57C0222F',
      displayName: 'OISTE GSMA CI G1 (WISeKey)',
      tierTag: 'LIVE',
    ),
    '16704B7F351E3607F18C4B70005C3A003DFD414A': EuiccCiEntry(
      skiHex: '16704B7F351E3607F18C4B70005C3A003DFD414A',
      displayName: 'Entrust eSIM Root CA',
      tierTag: 'LIVE',
    ),

    // Regional / Carrier Production Root CIs
    '148030FC246C02FF222106125A8D6BDA990AFBE9': EuiccCiEntry(
      skiHex: '148030FC246C02FF222106125A8D6BDA990AFBE9',
      displayName: 'CAICT / Taier CI (泰尔泛在)',
      tierTag: 'CN LIVE',
    ),
    '16B5D16048E3EA02BD4B606E5F77A4BF20808D83': EuiccCiEntry(
      skiHex: '16B5D16048E3EA02BD4B606E5F77A4BF20808D83',
      displayName: 'China Unicom CI (中国联通)',
      tierTag: 'CN LIVE',
    ),
    'CDF6D1C0A7B07F98A861B6E378B82F648D99663E': EuiccCiEntry(
      skiHex: 'CDF6D1C0A7B07F98A861B6E378B82F648D99663E',
      displayName: 'China Mobile CI (中国移动)',
      tierTag: 'CN LIVE',
    ),
    'D3EF83FC503F9C6EC4B7F6AE055B7F1373D4AB1E': EuiccCiEntry(
      skiHex: 'D3EF83FC503F9C6EC4B7F6AE055B7F1373D4AB1E',
      displayName: 'China Telecom CI (中国电信)',
      tierTag: 'CN LIVE',
    ),

    // OEM / Removable eUICC Vendor CIs
    'B60F0B897FD630B88CFED6161F8EA808C5382AC3': EuiccCiEntry(
      skiHex: 'B60F0B897FD630B88CFED6161F8EA808C5382AC3',
      displayName: 'Google Pixel CI',
      tierTag: 'OEM',
    ),
    '0B1359633D2AB469761CA9D82B2229350DB722D7': EuiccCiEntry(
      skiHex: '0B1359633D2AB469761CA9D82B2229350DB722D7',
      displayName: '5ber.eSIM Vendor CI',
      tierTag: 'VENDOR',
    ),

    // GSMA SGP.26 & Legacy Lab Test CIs
    'F54172BDF98A95D65CBEB88A38A1C11D800A85C3': EuiccCiEntry(
      skiHex: 'F54172BDF98A95D65CBEB88A38A1C11D800A85C3',
      displayName: 'GSMA SGP.26 Test CI (NIST)',
      tierTag: 'SGP.26 TEST',
      isTestCi: true,
    ),
    'C0BC70BA36929D43B467FF57570530E57AB8FCD8': EuiccCiEntry(
      skiHex: 'C0BC70BA36929D43B467FF57570530E57AB8FCD8',
      displayName: 'GSMA SGP.26 Test CI (Brainpool)',
      tierTag: 'SGP.26 TEST',
      isTestCi: true,
    ),
    '34EECF13156518D48D30BDF06853404D115F955D': EuiccCiEntry(
      skiHex: '34EECF13156518D48D30BDF06853404D115F955D',
      displayName: 'GSMA SGP.26 v3 Test CI (NIST)',
      tierTag: 'SGP.26 TEST',
      isTestCi: true,
    ),
    '2209F61CD9EC5C9C854E787341FF83ECF9776A5B': EuiccCiEntry(
      skiHex: '2209F61CD9EC5C9C854E787341FF83ECF9776A5B',
      displayName: 'GSMA SGP.26 v3 Test CI (Brainpool)',
      tierTag: 'SGP.26 TEST',
      isTestCi: true,
    ),
    '665A1433D67C1A2C5DB8B52C967F10A057BA5CB2': EuiccCiEntry(
      skiHex: '665A1433D67C1A2C5DB8B52C967F10A057BA5CB2',
      displayName: 'Symantec RSP Test CI',
      tierTag: 'TEST',
      isTestCi: true,
    ),
  };

  /// Looks up a CI entry by raw hex string (case-insensitive, ignores spaces/colons).
  static EuiccCiEntry? lookupHex(String rawHex) {
    final normalized = rawHex
        .replaceAll(RegExp(r'[\s:-]'), '')
        .trim()
        .toUpperCase();
    if (normalized.isEmpty) return null;
    return _byUpperSki[normalized];
  }

  /// Looks up a CI entry by raw SKI bytes.
  static EuiccCiEntry? lookupBytes(Uint8List skiBytes) {
    if (skiBytes.isEmpty) return null;
    return _byUpperSki[HexUtils.bytesToHex(skiBytes).toUpperCase()];
  }
}
