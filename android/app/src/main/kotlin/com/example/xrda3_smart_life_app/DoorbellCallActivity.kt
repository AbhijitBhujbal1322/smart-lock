package com.example.xrda3_smart_life_app

import android.content.ContentValues
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import java.io.File


import android.Manifest
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat
import androidx.core.app.ActivityCompat


import com.thingclips.smart.android.camera.sdk.ThingIPCSdk
import com.thingclips.smart.camera.camerasdk.thingplayer.callback.AbsP2pCameraListener
import com.thingclips.smart.camera.camerasdk.thingplayer.callback.OperationDelegateCallBack
import com.thingclips.smart.camera.ipccamerasdk.p2p.ICameraP2P
import com.thingclips.smart.camera.middleware.p2p.IThingSmartCameraP2P
import com.thingclips.smart.camera.middleware.widget.ThingCameraView
import com.thingclips.smart.home.sdk.ThingHomeSdk
import com.thingclips.smart.optimus.lock.api.IThingBleLockV2
import com.thingclips.smart.optimus.lock.api.IThingLockManager
import com.thingclips.smart.optimus.sdk.ThingOptimusSdk
import com.thingclips.smart.sdk.api.IResultCallback

class DoorbellCallActivity : AppCompatActivity() {

    companion object {
        const val EXTRA_DEV_ID = "devId"
        const val EXTRA_DEV_NAME = "deviceName"
        const val EXTRA_MODE = "mode"
        const val EXTRA_IS_LOCK = "isLock"
        private const val TAG = "DoorbellCall"
    }

    private lateinit var devId: String
    private var deviceName: String = "Doorbell"
    private var isLockDevice: Boolean = false
    // Views
    private lateinit var cameraView: ThingCameraView
    private lateinit var connectingOverlay: LinearLayout
    private lateinit var incomingButtons: LinearLayout
    private lateinit var callControls: LinearLayout
    private lateinit var tvStatus: TextView
    private lateinit var tvTimer: TextView
    private lateinit var tvDeviceName: TextView
    private lateinit var tvMuteLabel: TextView
    private lateinit var tvTalkLabel: TextView
    private lateinit var tvUnlockLabel: TextView
    private lateinit var btnUnlock: ImageView
    private lateinit var btnRecord: ImageView
    private lateinit var tvRecordLabel: TextView

    // Camera P2P
    private var cameraP2P: IThingSmartCameraP2P<Any>? = null
    private var isLocked = true
    private var isLiveMode = false
    private var isConnected = false
    private var isPreviewing = false
    private var isTalking = false
    private var isMuted = false
    private var isRecording = false
    private var recordFilePath: String? = null

    // Timer
    private val handler = Handler(Looper.getMainLooper())
    private var callSeconds = 0
    private val timerRunnable = object : Runnable {
        override fun run() {
            callSeconds++
            val min = callSeconds / 60
            val sec = callSeconds % 60
            tvTimer.text = String.format("%02d:%02d", min, sec)
            handler.postDelayed(this, 1000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        window.addFlags(
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        )

        setContentView(R.layout.activity_doorbell_call)

        devId = intent.getStringExtra(EXTRA_DEV_ID) ?: run {
            Log.e(TAG, "No devId provided")
            finish()
            return
        }
        deviceName = intent.getStringExtra(EXTRA_DEV_NAME) ?: "Doorbell"
        isLiveMode = intent.getStringExtra(EXTRA_MODE) == "live"
        isLockDevice = intent.getBooleanExtra(EXTRA_IS_LOCK, false)
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), 101)
        }
        initViews()
        initP2P()
    }

    private fun initViews() {
        cameraView = findViewById(R.id.camera_view)
        connectingOverlay = findViewById(R.id.connecting_overlay)
        incomingButtons = findViewById(R.id.incoming_buttons)
        callControls = findViewById(R.id.call_controls)
        tvStatus = findViewById(R.id.tv_status)
        tvTimer = findViewById(R.id.tv_timer)
        tvDeviceName = findViewById(R.id.tv_device_name)
        tvMuteLabel = findViewById(R.id.tv_mute_label)
        tvTalkLabel = findViewById(R.id.tv_talk_label)
        tvUnlockLabel = findViewById(R.id.tv_unlock_label)
        btnUnlock = findViewById(R.id.btn_unlock)
        btnRecord = findViewById(R.id.btn_record)
        tvRecordLabel = findViewById(R.id.tv_record_label)

        tvDeviceName.text = deviceName

        findViewById<ImageView>(R.id.btn_decline).setOnClickListener {
            Log.i(TAG, "Declined")
            cleanup()
            finish()
        }

        // here add handliCallButton function and listener for talking
        findViewById<ImageView>(R.id.btn_talk).setOnClickListener {
            handleCallButton()
        }

        // here add new listener for calling mute unmute button

        findViewById<ImageView>(R.id.btn_mute_top).setOnClickListener {
            toggleMute()
        }

        findViewById<ImageView>(R.id.btn_answer).setOnClickListener {
            Log.i(TAG, "Answered")
            answerCall()
        }

        findViewById<ImageView>(R.id.btn_mute).setOnClickListener {
            toggleMute()
        }

        findViewById<ImageView>(R.id.btn_talk).setOnClickListener {
            toggleTalk()
        }

        // Screenshot button
        findViewById<ImageView>(R.id.btn_screenshot).setOnClickListener {
            takeSnapshot()
        }

        // Record button (toggle)
        btnRecord.setOnClickListener {
            toggleRecord()
        }

        btnUnlock.setOnClickListener {
            if (isLocked) unlockDoor() else lockDoor()
        }

        findViewById<ImageView>(R.id.btn_end_call).setOnClickListener {
            Log.i(TAG, "End call")
            cleanup()
            finish()
        }

        if (isLiveMode) {
            incomingButtons.visibility = View.GONE
            tvStatus.text = "Connecting..."
        }
        if (isLockDevice) {
            findViewById<LinearLayout>(R.id.unlock_container).visibility = View.VISIBLE
            findViewById<LinearLayout>(R.id.screenshot_container).visibility = View.GONE
            findViewById<LinearLayout>(R.id.record_container).visibility = View.GONE
        } else {
            findViewById<LinearLayout>(R.id.unlock_container).visibility = View.GONE
            findViewById<LinearLayout>(R.id.screenshot_container).visibility = View.VISIBLE
            findViewById<LinearLayout>(R.id.record_container).visibility = View.VISIBLE
        }
    }

    @Suppress("UNCHECKED_CAST")
    private fun initP2P() {
        try {
            val ipcCore = ThingIPCSdk.getCameraInstance() ?: run {
                Log.e(TAG, "IPC SDK not available")
                tvStatus.text = "Camera SDK not available"
                return
            }
            cameraP2P = ipcCore.createCameraP2P(devId) as? IThingSmartCameraP2P<Any>
            if (cameraP2P == null) {
                Log.e(TAG, "Failed to create P2P for $devId")
                tvStatus.text = "Camera not available"
                return
            }

            cameraView.createVideoView(devId)

            val viewObj = cameraView.createdView()
            if (viewObj != null) {
                cameraP2P?.generateCameraView(viewObj)
            }

            cameraP2P?.registerP2PCameraListener(object : AbsP2pCameraListener() {
                override fun onSessionStatusChanged(camera: Any?, sessionId: Int, sessionStatus: Int) {
                    Log.i(TAG, "Session status: $sessionStatus")
                    runOnUiThread {
                        when (sessionStatus) {
                            -3 -> tvStatus.text = "Connection timeout"
                            -1 -> tvStatus.text = "Connection failed"
                            2 -> {
                                tvStatus.text = "Connected"
                                isConnected = true
                            }
                        }
                    }
                }
            })

            Log.i(TAG, "P2P initialized for $devId")

            // IMPORTANT: only auto-answer AFTER cameraP2P is fully set up above.
            // This fixes "Connecting..." getting stuck.
            if (isLiveMode) {
                handler.postDelayed({ answerCall() }, 300)
            }
        } catch (e: Exception) {
            Log.e(TAG, "initP2P error: ${e.message}")
            tvStatus.text = "Camera init failed"
        }
    }

    private fun answerCall() {
        tvStatus.text = "Calling..."
        connectingOverlay.visibility = View.VISIBLE

        cameraP2P?.connect(devId, object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                Log.i(TAG, "P2P connected!")
                isConnected = true
                runOnUiThread {
                    connectingOverlay.visibility = View.GONE
                    callControls.visibility = View.VISIBLE
                    tvStatus.text = "Connected"
                    handler.post(timerRunnable)

                    val btnTalk = findViewById<ImageView>(R.id.btn_talk)
                    btnTalk.isEnabled = true
                    btnTalk.setColorFilter(0xFFFF5252.toInt())
                    startPreview()
                    enableAudio()
                    startTalk()
                }
            }

            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "P2P connect failed: errCode=$errCode")
                runOnUiThread {
                    tvStatus.text = "Connection failed ($errCode)"
                    val btnTalk = findViewById<ImageView>(R.id.btn_talk)
                    btnTalk.isEnabled = true
                    btnTalk.setColorFilter(0xFF4CAF50.toInt())   // परत हिरवा
                }
            }
        })
    }

    private fun startPreview() {
        cameraP2P?.startPreview(object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                Log.i(TAG, "Preview started")
                isPreviewing = true
            }

            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "Preview failed: $errCode")
                runOnUiThread {
                    Toast.makeText(this@DoorbellCallActivity, "Video preview failed", Toast.LENGTH_SHORT).show()
                }
            }
        })
    }

    private fun enableAudio() {
        cameraP2P?.setMute(ICameraP2P.UNMUTE, object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                Log.i(TAG, "Audio unmuted")
                isMuted = false
            }
            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "Unmute failed: $errCode")
            }
        })

        try {
            cameraP2P?.setLoudSpeakerStatus(true)
            Log.i(TAG, "Loudspeaker enabled")
        } catch (e: Exception) {
            Log.e(TAG, "setLoudSpeakerStatus error: ${e.message}")
        }
    }

    private fun startTalk() {
        cameraP2P?.startAudioTalk(object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                Log.i(TAG, "Talk started")
                isTalking = true
                runOnUiThread { tvTalkLabel.text = "Talking" }
            }

            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "Talk start failed: $errCode")
                isTalking = false
                runOnUiThread { tvTalkLabel.text = "Talk" }
            }
        })
    }

    private fun stopTalk() {
        cameraP2P?.stopAudioTalk(object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                Log.i(TAG, "Talk stopped")
                isTalking = false
                runOnUiThread { tvTalkLabel.text = "Talk" }
            }

            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "Talk stop failed: $errCode")
            }
        })
    }

    private fun toggleTalk() {
        if (isTalking) stopTalk() else startTalk()
    }

    private fun handleCallButton() {
        val btnTalk = findViewById<ImageView>(R.id.btn_talk)
        if (!isConnected) {
            btnTalk.isEnabled = false
            answerCall()
        } else {
            cleanup()
            finish()
        }
    }

    private fun toggleMute() {
        val muteVal = if (isMuted) ICameraP2P.UNMUTE else ICameraP2P.MUTE
        cameraP2P?.setMute(muteVal, object : OperationDelegateCallBack {
            override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                isMuted = !isMuted
                runOnUiThread {
                    findViewById<ImageView>(R.id.btn_mute_top).setImageResource(
                        if (isMuted) android.R.drawable.ic_lock_silent_mode
                        else android.R.drawable.ic_lock_silent_mode_off
                    )
                    tvMuteLabel.text = if (isMuted) "Unmute" else "Mute"
                }
            }

            override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                Log.e(TAG, "Mute toggle failed: $errCode")
            }
        })
    }

    // ═══════════════════════════════════════════════
    // SCREENSHOT — via PixelCopy (standard Android API)
    // ═══════════════════════════════════════════════
    private fun takeSnapshot() {
        try {
            val surfaceView = cameraView.createdView() as? SurfaceView
            if (surfaceView == null || surfaceView.width == 0 || surfaceView.height == 0) {
                Toast.makeText(this, "Camera not ready yet", Toast.LENGTH_SHORT).show()
                return
            }

            val bitmap = Bitmap.createBitmap(
                surfaceView.width,
                surfaceView.height,
                Bitmap.Config.ARGB_8888
            )

            PixelCopy.request(surfaceView, bitmap, { copyResult ->
                if (copyResult == PixelCopy.SUCCESS) {
                    saveBitmapToGallery(bitmap)
                } else {
                    Log.e(TAG, "PixelCopy failed: $copyResult")
                    runOnUiThread {
                        Toast.makeText(this, "Snapshot failed", Toast.LENGTH_SHORT).show()
                    }
                }
            }, handler)
        } catch (e: Exception) {
            Log.e(TAG, "takeSnapshot error: ${e.message}")
            Toast.makeText(this, "Snapshot error: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun saveBitmapToGallery(bitmap: Bitmap) {
        try {
            val filename = "IMG_${System.currentTimeMillis()}.jpg"
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, filename)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/XRDA3")
                }
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                contentResolver.openOutputStream(uri)?.use { out ->
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 95, out)
                }
                Log.i(TAG, "Snapshot saved: $uri")
                runOnUiThread {
                    Toast.makeText(this, "Snapshot saved to gallery!", Toast.LENGTH_SHORT).show()
                }
            } else {
                runOnUiThread {
                    Toast.makeText(this, "Could not save snapshot", Toast.LENGTH_SHORT).show()
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "saveBitmapToGallery error: ${e.message}")
        }
    }

    // ═══════════════════════════════════════════════
    // RECORD — via Tuya's official startRecordLocalMp4 / stopRecordLocalMp4
    // ═══════════════════════════════════════════════
    private fun toggleRecord() {
        if (isRecording) stopRecording() else startRecording()
    }

    private fun startRecording() {
        try {
            val videoDir = getExternalFilesDir(Environment.DIRECTORY_MOVIES)
            if (videoDir != null && !videoDir.exists()) videoDir.mkdirs()
            val fileName = "VID_${System.currentTimeMillis()}.mp4"
            recordFilePath = "${videoDir?.absolutePath}/$fileName"

            cameraP2P?.startRecordLocalMp4(
                "${videoDir?.absolutePath}/",
                fileName,
                this,
                object : OperationDelegateCallBack {
                    override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                        Log.i(TAG, "Recording started: $recordFilePath")
                        isRecording = true
                        runOnUiThread {
                            tvRecordLabel.text = "Stop"
                            btnRecord.setColorFilter(0xFFFF5252.toInt())
                        }
                    }

                    override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                        Log.e(TAG, "Recording start failed: $errCode")
                        runOnUiThread {
                            Toast.makeText(this@DoorbellCallActivity, "Recording failed to start", Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            )
        } catch (e: Exception) {
            Log.e(TAG, "startRecording error: ${e.message}")
            Toast.makeText(this, "Recording error: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun stopRecording() {
        try {
            cameraP2P?.stopRecordLocalMp4(object : OperationDelegateCallBack {
                override fun onSuccess(sessionId: Int, requestId: Int, data: String?) {
                    Log.i(TAG, "Recording stopped: $recordFilePath")
                    isRecording = false
                    runOnUiThread {
                        tvRecordLabel.text = "Record"
                        btnRecord.setColorFilter(0xFFFFFFFF.toInt())
                    }
                    recordFilePath?.let { saveVideoToGallery(it) }
                }

                override fun onFailure(sessionId: Int, requestId: Int, errCode: Int) {
                    Log.e(TAG, "Recording stop failed: $errCode")
                    isRecording = false
                    runOnUiThread {
                        tvRecordLabel.text = "Record"
                        btnRecord.setColorFilter(0xFFFFFFFF.toInt())
                    }
                }
            })
        } catch (e: Exception) {
            Log.e(TAG, "stopRecording error: ${e.message}")
        }
    }

    private fun saveVideoToGallery(filePath: String) {
        try {
            val file = File(filePath)
            if (!file.exists()) {
                Log.e(TAG, "Recorded file not found: $filePath")
                return
            }
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, file.name)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/XRDA3")
                }
            }
            val uri = contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                contentResolver.openOutputStream(uri)?.use { out ->
                    file.inputStream().use { input -> input.copyTo(out) }
                }
                Log.i(TAG, "Video saved to gallery: $uri")
                runOnUiThread {
                    Toast.makeText(this, "Video saved to gallery!", Toast.LENGTH_SHORT).show()
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "saveVideoToGallery error: ${e.message}")
            runOnUiThread {
                Toast.makeText(this, "Could not save video: ${e.message}", Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun getBleLockInstance(): IThingBleLockV2 {
        ThingOptimusSdk.init(this)
        val lockManager = ThingOptimusSdk.getManager(IThingLockManager::class.java)
        return lockManager.getBleLockV2(devId)
    }

    private fun unlockDoor() {
        Log.i(TAG, "Unlocking door: $devId")
        Toast.makeText(this, "Unlocking...", Toast.LENGTH_SHORT).show()

        try {
            getBleLockInstance().remoteSwitchLock(true, object : IResultCallback {
                override fun onSuccess() {
                    Log.i(TAG, "Door unlocked!")
                    isLocked = false
                    runOnUiThread {
                        Toast.makeText(this@DoorbellCallActivity, "Door unlocked!", Toast.LENGTH_SHORT).show()
                        tvUnlockLabel.text = "Lock"
                        tvUnlockLabel.setTextColor(0xFFFF5252.toInt())
                        btnUnlock.setColorFilter(0xFFFF5252.toInt())
                    }
                }

                override fun onError(code: String?, error: String?) {
                    Log.e(TAG, "Unlock failed: $code $error")
                    runOnUiThread {
                        Toast.makeText(this@DoorbellCallActivity, "Unlock failed: $error", Toast.LENGTH_SHORT).show()
                    }
                }
            })
        } catch (e: Exception) {
            Log.e(TAG, "Unlock exception: ${e.message}")
            Toast.makeText(this, "Unlock error: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun lockDoor() {
        Log.i(TAG, "Locking door: $devId")
        Toast.makeText(this, "Locking...", Toast.LENGTH_SHORT).show()

        try {
            val bleLock = getBleLockInstance()
            bleLock.bleManualLock(object : IResultCallback {
                override fun onSuccess() {
                    Log.i(TAG, "Door locked!")
                    isLocked = true
                    runOnUiThread {
                        Toast.makeText(this@DoorbellCallActivity, "Door locked!", Toast.LENGTH_SHORT).show()
                        tvUnlockLabel.text = "Unlock"
                        tvUnlockLabel.setTextColor(0xFF4CAF50.toInt())
                        btnUnlock.setColorFilter(0xFF4CAF50.toInt())
                    }
                }

                override fun onError(code: String?, error: String?) {
                    Log.e(TAG, "BLE lock failed: $code $error, trying remoteSwitchLock...")
                    bleLock.remoteSwitchLock(false, object : IResultCallback {
                        override fun onSuccess() {
                            isLocked = true
                            runOnUiThread {
                                Toast.makeText(this@DoorbellCallActivity, "Door locked!", Toast.LENGTH_SHORT).show()
                                tvUnlockLabel.text = "Unlock"
                                tvUnlockLabel.setTextColor(0xFF4CAF50.toInt())
                                btnUnlock.setColorFilter(0xFF4CAF50.toInt())
                            }
                        }
                        override fun onError(code2: String?, error2: String?) {
                            runOnUiThread {
                                Toast.makeText(this@DoorbellCallActivity, "Lock failed", Toast.LENGTH_SHORT).show()
                            }
                        }
                    })
                }
            })
        } catch (e: Exception) {
            Log.e(TAG, "Lock exception: ${e.message}")
            Toast.makeText(this, "Lock error: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun cleanup() {
        handler.removeCallbacks(timerRunnable)

        if (isRecording) {
            try {
                cameraP2P?.stopRecordLocalMp4(null)
            } catch (_: Exception) {}
            isRecording = false
        }
        if (isTalking) {
            cameraP2P?.stopAudioTalk(null)
            isTalking = false
        }
        if (isPreviewing) {
            cameraP2P?.stopPreview(null)
            isPreviewing = false
        }
        cameraP2P?.destroyP2P()
        cameraP2P = null
        isConnected = false
    }

    override fun onResume() {
        super.onResume()
        cameraView.onResume()
    }

    override fun onPause() {
        super.onPause()
        cameraView.onPause()
    }

    override fun onDestroy() {
        cleanup()
        super.onDestroy()
    }
}