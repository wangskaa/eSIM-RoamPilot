package io.github.wangskaa.esimroampilot.vowifi

import android.net.Uri
import android.os.Build
import android.telecom.CallAudioState
import android.telecom.Connection
import android.telecom.ConnectionRequest
import android.telecom.ConnectionService
import android.telecom.DisconnectCause
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.util.Log

/**
 * Self-managed Android Telecom ConnectionService (API 26+) integrating
 * external-reader VoWiFi calls with Android system call state, audio focus,
 * and Bluetooth headset answer/hangup controls.
 */
class VowifiConnectionService : ConnectionService() {
    companion object {
        private const val TAG = "VowifiConnService"
        const val EXTRA_PEER_ADDRESS = "io.github.wangskaa.esimroampilot.vowifi.PEER"
    }

    override fun onCreateIncomingConnection(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ): Connection {
        val peer = request?.extras?.getString(EXTRA_PEER_ADDRESS)
            ?: request?.address?.schemeSpecificPart
            ?: "Unknown"
        Log.i(TAG, "onCreateIncomingConnection peer=$peer")
        val conn = VowifiTelecomConnection(peer = peer, isIncoming = true).apply {
            setRinging()
        }
        VowifiTelecomManager.attachConnection(conn)
        return conn
    }

    override fun onCreateIncomingConnectionFailed(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ) {
        Log.w(TAG, "onCreateIncomingConnectionFailed")
        VowifiTelecomManager.onConnectionCreationFailed()
    }

    override fun onCreateOutgoingConnection(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ): Connection {
        val peer = request?.extras?.getString(EXTRA_PEER_ADDRESS)
            ?: request?.address?.schemeSpecificPart
            ?: ""
        Log.i(TAG, "onCreateOutgoingConnection peer=$peer")
        val conn = VowifiTelecomConnection(peer = peer, isIncoming = false).apply {
            setDialing()
        }
        VowifiTelecomManager.attachConnection(conn)
        return conn
    }

    override fun onCreateOutgoingConnectionFailed(
        connectionManagerPhoneAccount: PhoneAccountHandle?,
        request: ConnectionRequest?,
    ) {
        Log.w(TAG, "onCreateOutgoingConnectionFailed")
        VowifiTelecomManager.onConnectionCreationFailed()
    }
}

class VowifiTelecomConnection(
    val peer: String,
    val isIncoming: Boolean,
) : Connection() {
    init {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            connectionProperties = PROPERTY_SELF_MANAGED
            audioModeIsVoip = true
        }
        connectionCapabilities = CAPABILITY_MUTE or CAPABILITY_HOLD or CAPABILITY_SUPPORT_HOLD
        if (peer.isNotBlank()) {
            setAddress(
                Uri.fromParts("tel", peer, null),
                TelecomManager.PRESENTATION_ALLOWED,
            )
            setCallerDisplayName(peer, TelecomManager.PRESENTATION_ALLOWED)
        }
    }

    override fun onShowIncomingCallUi() {
        // The Flutter VoWiFi screen and VoWiFiEngineForegroundService full-screen
        // notification own the incoming-call presentation for self-managed calls.
    }

    override fun onAnswer() {
        VowifiTelecomManager.dispatchSystemAction("answer")
        setActive()
    }

    override fun onReject() {
        VowifiTelecomManager.dispatchSystemAction("reject")
        finishWithCause(DisconnectCause.REJECTED)
    }

    override fun onDisconnect() {
        VowifiTelecomManager.dispatchSystemAction("hangup")
        finishWithCause(DisconnectCause.LOCAL)
    }

    override fun onAbort() {
        VowifiTelecomManager.dispatchSystemAction("hangup")
        finishWithCause(DisconnectCause.CANCELED)
    }

    override fun onHold() {
        setOnHold()
        val speaker = callAudioState?.route == CallAudioState.ROUTE_SPEAKER
        VowifiTelecomManager.dispatchAudioHint(muted = true, speaker = speaker)
    }

    override fun onUnhold() {
        setActive()
        val speaker = callAudioState?.route == CallAudioState.ROUTE_SPEAKER
        VowifiTelecomManager.dispatchAudioHint(muted = false, speaker = speaker)
    }

    override fun onPlayDtmfTone(c: Char) {
        VowifiTelecomManager.dispatchDtmf(c.toString())
    }

    override fun onCallAudioStateChanged(state: CallAudioState?) {
        if (state == null) return
        VowifiTelecomManager.dispatchAudioHint(
            muted = state.isMuted,
            speaker = state.route == CallAudioState.ROUTE_SPEAKER,
        )
    }

    fun finishWithCause(causeCode: Int) {
        if (state != STATE_DISCONNECTED) {
            setDisconnected(DisconnectCause(causeCode))
        }
        destroy()
        VowifiTelecomManager.detachConnection(this)
    }
}
