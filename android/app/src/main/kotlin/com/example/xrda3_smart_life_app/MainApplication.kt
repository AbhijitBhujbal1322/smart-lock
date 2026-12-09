package com.example.xrda3_smart_life_app

import android.app.Application
import android.util.Log
import com.facebook.drawee.backends.pipeline.Fresco
import com.thingclips.smart.home.sdk.ThingHomeSdk

class MainApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        try {
            ThingHomeSdk.enableBackgroundConnect()
            Log.i("MainApplication", "ThingHomeSdk.enableBackgroundConnect() called")
        } catch (e: Throwable) {
            Log.e("MainApplication", "enableBackgroundConnect failed: ${e.message}")
        }

        Fresco.initialize(this)
    }
}