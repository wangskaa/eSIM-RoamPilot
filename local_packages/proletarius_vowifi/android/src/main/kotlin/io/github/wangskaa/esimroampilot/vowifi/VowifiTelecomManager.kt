package io.github.wangskaa.esimroampilot.vowifi

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.telecom.DisconnectCause
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.util.Log
import java.util.concurrent.atomic.AtomicReference

/**
 * Coordinates the self-managed Android Telecom PhoneAccount and active
 * [VowifiTelecomConnection] with [ProletariusVowifiPlugin].
 *
 * Gracefully degrades to a no-op on API < 26 or devices without Telecom support
 * so VoWiFi calls continue working via [VoWiFiEngineForegroundService].
 */
object VowifiTelecomManager {
    private const val TAG = "VowifiTelecomManager"
    private const val ACCOUNT_ID = "esim_roampilot_vowifi_self_managed"

    interface ActionListener {
        fun onSystemCallAction(action: String)
        fun onSystemAudioHint(muted: Boolean, speaker: Boolean)
        fun onSystemDtmf(digit: String) {}
    }

    private val listenerRef = AtomicReference<ActionListener?>(null)
    private val activeConnectionRef = AtomicReference<VowifiTelecomConnection?>(null)

    @Volatile
    private var accountRegistered = false

    @Volatile
    private var activeCallKey: String? = null

    fun setActionListener(listener: ActionListener?) {
        listenerRef.set(listener)
    }

    fun attachConnection(conn: VowifiTelecomConnection) {
        val prev = activeConnectionRef.getAndSet(conn)
        if (prev != null && prev !== conn) {
            prev.finishWithCause(DisconnectCause.LOCAL)
        }
    }

    fun detachConnection(conn: VowifiTelecomConnection) {
        activeConnectionRef.compareAndSet(conn, null)
    }

    fun onConnectionCreationFailed() {
        activeCallKey = null
    }

    internal fun dispatchSystemAction(action: String) {
        listenerRef.get()?.onSystemCallAction(action)
    }

    internal fun dispatchAudioHint(muted: Boolean, speaker: Boolean) {
        listenerRef.get()?.onSystemAudioHint(muted = muted, speaker = speaker)
    }

    internal fun dispatchDtmf(digit: String) {
        listenerRef.get()?.onSystemDtmf(digit)
    }

    fun ensurePhoneAccountRegistered(context: Context): PhoneAccountHandle? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val appCtx = context.applicationContext
        val tm = appCtx.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
            ?: return null
        val handle = PhoneAccountHandle(
            ComponentName(appCtx, VowifiConnectionService::class.java),
            ACCOUNT_ID,
        )
        if (!accountRegistered) {
            val ok = runCatching {
                val account = PhoneAccount.builder(handle, "eSIM-RoamPilot VoWiFi")
                    .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
                    .build()
                tm.registerPhoneAccount(account)
                true
            }.onFailure { err ->
                Log.w(TAG, "registerPhoneAccount unavailable: ${err.message}")
            }.getOrDefault(false)
            accountRegistered = ok
        }
        return if (accountRegistered) handle else null
    }

    fun syncCallState(
        context: Context,
        direction: String,
        state: String,
        peer: String,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val normalizedState = state.lowercase()
        val activeStates = setOf(
            "incoming",
            "ringing",
            "dialing",
            "calling",
            "outgoing",
            "early",
            "connecting",
            "active",
        )
        if (normalizedState !in activeStates) {
            clearActiveCall()
            return
        }

        val handle = ensurePhoneAccountRegistered(context) ?: return
        val tm = context.applicationContext.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
            ?: return

        val key = "$direction|$peer"
        if (activeCallKey != key) {
            activeCallKey = key
            val extras = Bundle().apply {
                putString(VowifiConnectionService.EXTRA_PEER_ADDRESS, peer)
                putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, handle)
            }
            if (direction == "incoming" && normalizedState in setOf("incoming", "ringing")) {
                runCatching { tm.addNewIncomingCall(handle, extras) }
                    .onFailure { Log.w(TAG, "addNewIncomingCall skipped: ${it.message}") }
            } else if (direction == "outgoing") {
                val uri = Uri.fromParts("tel", peer.ifBlank { "vowifi" }, null)
                val callExtras = Bundle().apply {
                    putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, handle)
                    putBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS, extras)
                }
                runCatching { tm.placeCall(uri, callExtras) }
                    .onFailure { Log.w(TAG, "placeCall skipped: ${it.message}") }
            }
        }

        val conn = activeConnectionRef.get() ?: return
        when (normalizedState) {
            "active" -> runCatching { conn.setActive() }
            "dialing", "calling", "outgoing", "early", "connecting" ->
                if (!conn.isIncoming) runCatching { conn.setDialing() }
        }
    }

    fun clearActiveCall() {
        activeCallKey = null
        activeConnectionRef.getAndSet(null)?.let { conn ->
            runCatching { conn.finishWithCause(DisconnectCause.LOCAL) }
        }
    }
}
