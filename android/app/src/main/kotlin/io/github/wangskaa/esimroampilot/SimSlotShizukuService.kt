package io.github.wangskaa.esimroampilot

import android.annotation.SuppressLint
import android.content.Context
import android.os.Binder
import android.os.Build
import android.os.Looper
import android.os.Process
import android.telephony.CellSignalStrength
import android.telephony.ServiceState
import android.telephony.SignalStrength
import android.telephony.SubscriptionInfo
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import kotlin.system.exitProcess

/**
 * Shared privileged (`com.android.shell`, UID 2000) physical SIM slot inspector
 * and power-toggle helper used by both [SimSlotShizukuService] (Shizuku) and
 * [AdbBridgeServer] (ADB helper) — 100% rootless.
 */
object PrivilegedSimSlotHelper {
    private const val TAG = "PrivSimSlotHelper"
    private const val SHELL_PACKAGE = "com.android.shell"

    internal fun buildShellContext(fallback: Context? = null): Context {
        if (Looper.myLooper() == null) {
            runCatching { Looper.prepareMainLooper() }
        }
        val sysCtx = fallback ?: run {
            val activityThread = Class.forName("android.app.ActivityThread")
            val thread = activityThread.getMethod("systemMain").invoke(null)
            activityThread.getMethod("getSystemContext").invoke(thread) as Context
        }
        return runCatching {
            sysCtx.createPackageContext(SHELL_PACKAGE, 0)
        }.getOrDefault(sysCtx)
    }

    internal fun stripTrailingBcdPadding(raw: String?): String? {
        val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val stripped = trimmed.trimEnd('F', 'f')
        return stripped.takeIf { it.isNotEmpty() }
    }

    internal fun splitSlotProperty(raw: String?, slotIndex: Int): String? {
        if (raw.isNullOrEmpty() || slotIndex < 0) return null
        val parts = raw.split(',')
        if (slotIndex >= parts.size) return null
        return parts[slotIndex].trim().takeIf { it.isNotEmpty() }
    }

    internal fun parsePlmn(numeric: String?): Pair<String, String>? {
        val clean = numeric?.trim()?.filter { it.isDigit() } ?: return null
        if (clean.length !in 5..6) return null
        return clean.substring(0, 3) to clean.substring(3)
    }

    internal fun readSystemProp(key: String): String? {
        return try {
            val cls = Class.forName("android.os.SystemProperties")
            val value = cls.getMethod("get", String::class.java, String::class.java)
                .invoke(null, key, "") as? String
            value?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            null
        }
    }

    internal fun simStateLabel(state: Int): String = when (state) {
        TelephonyManager.SIM_STATE_ABSENT -> "ABSENT"
        TelephonyManager.SIM_STATE_PIN_REQUIRED -> "PIN_REQUIRED"
        TelephonyManager.SIM_STATE_PUK_REQUIRED -> "PUK_REQUIRED"
        TelephonyManager.SIM_STATE_NETWORK_LOCKED -> "NETWORK_LOCKED"
        TelephonyManager.SIM_STATE_READY -> "READY"
        TelephonyManager.SIM_STATE_NOT_READY -> "NOT_READY"
        TelephonyManager.SIM_STATE_PERM_DISABLED -> "PERM_DISABLED"
        TelephonyManager.SIM_STATE_CARD_IO_ERROR -> "CARD_IO_ERROR"
        TelephonyManager.SIM_STATE_CARD_RESTRICTED -> "CARD_RESTRICTED"
        else -> "UNKNOWN"
    }

    internal fun isCardPhysicallyPresent(tmSimState: Int, propSimState: String?): Boolean {
        val upper = propSimState?.trim()?.uppercase()
        if (upper == "ABSENT") return false
        if (!upper.isNullOrEmpty() && upper != "UNKNOWN") {
            return true
        }
        return tmSimState != TelephonyManager.SIM_STATE_ABSENT &&
            tmSimState != TelephonyManager.SIM_STATE_UNKNOWN
    }

    internal fun networkTypeLabel(type: Int): String? = when (type) {
        TelephonyManager.NETWORK_TYPE_NR -> "5G NR"
        TelephonyManager.NETWORK_TYPE_LTE, 19 /* LTE_CA */ -> "4G LTE"
        TelephonyManager.NETWORK_TYPE_IWLAN -> "Wi-Fi Calling"
        TelephonyManager.NETWORK_TYPE_HSPAP,
        TelephonyManager.NETWORK_TYPE_HSPA,
        TelephonyManager.NETWORK_TYPE_HSDPA,
        TelephonyManager.NETWORK_TYPE_HSUPA,
        TelephonyManager.NETWORK_TYPE_UMTS,
        TelephonyManager.NETWORK_TYPE_TD_SCDMA,
        TelephonyManager.NETWORK_TYPE_EVDO_0,
        TelephonyManager.NETWORK_TYPE_EVDO_A,
        TelephonyManager.NETWORK_TYPE_EVDO_B -> "3G"
        TelephonyManager.NETWORK_TYPE_EDGE,
        TelephonyManager.NETWORK_TYPE_GPRS,
        TelephonyManager.NETWORK_TYPE_GSM,
        TelephonyManager.NETWORK_TYPE_CDMA,
        TelephonyManager.NETWORK_TYPE_1xRTT -> "2G"
        else -> null
    }

    private data class UiccSlotMeta(
        val physicalSlotIndex: Int,
        val cardId: Int?,
        val iccid: String?,
        val isEuicc: Boolean,
        val cardPresent: Boolean,
    )

    @SuppressLint("MissingPermission")
    fun inspectSlotsJson(context: Context, privilegeSource: String): String {
        return try {
            val tm = context.getSystemService(TelephonyManager::class.java)
                ?: (context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager)
            val sm = context.getSystemService(SubscriptionManager::class.java)
                ?: (context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager)
            if (tm == null || sm == null) {
                return JSONObject()
                    .put("ok", false)
                    .put("errorCode", "TELEPHONY_UNAVAILABLE")
                    .put("errorMessage", "Telephony services unavailable")
                    .toString()
            }

            val modemCount = resolveModemCount(tm)
            val uiccBySlot = readUiccCardsBySlot(tm)
            val activeSubs = runCatching { sm.activeSubscriptionInfoList.orEmpty() }.getOrDefault(emptyList())
            val availableSubs = readAvailableSubscriptions(sm, activeSubs)
            val assignedSubIds = mutableSetOf<Int>()

            val propSimStateRaw = readSystemProp("gsm.sim.state")
            val propSimAlphaRaw = readSystemProp("gsm.sim.operator.alpha")
            val propSimNumericRaw = readSystemProp("gsm.sim.operator.numeric")
            val propSimCountryRaw = readSystemProp("gsm.sim.operator.iso-country")
            val propNetAlphaRaw = readSystemProp("gsm.operator.alpha")
            val propNetRoamingRaw = readSystemProp("gsm.operator.isroaming")

            // Pass 1: exact active slot or UiccCardInfo cardId/iccid match.
            val matchedSubBySlot = HashMap<Int, SubscriptionInfo>()
            for (slot in 0 until modemCount) {
                val directActive = activeSubs.firstOrNull { it.simSlotIndex == slot }
                if (directActive != null) {
                    matchedSubBySlot[slot] = directActive
                    assignedSubIds.add(directActive.subscriptionId)
                    continue
                }
                val uicc = uiccBySlot[slot]
                if (uicc != null) {
                    val byUicc = availableSubs.firstOrNull { sub ->
                        sub.subscriptionId !in assignedSubIds &&
                            sub.simSlotIndex < 0 &&
                            ((uicc.iccid != null && stripTrailingBcdPadding(sub.iccId) == uicc.iccid) ||
                                (uicc.cardId != null && uicc.cardId >= 0 && readSubCardId(sub) == uicc.cardId))
                    }
                    if (byUicc != null) {
                        matchedSubBySlot[slot] = byUicc
                        assignedSubIds.add(byUicc.subscriptionId)
                    }
                }
            }

            // Pass 2: match remaining disabled present slots by slot radio properties (PLMN / SPN)
            // or unique remaining unassigned physical subscription.
            val unmatchedPresentSlots = mutableListOf<Int>()
            for (slot in 0 until modemCount) {
                if (matchedSubBySlot.containsKey(slot)) continue
                val tmState = runCatching { tm.getSimState(slot) }.getOrDefault(TelephonyManager.SIM_STATE_UNKNOWN)
                val propState = splitSlotProperty(propSimStateRaw, slot)
                val uiccPresent = uiccBySlot[slot]?.cardPresent == true
                if (!uiccPresent && !isCardPhysicallyPresent(tmState, propState)) continue

                val propPlmn = splitSlotProperty(propSimNumericRaw, slot)?.filter { it.isDigit() }
                val propAlpha = splitSlotProperty(propSimAlphaRaw, slot)
                val candidate = availableSubs.firstOrNull { sub ->
                    if (sub.subscriptionId in assignedSubIds || sub.simSlotIndex >= 0 || isSubEmbedded(sub)) {
                        return@firstOrNull false
                    }
                    val subPlmn = ((readSubMcc(sub) ?: "") + (readSubMnc(sub) ?: "")).takeIf { it.isNotEmpty() }
                    val subName = sub.displayName?.toString()?.trim()
                    (!propPlmn.isNullOrEmpty() && subPlmn == propPlmn) ||
                        (!propAlpha.isNullOrEmpty() && !subName.isNullOrEmpty() && subName.equals(propAlpha, ignoreCase = true))
                }
                if (candidate != null) {
                    matchedSubBySlot[slot] = candidate
                    assignedSubIds.add(candidate.subscriptionId)
                } else {
                    unmatchedPresentSlots.add(slot)
                }
            }

            val remainingPhysicalSubs = availableSubs.filter { sub ->
                sub.subscriptionId !in assignedSubIds && sub.simSlotIndex < 0 && !isSubEmbedded(sub)
            }
            if (unmatchedPresentSlots.size == 1 && remainingPhysicalSubs.size == 1) {
                val slot = unmatchedPresentSlots.single()
                val sub = remainingPhysicalSubs.single()
                matchedSubBySlot[slot] = sub
                assignedSubIds.add(sub.subscriptionId)
            }

            val slotsJson = JSONArray()
            for (slot in 0 until modemCount) {
                val sub = matchedSubBySlot[slot]
                val uicc = uiccBySlot[slot]
                val tmState = runCatching { tm.getSimState(slot) }.getOrDefault(TelephonyManager.SIM_STATE_UNKNOWN)
                val propState = splitSlotProperty(propSimStateRaw, slot)
                val propAlpha = splitSlotProperty(propSimAlphaRaw, slot)
                val propNumeric = splitSlotProperty(propSimNumericRaw, slot)
                val propCountry = splitSlotProperty(propSimCountryRaw, slot)?.uppercase()
                val propNetAlpha = splitSlotProperty(propNetAlphaRaw, slot)
                val propNetRoaming = splitSlotProperty(propNetRoamingRaw, slot)

                val present = (sub != null) || (uicc?.cardPresent == true) || isCardPhysicallyPresent(tmState, propState)
                val subId = sub?.subscriptionId
                val subActiveInSlot = sub != null && activeSubs.any { it.subscriptionId == sub.subscriptionId && it.simSlotIndex == slot }
                val uiccAppsEnabled = if (sub != null) {
                    readUiccAppsEnabled(sub, fallback = subActiveInSlot)
                } else {
                    tmState == TelephonyManager.SIM_STATE_READY || propState?.uppercase() == "LOADED"
                }

                val propPlmnPair = parsePlmn(propNumeric)
                val mcc = readSubMcc(sub) ?: propPlmnPair?.first
                val mnc = readSubMnc(sub) ?: propPlmnPair?.second
                val countryIso = (sub?.countryIso?.trim()?.takeIf { it.isNotEmpty() }?.uppercase()) ?: propCountry
                val iccid = stripTrailingBcdPadding(sub?.iccId) ?: uicc?.iccid

                val subTm = if (subId != null && subId >= 0) {
                    runCatching { tm.createForSubscriptionId(subId) }.getOrNull()
                } else {
                    null
                }
                val imsi = stripTrailingBcdPadding(
                    runCatching { subTm?.subscriberId }.getOrNull()
                        ?: readImsiFromSubInfoService(subId),
                )
                val phoneNumber = resolvePhoneNumber(sm, sub, subTm)
                val serviceStateObj = if (uiccAppsEnabled) {
                    runCatching { subTm?.serviceState }.getOrNull()
                } else {
                    null
                }
                val signalObj = if (uiccAppsEnabled) {
                    runCatching { subTm?.signalStrength }.getOrNull()
                } else {
                    null
                }
                val (signalDbm, signalLevel) = extractSignal(signalObj)
                val serviceStateCode = when {
                    !uiccAppsEnabled -> ServiceState.STATE_POWER_OFF
                    serviceStateObj != null -> serviceStateObj.state
                    else -> null
                }
                val roaming = when {
                    !uiccAppsEnabled -> false
                    serviceStateObj?.roaming == true -> true
                    runCatching { subTm?.isNetworkRoaming == true }.getOrDefault(false) -> true
                    propNetRoaming.equals("true", ignoreCase = true) -> true
                    else -> false
                }
                val netTypeInt = if (uiccAppsEnabled && subTm != null) {
                    runCatching {
                        val dataType = subTm.dataNetworkType
                        if (dataType != TelephonyManager.NETWORK_TYPE_UNKNOWN) dataType else subTm.voiceNetworkType
                    }.getOrDefault(TelephonyManager.NETWORK_TYPE_UNKNOWN)
                } else {
                    TelephonyManager.NETWORK_TYPE_UNKNOWN
                }
                val dataEnabled = if (subTm != null) {
                    runCatching { subTm.isDataEnabled }.getOrNull()
                } else {
                    null
                }
                val dataRoamingEnabled = if (subTm != null) {
                    runCatching { subTm.isDataRoamingEnabled }.getOrNull()
                } else if (sub != null) {
                    sub.dataRoaming == SubscriptionManager.DATA_ROAMING_ENABLE
                } else {
                    null
                }

                val displayName = sub?.displayName?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: propAlpha
                val simOperatorName = propAlpha ?: displayName
                val registeredOperator = if (uiccAppsEnabled) {
                    serviceStateObj?.operatorAlphaLong?.trim()?.takeIf { it.isNotEmpty() }
                        ?: propNetAlpha
                        ?: sub?.carrierName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
                } else {
                    null
                }

                val item = JSONObject()
                    .put("slotIndex", slot)
                    .put("cardPresent", present)
                    .put("enabled", present && uiccAppsEnabled)
                    .put("simState", propState ?: simStateLabel(tmState))
                    .put("isEmbedded", isSubEmbedded(sub))
                    .put("isEuicc", uicc?.isEuicc == true || isSubEmbedded(sub))
                    .put("privilegeSource", privilegeSource)
                if (subId != null) item.put("subscriptionId", subId)
                val cid = uicc?.cardId ?: readSubCardId(sub)
                if (cid != null && cid >= 0) item.put("cardId", cid)
                if (!displayName.isNullOrEmpty()) item.put("displayName", displayName)
                if (!simOperatorName.isNullOrEmpty()) item.put("simOperatorName", simOperatorName)
                if (!registeredOperator.isNullOrEmpty()) item.put("networkOperatorName", registeredOperator)
                if (!mcc.isNullOrEmpty()) item.put("mcc", mcc)
                if (!mnc.isNullOrEmpty()) item.put("mnc", mnc)
                if (!countryIso.isNullOrEmpty()) item.put("countryIso", countryIso)
                if (!iccid.isNullOrEmpty()) item.put("iccid", iccid)
                if (!imsi.isNullOrEmpty()) item.put("imsi", imsi)
                if (!phoneNumber.isNullOrEmpty()) item.put("phoneNumber", phoneNumber)
                if (serviceStateCode != null) item.put("serviceState", serviceStateCode)
                item.put("roaming", roaming)
                if (signalDbm != null) item.put("signalDbm", signalDbm)
                if (signalLevel != null) item.put("signalLevel", signalLevel)
                networkTypeLabel(netTypeInt)?.let { item.put("networkType", it) }
                if (dataEnabled != null) item.put("dataEnabled", dataEnabled)
                if (dataRoamingEnabled != null) item.put("dataRoamingEnabled", dataRoamingEnabled)
                slotsJson.put(item)
            }

            JSONObject()
                .put("ok", true)
                .put("privilegeSource", privilegeSource)
                .put("slots", slotsJson)
                .toString()
        } catch (e: Throwable) {
            val root = e.cause ?: e
            Log.w(TAG, "inspectSlotsJson failed", root)
            JSONObject()
                .put("ok", false)
                .put("errorCode", root.javaClass.simpleName)
                .put("errorMessage", root.message ?: "Failed to inspect physical slots")
                .toString()
        }
    }

    @SuppressLint("MissingPermission")
    fun setSlotEnabledJson(
        context: Context,
        slotIndex: Int,
        subscriptionId: Int,
        enabled: Boolean,
        lockRoamingData: Boolean,
    ): String {
        return try {
            val sm = context.getSystemService(SubscriptionManager::class.java)
                ?: (context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager)
                ?: return JSONObject()
                    .put("ok", false)
                    .put("errorCode", "SUBSCRIPTION_UNAVAILABLE")
                    .put("errorMessage", "SubscriptionManager unavailable")
                    .toString()

            val targetSubId = if (subscriptionId > 0) {
                subscriptionId
            } else {
                resolveSubIdForSlot(context, slotIndex)
            }
            if (targetSubId == null || targetSubId <= 0) {
                return JSONObject()
                    .put("ok", false)
                    .put("errorCode", "SUBSCRIPTION_NOT_FOUND")
                    .put("errorMessage", "No SIM subscription found in SIM ${slotIndex + 1}")
                    .toString()
            }

            var roamingLocked = false
            if (enabled && lockRoamingData) {
                roamingLocked = setRoamingDataDisabledInternal(context, sm, targetSubId, disableRoaming = true)
            }

            invokeSetUiccApplicationsEnabled(sm, targetSubId, enabled)

            if (enabled && lockRoamingData && !roamingLocked) {
                roamingLocked = setRoamingDataDisabledInternal(context, sm, targetSubId, disableRoaming = true)
            }

            JSONObject()
                .put("ok", true)
                .put("slotIndex", slotIndex)
                .put("subscriptionId", targetSubId)
                .put("enabled", enabled)
                .put("roamingDataLocked", roamingLocked)
                .toString()
        } catch (e: Throwable) {
            val root = e.cause ?: e
            Log.w(TAG, "setSlotEnabledJson(slot=$slotIndex, sub=$subscriptionId, enabled=$enabled) failed", root)
            JSONObject()
                .put("ok", false)
                .put("errorCode", root.javaClass.simpleName)
                .put("errorMessage", root.message ?: "Failed to toggle SIM slot")
                .toString()
        }
    }

    fun setRoamingDataProtectionJson(
        context: Context,
        subscriptionId: Int,
        disableDataRoaming: Boolean,
    ): String {
        return try {
            val sm = context.getSystemService(SubscriptionManager::class.java)
                ?: (context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager)
                ?: return JSONObject()
                    .put("ok", false)
                    .put("errorCode", "SUBSCRIPTION_UNAVAILABLE")
                    .put("errorMessage", "SubscriptionManager unavailable")
                    .toString()
            val applied = setRoamingDataDisabledInternal(context, sm, subscriptionId, disableDataRoaming)
            JSONObject()
                .put("ok", applied)
                .put("subscriptionId", subscriptionId)
                .put("dataRoamingDisabled", disableDataRoaming)
                .toString()
        } catch (e: Throwable) {
            val root = e.cause ?: e
            JSONObject()
                .put("ok", false)
                .put("errorCode", root.javaClass.simpleName)
                .put("errorMessage", root.message ?: "Failed to update roaming protection")
                .toString()
        }
    }

    @SuppressLint("MissingPermission")
    private fun resolveSubIdForSlot(context: Context, slotIndex: Int): Int? {
        val parsed = JSONObject(inspectSlotsJson(context, "lookup"))
        if (!parsed.optBoolean("ok", false)) return null
        val arr = parsed.optJSONArray("slots") ?: return null
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            if (obj.optInt("slotIndex", -1) == slotIndex && obj.has("subscriptionId")) {
                return obj.optInt("subscriptionId", -1).takeIf { it > 0 }
            }
        }
        return null
    }

    private fun invokeSetUiccApplicationsEnabled(
        sm: SubscriptionManager,
        subId: Int,
        enabled: Boolean,
    ) {
        // 1. Try SubscriptionManager.setUiccApplicationsEnabled (detect parameter order dynamically).
        for (m in sm.javaClass.methods) {
            if (m.name != "setUiccApplicationsEnabled" || m.parameterTypes.size != 2) continue
            val p0 = m.parameterTypes[0]
            val p1 = m.parameterTypes[1]
            if ((p0 == Int::class.javaPrimitiveType || p0 == Int::class.java) &&
                (p1 == Boolean::class.javaPrimitiveType || p1 == Boolean::class.java)
            ) {
                m.invoke(sm, subId, enabled)
                return
            }
            if ((p0 == Boolean::class.javaPrimitiveType || p0 == Boolean::class.java) &&
                (p1 == Int::class.javaPrimitiveType || p1 == Int::class.java)
            ) {
                m.invoke(sm, enabled, subId)
                return
            }
        }

        // 2. Fallback: direct ISub Binder interface via ServiceManager.getService("isub").
        val serviceManager = Class.forName("android.os.ServiceManager")
        val binder = serviceManager.getMethod("getService", String::class.java)
            .invoke(null, "isub") ?: throw IllegalStateException("isub service unavailable")
        val stubClass = Class.forName("com.android.internal.telephony.ISub\$Stub")
        val isub = stubClass.getMethod("asInterface", android.os.IBinder::class.java)
            .invoke(null, binder) ?: throw IllegalStateException("ISub proxy unavailable")
        for (m in isub.javaClass.methods) {
            if (m.name != "setUiccApplicationsEnabled" || m.parameterTypes.size != 2) continue
            val p0 = m.parameterTypes[0]
            val p1 = m.parameterTypes[1]
            if ((p0 == Boolean::class.javaPrimitiveType || p0 == Boolean::class.java) &&
                (p1 == Int::class.javaPrimitiveType || p1 == Int::class.java)
            ) {
                m.invoke(isub, enabled, subId)
                return
            }
            if ((p0 == Int::class.javaPrimitiveType || p0 == Int::class.java) &&
                (p1 == Boolean::class.javaPrimitiveType || p1 == Boolean::class.java)
            ) {
                m.invoke(isub, subId, enabled)
                return
            }
        }
        throw NoSuchMethodException("setUiccApplicationsEnabled not found on SubscriptionManager/ISub")
    }

    private fun setRoamingDataDisabledInternal(
        context: Context,
        sm: SubscriptionManager,
        subId: Int,
        disableRoaming: Boolean,
    ): Boolean {
        var changed = false
        val roamingFlag = if (disableRoaming) {
            SubscriptionManager.DATA_ROAMING_DISABLE
        } else {
            SubscriptionManager.DATA_ROAMING_ENABLE
        }
        // Disable data roaming on target subId via SubscriptionManager / ISub.
        runCatching {
            val m = sm.javaClass.methods.firstOrNull {
                it.name == "setDataRoaming" && it.parameterTypes.size == 2
            }
            if (m != null) {
                m.invoke(sm, roamingFlag, subId)
                changed = true
            } else {
                val serviceManager = Class.forName("android.os.ServiceManager")
                val binder = serviceManager.getMethod("getService", String::class.java)
                    .invoke(null, "isub")
                if (binder != null) {
                    val stub = Class.forName("com.android.internal.telephony.ISub\$Stub")
                        .getMethod("asInterface", android.os.IBinder::class.java)
                        .invoke(null, binder)
                    val im = stub?.javaClass?.methods?.firstOrNull {
                        it.name == "setDataRoaming" && it.parameterTypes.size == 2
                    }
                    if (im != null) {
                        im.invoke(stub, roamingFlag, subId)
                        changed = true
                    }
                }
            }
        }

        // If targetSubId happens to be the active default data sub and we are locking roaming down,
        // also disable mobile data on that subId to prevent domestic/roaming background bursts.
        if (disableRoaming && SubscriptionManager.getDefaultDataSubscriptionId() == subId) {
            runCatching {
                val tm = context.getSystemService(TelephonyManager::class.java)
                    ?.createForSubscriptionId(subId)
                val dm = tm?.javaClass?.methods?.firstOrNull {
                    (it.name == "setDataEnabled" || it.name == "setUserDataEnabled") &&
                        it.parameterTypes.size == 1 &&
                        (it.parameterTypes[0] == Boolean::class.javaPrimitiveType ||
                            it.parameterTypes[0] == Boolean::class.java)
                }
                if (dm != null) {
                    dm.invoke(tm, false)
                    changed = true
                }
            }
        }
        return changed
    }

    private fun resolveModemCount(tm: TelephonyManager): Int {
        val count = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                tm.activeModemCount
            } else {
                @Suppress("DEPRECATION")
                tm.phoneCount
            }
        }.getOrDefault(2)
        return count.coerceIn(1, 4)
    }

    @Suppress("UNCHECKED_CAST")
    private fun readAvailableSubscriptions(
        sm: SubscriptionManager,
        fallbackActive: List<SubscriptionInfo>,
    ): List<SubscriptionInfo> {
        // 1. Direct SubscriptionManager.getAvailableSubscriptionInfoList()
        runCatching {
            val m = sm.javaClass.methods.firstOrNull {
                it.name == "getAvailableSubscriptionInfoList" && it.parameterTypes.isEmpty()
            }
            val list = m?.invoke(sm) as? List<SubscriptionInfo>
            if (!list.isNullOrEmpty()) return list
        }
        // 2. Direct ISub.getAvailableSubscriptionInfoList("com.android.shell", null)
        runCatching {
            val serviceManager = Class.forName("android.os.ServiceManager")
            val binder = serviceManager.getMethod("getService", String::class.java)
                .invoke(null, "isub")
            if (binder != null) {
                val stub = Class.forName("com.android.internal.telephony.ISub\$Stub")
                    .getMethod("asInterface", android.os.IBinder::class.java)
                    .invoke(null, binder)
                if (stub != null) {
                    for (m in stub.javaClass.methods) {
                        if (m.name != "getAvailableSubscriptionInfoList") continue
                        val list = when (m.parameterTypes.size) {
                            3 -> m.invoke(stub, SHELL_PACKAGE, null, 0) as? List<SubscriptionInfo>
                            2 -> m.invoke(stub, SHELL_PACKAGE, null) as? List<SubscriptionInfo>
                            1 -> m.invoke(stub, SHELL_PACKAGE) as? List<SubscriptionInfo>
                            else -> null
                        }
                        if (!list.isNullOrEmpty()) return list
                    }
                }
            }
        }
        return fallbackActive
    }

    private fun readUiccCardsBySlot(tm: TelephonyManager): Map<Int, UiccSlotMeta> {
        val result = HashMap<Int, UiccSlotMeta>()
        runCatching {
            val m = tm.javaClass.methods.firstOrNull {
                it.name == "getUiccCardsInfo" && it.parameterTypes.isEmpty()
            } ?: return@runCatching
            val cards = m.invoke(tm) as? List<*> ?: return@runCatching
            for (card in cards) {
                if (card == null) continue
                val cls = card.javaClass
                val physSlot = runCatching {
                    (cls.getMethod("getPhysicalSlotIndex").invoke(card) as? Number)?.toInt()
                }.getOrNull() ?: runCatching {
                    @Suppress("DEPRECATION")
                    (cls.getMethod("getSlotIndex").invoke(card) as? Number)?.toInt()
                }.getOrNull() ?: continue
                if (physSlot < 0) continue
                val cardId = runCatching {
                    (cls.getMethod("getCardId").invoke(card) as? Number)?.toInt()
                }.getOrNull()
                val isEuicc = runCatching {
                    cls.getMethod("isEuicc").invoke(card) as? Boolean
                }.getOrNull() ?: false
                // Android 13+ (API 33+) moved getIccId() onto UiccCardInfo.getPorts() -> UiccPortInfo.
                val portIccid = runCatching {
                    val ports = cls.getMethod("getPorts").invoke(card) as? Collection<*>
                    ports?.firstNotNullOfOrNull { port ->
                        if (port == null) {
                            null
                        } else {
                            stripTrailingBcdPadding(
                                port.javaClass.getMethod("getIccId").invoke(port) as? String,
                            )
                        }
                    }
                }.getOrNull()
                val iccid = portIccid ?: stripTrailingBcdPadding(
                    runCatching { cls.getMethod("getIccId").invoke(card) as? String }.getOrNull(),
                )
                result[physSlot] = UiccSlotMeta(
                    physicalSlotIndex = physSlot,
                    cardId = cardId,
                    iccid = iccid,
                    isEuicc = isEuicc,
                    cardPresent = !iccid.isNullOrEmpty() || (cardId != null && cardId >= 0),
                )
            }
        }
        return result
    }

    private fun readSubCardId(sub: SubscriptionInfo?): Int? {
        if (sub == null) return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching { sub.cardId }.getOrNull()
        } else {
            null
        }
    }

    private fun isSubEmbedded(sub: SubscriptionInfo?): Boolean {
        if (sub == null) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            runCatching { sub.isEmbedded }.getOrDefault(false)
        } else {
            false
        }
    }

    private fun readSubMcc(sub: SubscriptionInfo?): String? {
        if (sub == null) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val s = sub.mccString?.trim()?.takeIf { it.isNotEmpty() }
            if (s != null) return s
        }
        @Suppress("DEPRECATION")
        val n = sub.mcc
        return if (n > 0) n.toString().padStart(3, '0') else null
    }

    private fun readSubMnc(sub: SubscriptionInfo?): String? {
        if (sub == null) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val s = sub.mncString?.trim()?.takeIf { it.isNotEmpty() }
            if (s != null) return s
        }
        @Suppress("DEPRECATION")
        val n = sub.mnc
        return if (n >= 0 && sub.mcc > 0) n.toString().padStart(2, '0') else null
    }

    private fun readUiccAppsEnabled(sub: SubscriptionInfo, fallback: Boolean): Boolean {
        return runCatching {
            sub.javaClass.getMethod("areUiccApplicationsEnabled").invoke(sub) as? Boolean
        }.getOrNull() ?: fallback
    }

    @SuppressLint("MissingPermission")
    private fun resolvePhoneNumber(
        sm: SubscriptionManager,
        sub: SubscriptionInfo?,
        subTm: TelephonyManager?,
    ): String? {
        val subId = sub?.subscriptionId
        if (sub != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val num = runCatching { sm.getPhoneNumber(sub.subscriptionId) }.getOrNull()
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
            if (num != null) return num
        }
        @Suppress("DEPRECATION")
        val subNum = sub?.number?.trim()?.takeIf { it.isNotEmpty() }
        if (subNum != null) return subNum
        if (subId != null && subId > 0) {
            val fromSubInfo = readLine1NumberFromSubInfoService(subId)
            if (!fromSubInfo.isNullOrEmpty()) return fromSubInfo
        }
        @Suppress("DEPRECATION")
        return runCatching { subTm?.line1Number?.trim()?.takeIf { it.isNotEmpty() } }.getOrNull()
    }

    private fun readLine1NumberFromSubInfoService(subId: Int): String? {
        return runCatching {
            val serviceManager = Class.forName("android.os.ServiceManager")
            val binder = serviceManager.getMethod("getService", String::class.java)
                .invoke(null, "iphonesubinfo") ?: return null
            val stub = Class.forName("com.android.internal.telephony.IPhoneSubInfo\$Stub")
                .getMethod("asInterface", android.os.IBinder::class.java)
                .invoke(null, binder) ?: return null
            for (m in stub.javaClass.methods) {
                if (m.name != "getLine1NumberForSubscriber") continue
                val res = when (m.parameterTypes.size) {
                    3 -> m.invoke(stub, subId, SHELL_PACKAGE, null) as? String
                    2 -> m.invoke(stub, subId, SHELL_PACKAGE) as? String
                    1 -> m.invoke(stub, subId) as? String
                    else -> null
                }
                if (!res.isNullOrBlank()) return res.trim()
            }
            null
        }.getOrNull()
    }

    private fun readImsiFromSubInfoService(subId: Int?): String? {
        if (subId == null || subId <= 0) return null
        return runCatching {
            val serviceManager = Class.forName("android.os.ServiceManager")
            val binder = serviceManager.getMethod("getService", String::class.java)
                .invoke(null, "iphonesubinfo") ?: return null
            val stub = Class.forName("com.android.internal.telephony.IPhoneSubInfo\$Stub")
                .getMethod("asInterface", android.os.IBinder::class.java)
                .invoke(null, binder) ?: return null
            for (m in stub.javaClass.methods) {
                if (m.name != "getSubscriberIdForSubscriber") continue
                val res = when (m.parameterTypes.size) {
                    3 -> m.invoke(stub, subId, SHELL_PACKAGE, null) as? String
                    2 -> m.invoke(stub, subId, SHELL_PACKAGE) as? String
                    1 -> m.invoke(stub, subId) as? String
                    else -> null
                }
                if (!res.isNullOrBlank()) return res.trim()
            }
            null
        }.getOrNull()
    }

    private fun extractSignal(signal: SignalStrength?): Pair<Int?, Int?> {
        if (signal == null) return null to null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val valid = signal.cellSignalStrengths.firstOrNull {
                it.dbm != CellSignalStrength.SIGNAL_STRENGTH_NONE_OR_UNKNOWN &&
                    it.dbm in -150..-30
            }
            if (valid != null) {
                return valid.dbm to valid.level.coerceIn(0, 4)
            }
        }
        return null to runCatching { signal.level.coerceIn(0, 4) }.getOrNull()
    }
}

/**
 * Shizuku `UserService` entry point instantiated reflectively inside `app_process`
 * under UID 2000 (`com.android.shell`). Must retain its public no-arg constructor.
 */
class SimSlotShizukuService : ISimSlotShizukuService.Stub() {
    @Volatile
    private var cachedContext: Context? = null

    private fun context(): Context {
        cachedContext?.let { return it }
        return synchronized(this) {
            cachedContext ?: PrivilegedSimSlotHelper.buildShellContext().also {
                cachedContext = it
            }
        }
    }

    private fun enforceAuthorizedCaller() {
        val callingUid = Binder.getCallingUid()
        if (callingUid == Process.myUid() || callingUid == 0 || callingUid == 2000) {
            return
        }
        val pkgs = runCatching { context().packageManager.getPackagesForUid(callingUid) }
            .getOrNull()
        if (pkgs == null || !pkgs.contains(BuildConfig.APPLICATION_ID)) {
            throw SecurityException("Unauthorized caller UID $callingUid")
        }
    }

    override fun destroy() {
        enforceAuthorizedCaller()
        exitProcess(0)
    }

    override fun inspectSlotsJson(): String {
        enforceAuthorizedCaller()
        return PrivilegedSimSlotHelper.inspectSlotsJson(context(), "shizuku")
    }

    override fun setSlotEnabledJson(
        slotIndex: Int,
        subscriptionId: Int,
        enabled: Boolean,
        lockRoamingData: Boolean,
    ): String {
        enforceAuthorizedCaller()
        return PrivilegedSimSlotHelper.setSlotEnabledJson(
            context = context(),
            slotIndex = slotIndex,
            subscriptionId = subscriptionId,
            enabled = enabled,
            lockRoamingData = lockRoamingData,
        )
    }

    override fun setRoamingDataProtectionJson(
        subscriptionId: Int,
        disableDataRoaming: Boolean,
    ): String {
        enforceAuthorizedCaller()
        return PrivilegedSimSlotHelper.setRoamingDataProtectionJson(
            context = context(),
            subscriptionId = subscriptionId,
            disableDataRoaming = disableDataRoaming,
        )
    }
}
