package com.smsync

import android.view.LayoutInflater
import android.widget.FrameLayout
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Layouts can fail only on some Android versions, so build every one with the app's own theme. */
@RunWith(AndroidJUnit4::class)
class ScreensTest {
    @Test fun theAppOpensAndEveryScreenCanBeBuilt() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            // The first screen appears once the paired Macs have loaded in the background.
            var shown = false
            for (attempt in 1..50) {
                scenario.onActivity { shown = it.findViewById<FrameLayout>(R.id.screen).childCount == 1 }
                if (shown) break
                Thread.sleep(100)
            }
            assertTrue("No screen appeared", shown)
            scenario.onActivity { activity ->
                for (layout in listOf(R.layout.screen_step, R.layout.screen_camera, R.layout.screen_type, R.layout.screen_home,
                    R.layout.screen_country, R.layout.connect_help, R.layout.heading_item, R.layout.row_item)) {
                    LayoutInflater.from(activity).inflate(layout, FrameLayout(activity), true)
                }
            }
        }
    }
}
