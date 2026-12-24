import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../settings/build_capabilities.dart';
import 'platform_adapter.dart';

/// Checks both the selected reader and the adapter that will execute its APDUs.
bool supportsVowifiReader(Reader? reader, {Adapter? adapter}) {
  if (reader == null) return false;
  final source = reader.source;
  final connectedSource = adapter?.connectedReader?.id == reader.id
      ? adapter?.connectedReader?.source
      : null;
  return BuildCapabilities.isVowifiReaderAvailable(
    isAndroid: PlatformX.isAndroid,
    isOmapi:
        source is OmapiAdapter ||
        adapter is OmapiAdapter ||
        connectedSource is OmapiAdapter,
    supportsRawApdu:
        source.supportsRawApdu &&
        (adapter?.supportsRawApdu ?? true) &&
        (connectedSource?.supportsRawApdu ?? true),
  );
}

void requireVowifiReader(Adapter adapter, Reader reader) {
  if (!supportsVowifiReader(reader, adapter: adapter)) {
    throw UnsupportedError(
      'VoWiFi requires a raw basic-channel reader; Android and OMAPI adapters are not supported.',
    );
  }
}

/// Checks whether [reader] (and its executing [adapter]) can drive the
/// embedded `mobilecore` VoWiFi engine on iOS or Android:
/// - External raw-APDU USB CCID / BLE readers (iOS & Android)
/// - Android OMAPI internal SIM slots (via OMAPI logical-channel USIM/ISIM bridge),
///   rejecting mismatched/spoofed adapters.
bool supportsMobileVowifiReader(Reader? reader, {Adapter? adapter}) {
  if (reader == null) return false;
  final source = reader.source;
  final connectedSource = adapter?.connectedReader?.id == reader.id
      ? adapter?.connectedReader?.source
      : null;
  final sourceIsOmapi = source is OmapiAdapter;
  final adapterIsOmapi = adapter is OmapiAdapter;
  final connectedIsOmapi = connectedSource is OmapiAdapter;
  // Never allow a non-OMAPI reader to execute through an OMAPI adapter or vice versa.
  if (!sourceIsOmapi && (adapterIsOmapi || connectedIsOmapi)) {
    return false;
  }
  final isOmapi = sourceIsOmapi || adapterIsOmapi || connectedIsOmapi;
  return BuildCapabilities.isMobileVowifiReaderAvailable(
    isOmapi: isOmapi,
    isAndroid: PlatformX.isAndroid,
    supportsRawApdu:
        source.supportsRawApdu &&
        (adapter?.supportsRawApdu ?? true) &&
        (connectedSource?.supportsRawApdu ?? true),
  );
}

void requireMobileVowifiReader(Adapter adapter, Reader reader) {
  if (!supportsMobileVowifiReader(reader, adapter: adapter)) {
    throw UnsupportedError(
      'VoWiFi requires an external USB CCID/BLE reader or an Android OMAPI SIM slot.',
    );
  }
}
