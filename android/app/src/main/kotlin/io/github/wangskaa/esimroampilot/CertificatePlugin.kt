package io.github.wangskaa.esimroampilot

import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.util.*

class CertificatePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        @Suppress("DEPRECATION")
        internal fun readCurrentSignatures(context: Context): Array<Signature>? {
            val info =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    context.packageManager.getPackageInfo(
                        context.packageName,
                        PackageManager.GET_SIGNING_CERTIFICATES,
                    )
                } else {
                    context.packageManager.getPackageInfo(
                        context.packageName,
                        PackageManager.GET_SIGNATURES,
                    )
                }

            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.signingInfo?.apkContentsSigners
            } else {
                info.signatures
            }
        }

        @Suppress("DEPRECATION")
        internal fun readAramSignatures(context: Context): Array<Signature>? {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                return context.packageManager
                    .getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES)
                    .signatures
            }

            val signingInfo =
                context.packageManager
                    .getPackageInfo(
                        context.packageName,
                        PackageManager.GET_SIGNING_CERTIFICATES,
                    )
                    .signingInfo ?: return null

            // Existing Android SecureElement releases authorize the oldest signer after a key
            // rotation, while newer native OMAPI releases authorize the current signer. Returning
            // the verified signing lineage lets the ARA-M page cover both implementations.
            return if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory?.takeIf { it.isNotEmpty() }
                    ?: signingInfo.apkContentsSigners
            }
        }

        internal fun readAramSha1Hashes(context: Context): List<String> =
            computeHashes(readAramSignatures(context)).sha1

        /**
         * Formats each 40-char SHA-1 certificate fingerprint as `8-hex…8-hex` so
         * the 3-cert ARA-M co-signing state can be verified in one glance without
         * colliding with `DiagnosticsService`'s contiguous 89xx ICCID/EID redactor.
         */
        internal fun summarizeSha1HashesForDiagnostics(sha1Hashes: List<String>): String {
            if (sha1Hashes.isEmpty()) return "0 signers"
            val masked = sha1Hashes.map { raw ->
                val clean = raw.replace(":", "").trim().uppercase(Locale.ROOT)
                if (clean.length >= 16) "${clean.take(8)}…${clean.takeLast(8)}" else clean
            }
            return "${masked.size} signer(s) [${masked.joinToString(", ")}]"
        }

        private fun computeHashes(signatures: Array<Signature>?): CertificateHashes {
            val certificates = signatures.orEmpty().map { it.toByteArray() }
            return CertificateHashes(
                sha256 = certificates.map { hashBytes(it, "SHA-256") }.distinct(),
                sha1 = certificates.map { hashBytes(it, "SHA-1") }.distinct(),
            )
        }

        private fun hashBytes(cert: ByteArray, algorithm: String): String {
            val md = MessageDigest.getInstance(algorithm)
            val digest = md.digest(cert)
            return digest.joinToString("") { "%02X".format(it) }
        }

        private data class CertificateHashes(val sha256: List<String>, val sha1: List<String>)
    }

    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "ee.nekoko.certificate_plugin")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "getCertificateHashes") {
            try {
                val currentHashes = computeHashes(readCurrentSignatures(context))
                val aramHashes = computeHashes(readAramSignatures(context))

                result.success(
                        mapOf(
                                "sha256" to currentHashes.sha256,
                                "sha1" to currentHashes.sha1,
                                "aramSha256" to aramHashes.sha256,
                                "aramSha1" to aramHashes.sha1
                        )
                )
            } catch (e: Exception) {
                result.error("ERROR", e.message, null)
            }
        } else if (call.method == "getAbi") {
            try {
                result.success(Build.SUPPORTED_ABIS.toList())
            } catch (e: Exception) {
                result.error("ERROR", e.message, null)
            }
        } else {
            result.notImplemented()
        }
    }
}
