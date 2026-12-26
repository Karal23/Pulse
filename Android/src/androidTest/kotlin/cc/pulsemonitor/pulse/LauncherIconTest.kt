package cc.pulsemonitor.pulse

import android.graphics.drawable.AdaptiveIconDrawable
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LauncherIconTest {
    @Test
    fun installedAppResolvesAllLauncherLayers() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val icon = app.getDrawable(app.applicationInfo.icon)
        assertTrue("Launcher resolved a legacy bitmap", icon is AdaptiveIconDrawable)
        icon as AdaptiveIconDrawable
        assertNotNull(icon.background)
        assertNotNull(icon.foreground)
        if (Build.VERSION.SDK_INT >= 33) assertNotNull(icon.monochrome)
    }
}
