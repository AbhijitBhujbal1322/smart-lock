package com.example.xrda3_smart_life_app

import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel

import com.thingclips.smart.optimus.sdk.ThingOptimusSdk
import com.thingclips.smart.optimus.lock.api.IThingLockManager
import com.thingclips.smart.optimus.lock.api.IThingBleLockV2
import com.thingclips.smart.home.sdk.callback.IThingResultCallback
import com.thingclips.smart.sdk.api.IResultCallback
import com.thingclips.smart.sdk.optimus.lock.bean.DynamicPasswordBean
import com.thingclips.smart.optimus.lock.api.bean.OfflineTempPassword
import com.thingclips.smart.optimus.lock.api.enums.OfflineTempPasswordType
import com.thingclips.smart.optimus.lock.api.bean.Record
import com.thingclips.smart.sdk.optimus.lock.bean.ble.TempPasswordBeanV3
import com.thingclips.smart.sdk.optimus.lock.bean.ble.PasswordRequest
import com.thingclips.smart.sdk.optimus.lock.bean.ble.SyncBatchBean

// Camera P2P / IPC imports
import com.thingclips.smart.camera.middleware.p2p.IThingSmartCameraP2P
import com.thingclips.smart.camera.camerasdk.thingplayer.callback.OperationDelegateCallBack
import com.thingclips.smart.camera.ipccamerasdk.p2p.ICameraP2P
import com.thingclips.smart.android.camera.sdk.ThingIPCSdk
import com.thingclips.smart.home.sdk.ThingHomeSdk
import com.thingclips.smart.sdk.bean.DeviceBean
import com.thingclips.smart.optimus.lock.api.callback.ConnectV2Listener
import com.thingclips.smart.sdk.api.IDevListener
import com.thingclips.smart.home.sdk.bean.HomeBean
import com.thingclips.smart.home.sdk.callback.IThingHomeResultCallback
import com.thingclips.smart.home.sdk.callback.IThingGetHomeListCallback
import android.os.Handler
import android.os.Looper
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {

    companion object {
        // DoorbellCallActivity sarkhya native screens la lock command sathi
        @JvmStatic var current: MainActivity? = null
    }
    private val LOCK_CHANNEL = "xrda3_smart_lock/lock_extras"
    private val CAMERA_CHANNEL = "xrda3_camera/talk"
    private val DOORBELL_EVENT_CHANNEL = "xrda3_camera/doorbell_events"
    private val REMOTE_UNLOCK_EVENT_CHANNEL = "xrda3_smart_lock/remote_unlock_events"
    private val DP_EVENT_CHANNEL = "xrda3_smart_lock/dp_events"
    private var dpEventSink: EventChannel.EventSink? = null

    // Lock DP events sathi kayamcha listener (devId -> device instance)
    private val watchedDevices =
        mutableMapOf<String, com.thingclips.smart.sdk.api.IThingDevice>()

    // Video lock manager ekdach banavto (pratyek veli navin banavla tar to device che
    // DP listener ghento ani events bandh hotat). devId -> remoteLock sender
    private val videoLockSenders =
        HashMap<String, (Boolean, IResultCallback) -> Unit>()

    // performLock DP confirm sathi: devId -> DP report aala ki call hoto
    private val dpWaiters =
        java.util.concurrent.ConcurrentHashMap<String, (String) -> Unit>()
    private val TAG = "MainActivity"

    private val deviceMap =
        mutableMapOf<String, com.thingclips.smart.sdk.api.IThingDevice>()

    // Camera P2P instances keyed by deviceId
    private val cameraP2PMap =
        mutableMapOf<String, IThingSmartCameraP2P<Any>>()

    private var doorbellEventSink: EventChannel.EventSink? = null
    private var remoteUnlockEventSink: EventChannel.EventSink? = null

    // WiFi lock listeners keyed by deviceId
    private val wifiLockListeners =
        mutableMapOf<String, com.thingclips.smart.optimus.lock.api.IThingWifiLock>()
    private fun getBleLock(devId: String): IThingBleLockV2 {
        ThingOptimusSdk.init(this)
        val lockManager = ThingOptimusSdk.getManager(IThingLockManager::class.java)
        return lockManager.getBleLockV2(devId)
    }

    private fun getWifiLock(devId: String): com.thingclips.smart.optimus.lock.api.IThingWifiLock {
        wifiLockListeners[devId]?.let { return it }
        ThingOptimusSdk.init(this)
        val lockManager = ThingOptimusSdk.getManager(IThingLockManager::class.java)
        val wifiLock = lockManager.getWifiLock(devId)
        wifiLockListeners[devId] = wifiLock
        return wifiLock
    }

    @Suppress("UNCHECKED_CAST")
    private fun getCameraP2P(devId: String): IThingSmartCameraP2P<Any>? {
        cameraP2PMap[devId]?.let { return it }
        try {
            val ipcCore = ThingIPCSdk.getCameraInstance()
            if (ipcCore != null) {
                val p2p = ipcCore.createCameraP2P(devId) as? IThingSmartCameraP2P<Any>
                if (p2p != null) {
                    cameraP2PMap[devId] = p2p
                }
                return p2p
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to create camera P2P: ${e.message}")
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        current = this

        // ════════════════════════════════════════════════
        // LOCK EXTRAS CHANNEL (existing)
        // ════════════════════════════════════════════════
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCK_CHANNEL)
            .setMethodCallHandler { call, result ->
                val devId: String? = call.argument("devId")

                when (call.method) {

                    // ── Dynamic Password (OTP) via BLE ──
                    "getDynamicPasswordBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            Log.i(TAG, "getDynamicPasswordBLE for $devId")
                            getBleLock(devId).getLockDynamicPassword(
                                object : IThingResultCallback<DynamicPasswordBean> {
                                    override fun onSuccess(bean: DynamicPasswordBean?) {
                                        Log.i(TAG, "BLE dynamic password SUCCESS: ${bean?.dynamicPassword}")
                                        result.success(bean?.dynamicPassword)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "BLE dynamic password FAILED: $code $message")
                                        result.error("BLE_DYNAMIC_PWD_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            Log.e(TAG, "BLE dynamic password exception: ${e.message}")
                            result.error("BLE_DYNAMIC_PWD_ERROR", e.message, null)
                        }
                    }

                    // ── Dynamic Password (OTP) via WiFi ──
                    "getDynamicPasswordWiFi" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            Log.i(TAG, "getDynamicPasswordWiFi for $devId")
                            val wifiLock = getWifiLock(devId)
                            wifiLock.getDynamicPassword(
                                object : IThingResultCallback<String> {
                                    override fun onSuccess(pwd: String?) {
                                        Log.i(TAG, "WiFi dynamic password SUCCESS: $pwd")
                                        result.success(pwd)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "WiFi dynamic password FAILED: $code $message")
                                        result.error("WIFI_DYNAMIC_PWD_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            Log.e(TAG, "WiFi dynamic password exception: ${e.message}")
                            result.error("WIFI_DYNAMIC_PWD_ERROR", e.message, null)
                        }
                    }

                    // ── Offline Temp Password (single-use OTP) ──
                    "createOfflinePasswordBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val name: String = call.argument("name") ?: "Temp Password"
                        val pwdType: String = call.argument("type") ?: "single"
                        val effectiveTime: Long = call.argument("effectiveTime")
                            ?: System.currentTimeMillis()
                        val invalidTime: Long = call.argument("invalidTime")
                            ?: (System.currentTimeMillis() + 5 * 60 * 1000)

                        val type = if (pwdType == "multiple")
                            OfflineTempPasswordType.MULTIPLE else OfflineTempPasswordType.SINGLE

                        try {
                            getBleLock(devId).getOfflinePassword(
                                type, effectiveTime, invalidTime, name,
                                object : IThingResultCallback<OfflineTempPassword> {
                                    override fun onSuccess(pwd: OfflineTempPassword?) {
                                        Log.i(TAG, "Offline password: ${pwd?.pwd}")
                                        result.success(hashMapOf(
                                            "password" to pwd?.pwd,
                                            "pwdId" to pwd?.pwdId,
                                            "pwdName" to pwd?.pwdName,
                                            "gmtStart" to pwd?.gmtStart,
                                            "gmtExpired" to pwd?.gmtExpired,
                                        ))
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "Offline password failed: $code $message")
                                        result.error("BLE_OFFLINE_PWD_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("BLE_OFFLINE_PWD_ERROR", e.message, null)
                        }
                    }

//                     ── Create Online Temp Password ──
                    "createOnlinePasswordBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val name: String = call.argument("name") ?: "Online Temp"
                        val password: String = call.argument("password") ?: ""
                        val effectiveTime: Long = call.argument("effectiveTime")
                            ?: System.currentTimeMillis()
                        val invalidTime: Long = call.argument("invalidTime")
                            ?: (System.currentTimeMillis() + 24 * 60 * 60 * 1000)
                        val availTime: Int = call.argument("availTime") ?: 0

                        try {
                            val request = PasswordRequest()
                            request.name = name
                            request.password = password
                            request.effectiveTime = effectiveTime
                            request.invalidTime = invalidTime
                            request.availTime = availTime

                            getBleLock(devId).getCustomOnlinePassword(
                                request,
                                object : IThingResultCallback<String> {
                                    override fun onSuccess(pwdId: String?) {
                                        Log.i(TAG, "Online password created: $pwdId")
                                        result.success(pwdId)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "Online password failed: $code $message")
                                        result.error("BLE_ONLINE_PWD_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("BLE_ONLINE_PWD_ERROR", e.message, null)
                        }
                    }

                    // ── List Online Passwords ──
                    "getOnlinePasswordListBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            getBleLock(devId).getOnlinePasswordList(
                                0,
                                object : IThingResultCallback<ArrayList<TempPasswordBeanV3>> {
                                    override fun onSuccess(list: ArrayList<TempPasswordBeanV3>?) {
                                        val passwords = list?.map { pwd ->
                                            hashMapOf(
                                                "passwordId" to pwd.passwordId,
                                                "name" to pwd.name,
                                                "effectiveTime" to pwd.effectiveTime,
                                                "invalidTime" to pwd.invalidTime,
                                                "phase" to pwd.phase,
                                                "effective" to pwd.effective,
                                                "sn" to pwd.sn,
                                            )
                                        } ?: emptyList()
                                        result.success(passwords)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "Password list failed: $code $message")
                                        result.error("BLE_PWD_LIST_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("BLE_PWD_LIST_ERROR", e.message, null)
                        }
                    }

                    // ── Unlock Records (History) ──
                    "getUnlockRecordsBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val offset: Int = call.argument("offset") ?: 0
                        val limit: Int = call.argument("limit") ?: 20

                        try {
                            getBleLock(devId).getUnlockRecordList(
                                offset, limit,
                                object : IThingResultCallback<Record> {
                                    override fun onSuccess(record: Record?) {
                                        val records = record?.datas?.map { r ->
                                            hashMapOf(
                                                "id" to r.id,
                                                "userName" to r.userName,
                                                "unlockType" to r.unlockType,
                                                "unlockName" to r.unlockName,
                                                "createTime" to r.createTime,
                                                "dpValue" to r.dpValue,
                                                "userId" to r.userId,
                                                "tags" to r.tags,
                                            )
                                        } ?: emptyList()
                                        result.success(hashMapOf(
                                            "records" to records,
                                            "totalCount" to (record?.totalCount ?: 0),
                                            "hasNext" to (record?.hasNext ?: false),
                                        ))
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "Unlock records failed: $code $message")
                                        result.error("BLE_RECORDS_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("BLE_RECORDS_ERROR", e.message, null)
                        }
                    }

                    // ── Alarm Records ──
                    "getAlarmRecordsBLE" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val offset: Int = call.argument("offset") ?: 0
                        val limit: Int = call.argument("limit") ?: 20

                        try {
                            getBleLock(devId).getAlarmRecordList(
                                offset, limit,
                                object : IThingResultCallback<Record> {
                                    override fun onSuccess(record: Record?) {
                                        val records = record?.datas?.map { r ->
                                            hashMapOf(
                                                "id" to r.id,
                                                "userName" to r.userName,
                                                "unlockType" to r.unlockType,
                                                "unlockName" to r.unlockName,
                                                "createTime" to r.createTime,
                                                "dpValue" to r.dpValue,
                                                "tags" to r.tags,
                                            )
                                        } ?: emptyList()
                                        result.success(hashMapOf(
                                            "records" to records,
                                            "totalCount" to (record?.totalCount ?: 0),
                                            "hasNext" to (record?.hasNext ?: false),
                                        ))
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "Alarm records failed: $code $message")
                                        result.error("BLE_ALARM_RECORDS_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("BLE_ALARM_RECORDS_ERROR", e.message, null)
                        }
                    }

                    // ── Remote Unlock Toggle ──
                    "getRemoteUnlockType" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            getBleLock(devId).fetchRemoteUnlockType(
                                object : IThingResultCallback<Boolean> {
                                    override fun onSuccess(enabled: Boolean?) {
                                        result.success(enabled ?: false)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        result.error("REMOTE_TYPE_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("REMOTE_TYPE_ERROR", e.message, null)
                        }
                    }

                    "setRemoteUnlockType" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val enabled: Boolean = call.argument("enabled") ?: false
                        try {
                            getBleLock(devId).setRemoteUnlockType(
                                enabled,
                                object : IResultCallback {
                                    override fun onSuccess() {
                                        result.success(true)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        result.error("REMOTE_SET_FAILED", message ?: "Unknown error", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("REMOTE_SET_ERROR", e.message, null)
                        }
                    }

                    // ── BLE Connection Status ──
                    "isBLEConnected" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val connected = getBleLock(devId).isBLEConnected
                            result.success(connected)
                        } catch (e: Exception) {
                            result.error("BLE_STATUS_ERROR", e.message, null)
                        }
                    }

                    // ── Robust BLE Unlock with sync + V3 member fallback ──
                    "robustBleUnlock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val bleLock = getBleLock(devId)
                            // Sync batch data first to refresh member info
                            try {
                                bleLock.getSyncBatchData(
                                    object : IThingResultCallback<SyncBatchBean> {
                                        override fun onSuccess(data: SyncBatchBean?) {
                                            Log.i(TAG, "SyncBatchData success, attempting unlock")
                                            attemptBleUnlock(bleLock, result)
                                        }
                                        override fun onError(code: String?, message: String?) {
                                            Log.w(TAG, "SyncBatchData failed ($code), trying unlock anyway")
                                            attemptBleUnlock(bleLock, result)
                                        }
                                    }
                                )
                            } catch (syncErr: Exception) {
                                Log.w(TAG, "SyncBatchData exception, trying unlock: ${syncErr.message}")
                                attemptBleUnlock(bleLock, result)
                            }
                        } catch (e: Exception) {
                            Log.e(TAG, "robustBleUnlock exception: ${e.message}")
                            result.error("BLE_UNLOCK_ERROR", e.message, null)
                        }
                    }

                    // ── Get current member detail for debugging ──
                    "getMemberDetail" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            getBleLock(devId).getCurrentMemberDetail(
                                object : IThingResultCallback<com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUser> {
                                    override fun onSuccess(user: com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUser?) {
                                        result.success(hashMapOf(
                                            "lockUserId" to (user?.lockUserId ?: 0),
                                            "userId" to (user?.userId ?: ""),
                                            "nickName" to (user?.nickName ?: ""),
                                            "userType" to (user?.userType ?: -1),
                                            "phase" to (user?.phase ?: -1),
                                            "permanent" to (user?.permanent ?: false),
                                        ))
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        result.error("MEMBER_DETAIL_FAILED", message ?: "Unknown", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("MEMBER_DETAIL_ERROR", e.message, null)
                        }
                    }

                    // ── Remote Switch Lock (the correct API for WiFi remote unlock) ──
                    "remoteSwitchLock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val open: Boolean = call.argument("open") ?: true
                        try {
                            val bleLock = getBleLock(devId)
                            Log.i(TAG, "remoteSwitchLock: devId=$devId, open=$open")
                            bleLock.remoteSwitchLock(open, object : IResultCallback {
                                override fun onSuccess() {
                                    Log.i(TAG, "remoteSwitchLock SUCCESS: open=$open")
                                    result.success(true)
                                }
                                override fun onError(code: String?, error: String?) {
                                    Log.e(TAG, "remoteSwitchLock FAILED: $code $error")
                                    result.error("REMOTE_SWITCH_FAILED", "$error (code: $code)", code)
                                }
                            })
                        } catch (e: Exception) {
                            Log.e(TAG, "remoteSwitchLock exception: ${e.message}")
                            result.error("REMOTE_SWITCH_ERROR", e.message, null)
                        }
                    }

                    // ── LOCK (Smart Life sarkha) ──
                    // 1) manual_lock DP publish  2) BLE manual lock  3) remoteSwitchLock(false)
                    // Pratyek step la timeout ahe ani Flutter la nakki EKDACH uttar jate.
                    "smartLock", "bleManualLock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            performLock(devId, SingleReply(result))
                        } catch (e: Exception) {
                            Log.e(TAG, "smartLock exception: ${e.message}")
                            result.error("LOCK_ERROR", e.message, null)
                        }
                    }

                    // ── BLE pre-connect (lock screen ughdtach) ──
                    "bleConnect" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val reply = SingleReply(result)
                        try {
                            val bleLock = getBleLock(devId)
                            if (bleLock.isBLEConnected) {
                                reply.success(true)
                                return@setMethodCallHandler
                            }
                            Log.i(TAG, "bleConnect: connecting $devId ...")
                            Handler(Looper.getMainLooper()).postDelayed({
                                if (!reply.isDone) Log.w(TAG, "bleConnect: timeout")
                                reply.success(false)
                            }, 30_000)
                            bleLock.autoConnect(object : ConnectV2Listener {
                                override fun onStatusChanged(connected: Boolean) {
                                    Log.i(TAG, "bleConnect: status connected=$connected")
                                    if (connected) reply.success(true)
                                }
                                override fun onError(code: String?, error: String?) {
                                    Log.e(TAG, "bleConnect: error $code $error")
                                    reply.success(false)
                                }
                            })
                        } catch (e: Exception) {
                            Log.e(TAG, "bleConnect exception: ${e.message}")
                            reply.success(false)
                        }
                    }

                    // ── Tuya cloud (MQTT) connection status ──
                    "mqttStatus" -> {
                        val mqtt = try { ThingHomeSdk.getServerInstance().isServerConnect() } catch (e: Exception) { null }
                        Log.i(TAG, "MQTT (cloud) connected = $mqtt")
                        result.success(mqtt)
                    }

                    // ── Lock cha prakar (video / standard) ──
                    "getLockType" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val info = lockTypeInfo(devId)
                            Log.i(TAG, "LOCK TYPE for $devId: $info")
                            result.success(info)
                        } catch (e: Exception) {
                            result.error("LOCK_TYPE_ERROR", e.message, null)
                        }
                    }

                    // ── Video / camera lock (wf_jtmspro, videolock) remote lock/unlock ──
                    // Smart Life hach API vaparto: IVideoLockManager.remoteLock(isOpen, confirm, cb)
                    "videoRemoteLock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val open: Boolean = call.argument("open") ?: false
                        val reply = SingleReply(result)
                        if (!isVideoLock(devId)) {
                            // Video lock nahi -> lagech sang, 15 sec vaya ghalvu nako
                            reply.error("NOT_VIDEO_LOCK", "This lock is not a video lock")
                            return@setMethodCallHandler
                        }
                        try {
                            ensureWatch(devId)
                            sendVideoRemoteLock(devId, open, reply)
                        } catch (e: Exception) {
                            Log.e(TAG, "videoRemoteLock exception: ${e.message}")
                            reply.error("VIDEO_LOCK_ERROR", e.message)
                        }
                    }

                    // ── SDK cache madhe device (DeviceBean) load kar ──
                    // DeviceBean null asel tar BLE connect, DP events, remote lock kahich chalat nahi.
                    "ensureDeviceLoaded" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val reply = SingleReply(result)
                        val force: Boolean = call.argument("force") ?: false
                        val mqtt = try { ThingHomeSdk.getServerInstance().isServerConnect() } catch (e: Exception) { null }
                        Log.i(TAG, "ensureDeviceLoaded: MQTT (cloud) connected = $mqtt, force=$force")
                        if (!force && ThingHomeSdk.getDataInstance().getDeviceBean(devId) != null) {
                            Log.i(TAG, "ensureDeviceLoaded: DeviceBean already present")
                            reply.success(true)
                            return@setMethodCallHandler
                        }
                        Handler(Looper.getMainLooper()).postDelayed({
                            if (!reply.isDone) Log.w(TAG, "ensureDeviceLoaded: timeout")
                            reply.success(false)
                        }, 15_000)

                        val loadHome: (Long) -> Unit = { hid ->
                            Log.i(TAG, "ensureDeviceLoaded: getHomeDetail($hid)")
                            ThingHomeSdk.newHomeInstance(hid).getHomeDetail(object : IThingHomeResultCallback {
                                override fun onSuccess(bean: HomeBean?) {
                                    val ok = ThingHomeSdk.getDataInstance().getDeviceBean(devId) != null
                                    val mqttNow = try { ThingHomeSdk.getServerInstance().isServerConnect() } catch (e: Exception) { null }
                                    Log.i(TAG, "ensureDeviceLoaded: home=$hid devices=${bean?.deviceList?.size} found=$ok mqtt=$mqttNow")
                                    // Home detail nantar aapla listener parat lav (cloud events sathi)
                                    if (ok) try { reRegisterWatch(devId) } catch (e: Exception) {}
                                    reply.success(ok)
                                }
                                override fun onError(code: String?, msg: String?) {
                                    Log.e(TAG, "ensureDeviceLoaded: getHomeDetail error $code $msg")
                                    reply.success(false)
                                }
                            })
                        }

                        val homeId = call.argument<Number>("homeId")?.toLong()
                        if (homeId != null && homeId > 0) {
                            loadHome(homeId)
                        } else {
                            ThingHomeSdk.getHomeManagerInstance().queryHomeList(object : IThingGetHomeListCallback {
                                override fun onSuccess(homes: MutableList<HomeBean>?) {
                                    val first = homes?.firstOrNull()?.homeId
                                    if (first == null) {
                                        Log.e(TAG, "ensureDeviceLoaded: no home found")
                                        reply.success(false)
                                    } else {
                                        loadHome(first)
                                    }
                                }
                                override fun onError(code: String?, error: String?) {
                                    Log.e(TAG, "ensureDeviceLoaded: queryHomeList error $code $error")
                                    reply.success(false)
                                }
                            })
                        }
                    }

                    // ── Lock che DP events thet aikaycha (manual lock / unlock / alarm) ──
                    "watchDevice" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            ensureWatch(devId)
                            result.success(true)
                        } catch (e: Exception) {
                            Log.e(TAG, "watchDevice error: ${e.message}")
                            result.error("WATCH_ERROR", e.message, null)
                        }
                    }

                    // ── Launch Doorbell Call Activity ──
                    "launchDoorbellCall" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val name: String = call.argument("deviceName") ?: "Doorbell"
                        val mode: String = call.argument("mode") ?: "ring"
                        val isLock: Boolean = call.argument("isLock") ?: false   // <-- NEW
                        try {
                            val intent = android.content.Intent(this@MainActivity, DoorbellCallActivity::class.java)
                            intent.putExtra(DoorbellCallActivity.EXTRA_DEV_ID, devId)
                            intent.putExtra(DoorbellCallActivity.EXTRA_DEV_NAME, name)
                            intent.putExtra(DoorbellCallActivity.EXTRA_MODE, mode)
                            intent.putExtra(DoorbellCallActivity.EXTRA_IS_LOCK, isLock)   // <-- NEW
                            intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }

                    // ── Get real device category directly from Tuya SDK ──
                    "getDeviceCategory" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            var deviceBean = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
                            if (deviceBean == null) {
                                // Force-register device in local cache
                                ThingHomeSdk.newDeviceInstance(devId)
                                deviceBean = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
                            }
                            val category = deviceBean?.category ?: ""
                            Log.i(TAG, "Device category for $devId: $category")
                            result.success(category)
                        } catch (e: Exception) {
                            result.error("CATEGORY_ERROR", e.message, null)
                        }
                    }


                    // ── Get device schema (which DPs are rw/ro/wr) ──
                    "getDeviceSchema" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val deviceBean = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
                            val schemaMap = deviceBean?.getSchemaMap() ?: emptyMap()
                            val schemaList = schemaMap.map { (dpId, schema) ->
                                hashMapOf(
                                    "dpId" to dpId,
                                    "code" to schema.code,
                                    "name" to schema.name,
                                    "mode" to schema.mode, // rw, ro, wr
                                    "type" to schema.type,
                                    "schemaType" to schema.schemaType,
                                    "property" to schema.property,
                                )
                            }
                            Log.i(TAG, "Device schema: $schemaList")
                            result.success(schemaList)
                        } catch (e: Exception) {
                            result.error("SCHEMA_ERROR", e.message, null)
                        }
                    }

                    // ── Publish DP via WiFi Lock (uses LAN connection) ──
                    "publishDpViaWifiLock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val dpId: String = call.argument("dpId") ?: ""
                        val dpValue: Any? = call.argument("dpValue")
                        if (dpId.isEmpty() || dpValue == null) {
                            result.error("INVALID_ARG", "dpId and dpValue required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val valueStr = when (dpValue) {
                                is Boolean -> dpValue.toString()
                                is Number -> dpValue.toString()
                                is String -> "\"$dpValue\""
                                else -> dpValue.toString()
                            }
                            val dpsJson = "{\"$dpId\":$valueStr}"
                            Log.i(TAG, "publishDpViaWifiLock: devId=$devId, dps=$dpsJson")

                            // Use WiFi lock instance which has active LAN connection
                            val wifiLock = getWifiLock(devId)
                            wifiLock.publishDps(dpsJson, object : IResultCallback {
                                override fun onSuccess() {
                                    Log.i(TAG, "publishDpViaWifiLock SUCCESS: $dpsJson")
                                    result.success(true)
                                }
                                override fun onError(code: String?, error: String?) {
                                    Log.e(TAG, "publishDpViaWifiLock FAILED: $code $error for $dpsJson")
                                    result.error("WIFI_PUBLISH_FAILED", "$error (code: $code)", code)
                                }
                            })
                        } catch (e: Exception) {
                            result.error("WIFI_PUBLISH_ERROR", e.message, null)
                        }
                    }

                    // ── Publish DP command directly with proper JSON ──
                    "publishDp" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val dpId: String = call.argument("dpId") ?: ""
                        val dpValue: Any? = call.argument("dpValue")

                        if (dpId.isEmpty() || dpValue == null) {
                            result.error("INVALID_ARG", "dpId and dpValue required", null)
                            return@setMethodCallHandler
                        }

                        try {
                            // Build proper JSON string based on value type
                            val valueStr = when (dpValue) {
                                is Boolean -> dpValue.toString()
                                is Number -> dpValue.toString()
                                is String -> "\"$dpValue\""
                                else -> dpValue.toString()
                            }
                            val dpsJson = "{\"$dpId\":$valueStr}"
                            Log.i(TAG, "publishDp: devId=$devId, dps=$dpsJson")

                            val device = ThingHomeSdk.newDeviceInstance(devId)
                            device.publishDps(dpsJson, object : IResultCallback {
                                override fun onSuccess() {
                                    Log.i(TAG, "publishDp success: $dpsJson")
                                    result.success(true)
                                }
                                override fun onError(code: String?, error: String?) {
                                    Log.e(TAG, "publishDp failed: $code $error for $dpsJson")
                                    result.error("PUBLISH_DP_FAILED", "$error (code: $code) — DP $dpId may be read-only", code)
                                }
                            })
                        } catch (e: Exception) {
                            result.error("PUBLISH_DP_ERROR", e.message, null)
                        }
                    }

                    // ── Register WiFi remote unlock listener ──
                    "registerRemoteUnlockListener" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val wifiLock = getWifiLock(devId)
                            wifiLock.setRemoteUnlockListener(
                                com.thingclips.smart.optimus.lock.api.callback.RemoteUnlockListener { requestDevId, seconds ->
                                    Log.i(TAG, "Remote unlock request from $requestDevId, countdown: ${seconds}s")
                                    runOnUiThread {
                                        remoteUnlockEventSink?.success(hashMapOf(
                                            "event" to "remote_unlock_request",
                                            "devId" to requestDevId,
                                            "countdown" to seconds,
                                            "timestamp" to System.currentTimeMillis(),
                                        ))
                                    }
                                }
                            )
                            Log.i(TAG, "Remote unlock listener registered for $devId")
                            result.success(true)
                        } catch (e: Exception) {
                            Log.e(TAG, "registerRemoteUnlockListener error: ${e.message}")
                            result.error("LISTENER_ERROR", e.message, null)
                        }
                    }

                    // ── Reply to remote unlock request (approve/deny) ──
                    "replyRemoteUnlock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val allow: Boolean = call.argument("allow") ?: true
                        try {
                            val wifiLock = getWifiLock(devId)
                            wifiLock.replyRemoteUnlock(allow,
                                object : IThingResultCallback<Boolean> {
                                    override fun onSuccess(data: Boolean?) {
                                        Log.i(TAG, "replyRemoteUnlock success: allow=$allow")
                                        result.success(true)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        Log.e(TAG, "replyRemoteUnlock failed: $code $message")
                                        result.error("REPLY_UNLOCK_FAILED", message ?: "Failed", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("REPLY_UNLOCK_ERROR", e.message, null)
                        }
                    }

                    // ── Check if remote unlock is enabled on the lock ──
                    "fetchRemoteUnlockEnabled" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            getBleLock(devId).fetchRemoteUnlockType(
                                object : IThingResultCallback<Boolean> {
                                    override fun onSuccess(enabled: Boolean?) {
                                        result.success(enabled ?: false)
                                    }
                                    override fun onError(code: String?, message: String?) {
                                        result.error("FETCH_REMOTE_FAILED", message ?: "Failed", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("FETCH_REMOTE_ERROR", e.message, null)
                        }
                    }

                    // ── Enable/disable remote unlock on the lock ──
                    "enableRemoteUnlock" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val enabled: Boolean = call.argument("enabled") ?: true
                        try {
                            getBleLock(devId).setRemoteUnlockType(enabled,
                                object : IResultCallback {
                                    override fun onSuccess() {
                                        Log.i(TAG, "Remote unlock ${if (enabled) "enabled" else "disabled"}")
                                        result.success(true)
                                    }
                                    override fun onError(code: String?, error: String?) {
                                        result.error("SET_REMOTE_FAILED", error ?: "Failed", code)
                                    }
                                }
                            )
                        } catch (e: Exception) {
                            result.error("SET_REMOTE_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        // ════════════════════════════════════════════════
        // REMOTE UNLOCK REQUEST EVENT CHANNEL
        // ════════════════════════════════════════════════
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, REMOTE_UNLOCK_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    remoteUnlockEventSink = events
                    Log.i(TAG, "Remote unlock event channel listening")
                }
                override fun onCancel(arguments: Any?) {
                    remoteUnlockEventSink = null
                }
            })

        // ════════════════════════════════════════════════
        // LOCK DP EVENT CHANNEL (watchDevice)
        // ════════════════════════════════════════════════
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, DP_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    dpEventSink = events
                    Log.i(TAG, "DP event channel listening")
                }
                override fun onCancel(arguments: Any?) {
                    dpEventSink = null
                }
            })

        // ════════════════════════════════════════════════
        // CAMERA TALK / INTERCOM CHANNEL
        // ════════════════════════════════════════════════
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CAMERA_CHANNEL)
            .setMethodCallHandler { call, result ->
                val devId: String? = call.argument("devId")

                when (call.method) {

                    // ── Start Two-Way Talk ──
                    "startTalk" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val p2p = getCameraP2P(devId)
                        if (p2p == null) {
                            result.error("NO_P2P", "Camera P2P not available for $devId", null)
                            return@setMethodCallHandler
                        }
                        try {
                            p2p.startAudioTalk(object : OperationDelegateCallBack {
                                override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                                    Log.i(TAG, "Talk started for $devId")
                                    runOnUiThread { result.success(true) }
                                }
                                override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                                    Log.e(TAG, "Talk start failed: errCode=$errCode")
                                    runOnUiThread { result.error("TALK_START_FAILED", "Error code: $errCode", null) }
                                }
                            })
                        } catch (e: Exception) {
                            Log.e(TAG, "startTalk exception: ${e.message}")
                            result.error("TALK_ERROR", e.message, null)
                        }
                    }

                    // ── Stop Two-Way Talk ──
                    "stopTalk" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val p2p = getCameraP2P(devId)
                        if (p2p == null) {
                            result.error("NO_P2P", "Camera P2P not available", null)
                            return@setMethodCallHandler
                        }
                        try {
                            p2p.stopAudioTalk(object : OperationDelegateCallBack {
                                override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                                    Log.i(TAG, "Talk stopped for $devId")
                                    runOnUiThread { result.success(true) }
                                }
                                override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                                    runOnUiThread { result.error("TALK_STOP_FAILED", "Error: $errCode", null) }
                                }
                            })
                        } catch (e: Exception) {
                            result.error("TALK_ERROR", e.message, null)
                        }
                    }

                    // ── Mute / Unmute Speaker ──
                    "setMute" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val mute: Boolean = call.argument("mute") ?: false
                        val p2p = getCameraP2P(devId)
                        if (p2p == null) {
                            result.error("NO_P2P", "Camera P2P not available", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val muteVal = if (mute) ICameraP2P.MUTE else ICameraP2P.UNMUTE
                            p2p.setMute(muteVal, object : OperationDelegateCallBack {
                                override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                                    runOnUiThread { result.success(true) }
                                }
                                override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                                    runOnUiThread { result.error("MUTE_FAILED", "Error: $errCode", null) }
                                }
                            })
                        } catch (e: Exception) {
                            result.error("MUTE_ERROR", e.message, null)
                        }
                    }

                    // ── Enable/Disable Loud Speaker ──
                    "enableSpeaker" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        val enable: Boolean = call.argument("enable") ?: true
                        val p2p = getCameraP2P(devId)
                        if (p2p == null) {
                            result.error("NO_P2P", "Camera P2P not available", null)
                            return@setMethodCallHandler
                        }
                        try {
                            p2p.setLoudSpeakerStatus(enable)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SPEAKER_ERROR", e.message, null)
                        }
                    }

                    // ── Check if talk is supported ──
                    "isTalkSupported" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val deviceBean: DeviceBean? = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
                            val category = deviceBean?.category ?: ""
                            // Cameras (sp) and doorbells (dgnbj) typically support talk
                            val supported = category == "sp" || category == "dgnbj"
                            result.success(supported)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }

                    // ── Get talk mode (one-way or two-way) ──
                    "getTalkMode" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val deviceBean: DeviceBean? = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
                            val skillStr = deviceBean?.skills?.toString() ?: ""
                            val mode = when {
                                skillStr.contains("talk_mode\":2") || skillStr.contains("talkMode\":2") -> 2
                                skillStr.contains("talk_mode\":1") || skillStr.contains("talkMode\":1") -> 1
                                else -> 1
                            }
                            result.success(mode)
                        } catch (e: Exception) {
                            result.success(1)
                        }
                    }

                    // ── Destroy P2P session ──
                    "destroyP2P" -> {
                        if (devId == null) {
                            result.error("INVALID_ARG", "devId is required", null)
                            return@setMethodCallHandler
                        }
                        cameraP2PMap[devId]?.destroyP2P()
                        cameraP2PMap.remove(devId)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        // ════════════════════════════════════════════════
        // DOORBELL EVENT CHANNEL
        // ════════════════════════════════════════════════
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, DOORBELL_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    doorbellEventSink = events
                    Log.i(TAG, "Doorbell event channel listening")
                }
                override fun onCancel(arguments: Any?) {
                    doorbellEventSink = null
                }
            })
    }

    // ════════════════════════════════════════════════
    // LOCK HELPERS
    // ════════════════════════════════════════════════

    /** Aapla DP listener kadhun parat lav (dusrya SDK object ne ghetla asel tar). */
    private fun reRegisterWatch(devId: String) {
        watchedDevices.remove(devId)?.let {
            try { it.unRegisterDevListener() } catch (e: Exception) {}
        }
        ensureWatch(devId)
        Log.i(TAG, "DEVWATCH re-registered for $devId")
    }

    /** Lock sathi ekach kayamcha DP listener (Flutter la events + lock confirm). */
    private fun ensureWatch(devId: String) {
        if (watchedDevices.containsKey(devId)) return
        val device = ThingHomeSdk.newDeviceInstance(devId)
        device.registerDevListener(object : IDevListener {
            override fun onDpUpdate(id: String?, dpStr: String?) {
                Log.i(TAG, "DEVWATCH dp $id: $dpStr")
                if (id != null && dpStr != null) dpWaiters[id]?.invoke(dpStr)
                runOnUiThread {
                    dpEventSink?.success(hashMapOf(
                        "devId" to id,
                        "dps" to dpStr,
                    ))
                }
            }
            override fun onRemoved(id: String?) {
                Log.w(TAG, "DEVWATCH removed $id")
            }
            override fun onStatusChanged(id: String?, online: Boolean) {
                Log.i(TAG, "DEVWATCH online $id = $online")
            }
            override fun onNetworkStatusChanged(id: String?, status: Boolean) {
                Log.i(TAG, "DEVWATCH network $id = $status")
            }
            override fun onDevInfoUpdate(id: String?) {
                Log.i(TAG, "DEVWATCH info updated $id")
            }
        })
        watchedDevices[devId] = device
        Log.i(TAG, "DEVWATCH registered for $devId")
    }

    /**
     * Video lock remote lock/unlock (Tuya IVideoLockManager.remoteLock).
     * onSuccess fakt "command pathavli" asa arth — khara result DP 47 report var:
     * DP 47 false = locked, true = unlocked.
     */
    private fun sendVideoRemoteLock(
        devId: String,
        open: Boolean,
        reply: SingleReply,
        timeoutMs: Long = 15_000,
        onFail: ((String) -> Unit)? = null,
    ) {
        val main = Handler(Looper.getMainLooper())
        val done = AtomicBoolean(false)
        val published = AtomicBoolean(false)   // command lock kade gela ka
        val want = open   // DP 47 true = open

        fun finishFail(msg: String) {
            if (!done.compareAndSet(false, true)) return
            dpWaiters.remove(devId)
            Log.w(TAG, "VIDEO remoteLock(open=$open) FAILED: $msg")
            if (onFail != null) onFail(msg) else reply.error("VIDEO_LOCK_FAILED", msg)
        }

        dpWaiters[devId] = { dpStr ->
            val v47 = try { org.json.JSONObject(dpStr).opt("47") } catch (e: Exception) { null }
            Log.i(TAG, "VIDEO confirm check: 47=$v47 (want ${want})")
            val ok = v47 == want || v47?.toString() == want.toString()
            if (ok && done.compareAndSet(false, true)) {
                dpWaiters.remove(devId)
                Log.i(TAG, "VIDEO remoteLock(open=$open) SUCCESS (DP 47=$v47)")
                reply.success("video")
            }
        }
        main.postDelayed({
            if (published.get()) {
                // Command gela ahe -> lock kaam karel (report ushira yeu shakto).
                // Ithe fallback/retry KELA tar lock don vela unlock/lock hoto. Mhanun success.
                if (done.compareAndSet(false, true)) {
                    dpWaiters.remove(devId)
                    Log.w(TAG, "VIDEO remoteLock(open=$open) published, no DP 47 report in ${timeoutMs / 1000}s — NOT retrying")
                    reply.success("video_sent")
                }
            } else {
                finishFail("command not published in ${timeoutMs / 1000}s")
            }
        }, timeoutMs)

        try {
            val sender = videoLockSenders.getOrPut(devId) {
                Log.i(TAG, "VIDEO creating video lock manager (once) for $devId")
                val vlm = ThingOptimusSdk.getManager(IThingLockManager::class.java)
                    .newVideoLockManagerInstance(devId)
                // Manager banavlyavar aapla listener parat lav, mhanje events chalu rahtil
                reRegisterWatch(devId)
                val f: (Boolean, IResultCallback) -> Unit = { isOpen, cb ->
                    vlm.remoteLock(isOpen, true, cb)
                }
                f
            }
            Log.i(TAG, "VIDEO remoteLock(isOpen=$open, confirm=true) for $devId")
            sender(open, object : IResultCallback {
                override fun onSuccess() {
                    published.set(true)
                    Log.i(TAG, "VIDEO remoteLock command published, waiting for lock report...")
                }
                override fun onError(code: String?, error: String?) {
                    finishFail("$code $error")
                }
            })
        } catch (e: Exception) {
            finishFail("exception ${e.message}")
        }
    }

    /**
     * Video / camera lock aahe ka? (wf_jtmspro, videolock...)
     * Olakh: category kiva schema madhe video sambandhit DP (initiative_message / video_request_realtime).
     */
    private fun isVideoLock(devId: String): Boolean {
        val bean = ThingHomeSdk.getDataInstance().getDeviceBean(devId) ?: return false
        val cat = (bean.category ?: "").lowercase()
        if (cat.contains("videolock") || cat == "wf_jtmspro") return true
        val codes = try {
            bean.getSchemaMap()?.values?.mapNotNull { it.code } ?: emptyList()
        } catch (e: Exception) { emptyList() }
        return "initiative_message" in codes || "video_request_realtime" in codes
    }

    /** Lock cha prakar: "video" kiva "standard" (BLE / Wi-Fi lock) + category. */
    private fun lockTypeInfo(devId: String): HashMap<String, Any?> {
        val bean = ThingHomeSdk.getDataInstance().getDeviceBean(devId)
        val type = when {
            bean == null -> "unknown"
            isVideoLock(devId) -> "video"
            else -> "standard"
        }
        return hashMapOf(
            "type" to type,
            "category" to (bean?.category ?: ""),
            "productId" to (bean?.productId ?: ""),
        )
    }

    /**
     * Native screens sathi (DoorbellCallActivity): video lock lock/unlock.
     * Lock screen jo API vaparto tech (IVideoLockManager.remoteLock + DP 47 confirm),
     * ani tech cached manager + DEVWATCH listener -> events band hot nahit.
     * onResult(ok, info): info = "video" / "video_sent" kiva error text.
     */
    fun videoLockCommand(devId: String, open: Boolean, onResult: (Boolean, String?) -> Unit) {
        val res = object : MethodChannel.Result {
            override fun success(result: Any?) { onResult(true, result?.toString()) }
            override fun error(code: String, message: String?, details: Any?) { onResult(false, "$code $message") }
            override fun notImplemented() { onResult(false, "notImplemented") }
        }
        try {
            ensureWatch(devId)
            sendVideoRemoteLock(devId, open, SingleReply(res))
        } catch (e: Exception) {
            onResult(false, e.message)
        }
    }

    /** Flutter Result la fakt EKDACH ani MAIN thread varun reply. */
    private class SingleReply(private val result: MethodChannel.Result) {
        private val done = AtomicBoolean(false)
        private val main = Handler(Looper.getMainLooper())
        val isDone: Boolean get() = done.get()

        fun success(value: Any?) {
            if (done.compareAndSet(false, true)) main.post { result.success(value) }
        }

        fun error(code: String, message: String?, details: Any? = null) {
            if (done.compareAndSet(false, true)) main.post { result.error(code, message, details) }
        }
    }

    // Lock karnyasathi vaparle janare DP codes (schema madhun shodhto)
    private val lockDpCodes = listOf("manual_lock", "lock_switch", "switch_lock")

    /** Schema madhun writable "manual_lock" sarkha DP id shodhto. */
    private fun findLockDp(devId: String): String? {
        return try {
            val schema = ThingHomeSdk.getDataInstance().getDeviceBean(devId)?.getSchemaMap()
                ?: return null
            schema.forEach { (id, bean) ->
                Log.i(TAG, "Schema DP $id: ${bean.code} [${bean.mode}] (${bean.type})")
            }
            for (code in lockDpCodes) {
                val match = schema.entries.firstOrNull {
                    it.value.code == code && (it.value.mode?.contains("w") == true)
                }
                if (match != null) return match.key
            }
            null
        } catch (e: Exception) {
            Log.e(TAG, "findLockDp error: ${e.message}")
            null
        }
    }

    /**
     * Lock flow (motor khara firla tarach success):
     *  - BLE connected asel tar:      BLE  -> DP(+confirm) -> remote
     *  - BLE connected nasel tar:     DP(+confirm) -> BLE -> remote
     *  DP step: publishDps nantar lock kadun DP 47 (lock_motor_state) report
     *  aala tarach success. Fakt "command sent" la success manat nahi.
     */
    private fun performLock(devId: String, reply: SingleReply) {
        val main = Handler(Looper.getMainLooper())
        val token = AtomicInteger(0)          // chalu step cha number
        val errors = Collections.synchronizedList(mutableListOf<String>())
        val bleLock = getBleLock(devId)

        // Steps: ble = BLE manual lock, dp47 = lock_motor_state=true,
        //        dp = manual_lock (DP 8), remote = remoteSwitchLock(false)
        // DP 47 chi cache value fakt mahitisathi. Apan swata 47=true lihila tar cloud
        // tich value parat pathavto, mhanun ti nehmi khari nasate.
        val cur47 = try {
            ThingHomeSdk.getDataInstance().getDeviceBean(devId)?.dps?.get("47")
        } catch (e: Exception) { null }
        // Tuya doc: DP 47 lock_motor_state -> true = door OPEN (unlocked), false = CLOSED (locked)
        val wasLocked = cur47 == false || cur47?.toString() == "false"
        Log.i(TAG, "LOCK current DP 47 (before) = $cur47")

        // BLE connected asel tar nehmi aadhi BLE (motor la thet command, lock confirm karto).
        // 47 aadhich true asel tar DP confirm shakya nahi, mhanun DP steps vagalto.
        // Lock prakarapramane yogya API:
        //  video lock    -> IVideoLockManager.remoteLock (Smart Life hech vaparto)
        //  standard lock -> BLE (bleManualLock) aadhi, mag remoteSwitchLock (gateway), mag DP 8
        val isVideo = isVideoLock(devId)
        Log.i(TAG, "LOCK type = ${if (isVideo) "video" else "standard"}")
        val order = if (isVideo) {
            if (wasLocked) listOf("video") else listOf("video", "remote", "ble", "dp")
        } else {
            if (wasLocked) listOf("ble", "remote") else listOf("ble", "remote", "dp")
        }
        Log.i(TAG, "LOCK order = $order (bleConnected=${bleLock.isBLEConnected})")

        lateinit var runStep: (Int) -> Unit

        fun fail(stepNo: Int, msg: String) {
            if (token.get() != stepNo || reply.isDone) return
            errors.add(msg)
            Log.w(TAG, "LOCK step $stepNo failed: $msg")
            runStep(stepNo)   // pudhcha step (index = stepNo)
        }

        fun guard(stepNo: Int, timeoutMs: Long) {
            main.postDelayed({ fail(stepNo, "step$stepNo timeout") }, timeoutMs)
        }

        // ── BLE: connect (garaj asel tar) + bleManualLock ──
        fun doBle(stepNo: Int) {
            guard(stepNo, 30_000)
            val lockSent = AtomicBoolean(false)
            val sendLock = {
                if (lockSent.compareAndSet(false, true)) {
                    Log.i(TAG, "LOCK step $stepNo: bleManualLock()")
                    bleLock.bleManualLock(object : IResultCallback {
                        override fun onSuccess() {
                            if (reply.isDone) return
                            Log.i(TAG, "LOCK SUCCESS via bleManualLock")
                            reply.success("ble")
                        }
                        override fun onError(code: String?, error: String?) {
                            fail(stepNo, "ble: $code $error")
                        }
                    })
                }
            }
            try {
                if (bleLock.isBLEConnected) {
                    sendLock()
                } else {
                    Log.i(TAG, "LOCK step $stepNo: BLE connecting...")
                    bleLock.autoConnect(object : ConnectV2Listener {
                        override fun onStatusChanged(connected: Boolean) {
                            Log.i(TAG, "LOCK BLE status connected=$connected")
                            // onStatusChanged = device online status pan asu shakto, BLE nahi.
                            val realBle = try { bleLock.isBLEConnected } catch (e: Exception) { false }
                            Log.i(TAG, "LOCK BLE real isBLEConnected=$realBle")
                            // Ushira connect jhala (pudhcha step chalu asla) tari lock pathav
                            if (connected && realBle && !reply.isDone) sendLock()
                        }
                        override fun onError(code: String?, error: String?) {
                            fail(stepNo, "ble connect: $code $error")
                        }
                    })
                }
            } catch (e: Exception) {
                fail(stepNo, "ble exception: ${e.message}")
            }
        }

        // ── DP: manual_lock publish + DP 47 report chi vaat ──
        fun doDp(stepNo: Int, forcedDpId: String? = null) {
            val dpId = forcedDpId ?: findLockDp(devId)
            if (dpId == null) {
                fail(stepNo, "no manual_lock DP")
                return
            }
            try {
                ensureWatch(devId)
            } catch (e: Exception) {
                fail(stepNo, "watch exception: ${e.message}")
                return
            }

            dpWaiters[devId] = { dpStr ->
                // Fakt "47" asne purat nahi (online zalyavar purna status dump yeto, 47:false sobat).
                // DP 47 = false (closed/locked) report aala tarach success.
                val v47 = try { org.json.JSONObject(dpStr).opt("47") } catch (e: Exception) { null }
                Log.i(TAG, "LOCK confirm check: 47=$v47")
                if (token.get() == stepNo && (v47 == false || v47?.toString() == "false")) {
                    dpWaiters.remove(devId)
                    Log.i(TAG, "LOCK SUCCESS via DP $dpId (motor state reported: $dpStr)")
                    reply.success("dp")
                }
            }

            // 8s madhe DP 47 report nahi aala tar pudhcha step
            main.postDelayed({
                if (token.get() == stepNo && !reply.isDone) {
                    dpWaiters.remove(devId)
                    fail(stepNo, "dp sent but lock did not report motor state")
                }
            }, 8_000)

            try {
                val dps = "{\"$dpId\":true}"
                Log.i(TAG, "LOCK step $stepNo: publishDps $dps (waiting for DP 47 report)")
                ThingHomeSdk.newDeviceInstance(devId).publishDps(dps, object : IResultCallback {
                    override fun onSuccess() {
                        Log.i(TAG, "LOCK publishDps accepted, waiting for lock...")
                    }
                    override fun onError(code: String?, error: String?) {
                        dpWaiters.remove(devId)
                        fail(stepNo, "dp: $code $error")
                    }
                })
            } catch (e: Exception) {
                dpWaiters.remove(devId)
                fail(stepNo, "dp exception: ${e.message}")
            }
        }

        // ── Remote: remoteSwitchLock(false) ──
        fun doRemote(stepNo: Int) {
            guard(stepNo, 12_000)
            try {
                bleLock.fetchRemoteUnlockType(object : IThingResultCallback<Boolean> {
                    override fun onSuccess(enabled: Boolean?) {
                        Log.i(TAG, "LOCK remote lock/unlock switch enabled = $enabled")
                    }
                    override fun onError(code: String?, message: String?) {
                        Log.w(TAG, "LOCK fetchRemoteUnlockType error $code $message")
                    }
                })
            } catch (e: Exception) {
                Log.w(TAG, "LOCK fetchRemoteUnlockType exception ${e.message}")
            }
            try {
                Log.i(TAG, "LOCK step $stepNo: remoteSwitchLock(false)")
                bleLock.remoteSwitchLock(false, object : IResultCallback {
                    override fun onSuccess() {
                        if (token.get() != stepNo) return
                        Log.i(TAG, "LOCK SUCCESS via remoteSwitchLock")
                        reply.success("remote")
                    }
                    override fun onError(code: String?, error: String?) {
                        fail(stepNo, "remote: $code $error")
                    }
                })
            } catch (e: Exception) {
                fail(stepNo, "remote exception: ${e.message}")
            }
        }

        // index i cha step chalav (stepNo = i + 1)
        runStep = { i ->
            if (!reply.isDone) {
                if (i >= order.size) {
                    if (wasLocked) {
                        Log.i(TAG, "LOCK: no channel reached lock, but DP 47=false (locked)")
                        reply.success("already_locked")
                    } else {
                        reply.error("LOCK_FAILED", errors.joinToString("; "))
                    }
                } else {
                    val stepNo = i + 1
                    token.set(stepNo)
                    when (order[i]) {
                        "ble" -> doBle(stepNo)
                        "video" -> {
                            Log.i(TAG, "LOCK step $stepNo: video remoteLock(false)")
                            try { ensureWatch(devId) } catch (e: Exception) {}
                            sendVideoRemoteLock(devId, false, reply, 15_000) { msg ->
                                fail(stepNo, "video: $msg")
                            }
                        }
                        "dp47" -> doDp(stepNo, "47")
                        "dp" -> doDp(stepNo)
                        else -> doRemote(stepNo)
                    }
                }
            }
        }

        runStep(0)
    }

    // ── Robust BLE unlock: try V2 member detail, then V3 fallback ──
    private fun attemptBleUnlock(bleLock: IThingBleLockV2, result: MethodChannel.Result) {
        bleLock.getCurrentMemberDetail(
            object : IThingResultCallback<com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUser> {
                override fun onSuccess(user: com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUser?) {
                    val userId = user?.lockUserId ?: 0
                    Log.i(TAG, "Member detail: lockUserId=$userId, nickName=${user?.nickName}, userType=${user?.userType}")

                    if (userId == 0) {
                        // V2 returned userId=0 — try V3 (Pro) member detail
                        Log.w(TAG, "lockUserId=0, trying getProCurrentMemberDetail")
                        tryProMemberUnlock(bleLock, result)
                    } else {
                        // Valid userId — proceed with BLE unlock
                        performBleUnlockWithId(bleLock, userId, result)
                    }
                }
                override fun onError(code: String?, message: String?) {
                    Log.e(TAG, "getCurrentMemberDetail failed: $code $message, trying V3")
                    tryProMemberUnlock(bleLock, result)
                }
            }
        )
    }

    private fun tryProMemberUnlock(bleLock: IThingBleLockV2, result: MethodChannel.Result) {
        try {
            bleLock.getProCurrentMemberDetail(
                object : IThingResultCallback<com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUserV3> {
                    override fun onSuccess(user: com.thingclips.smart.sdk.optimus.lock.bean.ble.BLELockUserV3?) {
                        val userId = user?.lockUserId ?: 0
                        Log.i(TAG, "Pro member detail: lockUserId=$userId")
                        if (userId == 0) {
                            result.error("BLE_NO_MEMBER", "Lock user ID is 0 — this account is not registered as a lock member. Re-pair or add this user as a lock member.", null)
                        } else {
                            performBleUnlockWithId(bleLock, userId, result)
                        }
                    }
                    override fun onError(code: String?, message: String?) {
                        Log.e(TAG, "getProCurrentMemberDetail also failed: $code $message")
                        result.error("BLE_NO_MEMBER", "Cannot get lock member ID. Re-pair the lock or add this user as a lock member. ($code: $message)", null)
                    }
                }
            )
        } catch (e: Exception) {
            result.error("BLE_NO_MEMBER", "Member detail not available: ${e.message}", null)
        }
    }

    private fun performBleUnlockWithId(bleLock: IThingBleLockV2, userId: Int, result: MethodChannel.Result) {
        Log.i(TAG, "Calling bleUnlock with userId=$userId")
        bleLock.bleUnlock(userId, object : IResultCallback {
            override fun onSuccess() {
                Log.i(TAG, "BLE unlock success!")
                result.success(true)
            }
            override fun onError(code: String?, error: String?) {
                Log.e(TAG, "BLE unlock failed: $code $error")
                result.error("BLE_UNLOCK_FAILED", error ?: "Unlock failed", code)
            }
        })
    }

    // Called from push notification service or DP update to notify Flutter of doorbell press
    fun notifyDoorbellRing(devId: String, snapshot: String? = null) {
        runOnUiThread {
            doorbellEventSink?.success(hashMapOf(
                "event" to "doorbell_ring",
                "devId" to devId,
                "snapshot" to snapshot,
                "timestamp" to System.currentTimeMillis(),
            ))
        }
    }

    override fun onDestroy() {
        if (current === this) current = null
        super.onDestroy()
        // Clean up all P2P sessions
        cameraP2PMap.values.forEach { it.destroyP2P() }
        cameraP2PMap.clear()
        watchedDevices.values.forEach {
            try { it.unRegisterDevListener() } catch (ignored: Exception) {}
        }
        watchedDevices.clear()
    }
}