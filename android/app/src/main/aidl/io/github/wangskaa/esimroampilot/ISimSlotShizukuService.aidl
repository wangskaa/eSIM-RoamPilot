package io.github.wangskaa.esimroampilot;

/**
 * Privileged (`shell` UID 2000) helper started by Shizuku to inspect and
 * toggle built-in physical SIM slots (`SIM 1` / `SIM 2`) without root.
 *
 * All answers are JSON objects carrying `ok` so the wire format never depends
 * on hidden framework Parcelables crossing Binder boundaries.
 */
interface ISimSlotShizukuService {
    void destroy() = 16777114;

    String inspectSlotsJson() = 1;

    String setSlotEnabledJson(
        int slotIndex,
        int subscriptionId,
        boolean enabled,
        boolean lockRoamingData
    ) = 2;

    String setRoamingDataProtectionJson(
        int subscriptionId,
        boolean disableDataRoaming
    ) = 3;
}
