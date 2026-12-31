package md.moldsign.app.presentation

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.infrastructure.NativeTokenPreferences
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Promotion preserves saved choices and keeps the native preference separate from experimental profiles. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class TokenDefaultsTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val settings get() = app.getSharedPreferences("settings", 0)

    @Before fun clear() { settings.edit().clear().commit() }

    @Test fun newInstallDefaultsOnAndExplicitNativeChoiceSurvives() {
        val preferences = NativeTokenPreferences(app)
        assertTrue(preferences.enabled)
        preferences.enabled = false
        assertFalse(NativeTokenPreferences(app).enabled)
        preferences.enabled = true
        assertTrue(NativeTokenPreferences(app).enabled)
    }

    @Test fun previousOnAndOffChoicesMigrateOnceAndNeverFollowTheExperimentalFlagAgain() {
        for (legacy in listOf(false, true)) {
            settings.edit().clear().putBoolean("experimentalTokens", legacy).commit()
            val native = NativeTokenPreferences(app)
            assertEquals(legacy, native.enabled)
            settings.edit().putBoolean("experimentalTokens", !legacy).commit()
            assertEquals(legacy, NativeTokenPreferences(app).enabled)
            native.enabled = !legacy
            assertEquals(!legacy, NativeTokenPreferences(app).enabled)
            assertEquals(!legacy, settings.getBoolean("experimentalTokens", legacy))
        }
    }
}
