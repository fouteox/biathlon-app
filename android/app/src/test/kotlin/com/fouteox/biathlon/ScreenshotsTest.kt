package com.fouteox.biathlon

import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import com.fouteox.biathlon.kit.IbuClient
import com.fouteox.biathlon.kit.sample
import java.io.File
import java.time.Instant
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Pictures of the app's screens on the fictional World Cup, in `build/outputs/screenshots`: what
 * a new version of Compose or Material draws, to look at without a device. The CI keeps them
 * with its run. Nothing compares them with earlier ones: these tests only ask each screen to draw.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h891dp-xhdpi")
class ScreenshotsTest {
    @get:Rule
    val compose = createComposeRule()

    private val favorites = inMemoryFavorites()

    private fun openTab(name: String) {
        compose.onAllNodesWithText(name).onFirst().performClick()
    }

    /** An athlete and a nation to list in the favorites, and to suggest in the search. */
    private fun follow() = runBlocking {
        favorites.toggle(Favorite.Kind.ATHLETE, "BTNORSM01", "VANGEN Aksel", "NOR")
        favorites.toggle(Favorite.Kind.NATION, "NOR", "Norway", "NOR")
    }

    /** The screen as it is drawn, under the build type's name: the debug build has its developer rows. */
    private fun capture(name: String) {
        compose.waitForIdle()
        val directory = File("build/outputs/screenshots/${BuildConfig.BUILD_TYPE}")
        directory.mkdirs()
        File(directory, "$name.png").outputStream().use { compose.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test
    fun home() {
        compose.launchApp(IbuClient.sample(Instant.now(), liveRace = true))
        compose.waitForText("Live")
        capture("home")
    }

    @Test
    fun calendar() {
        compose.launchApp()
        openTab("Calendar")
        compose.waitForText("Nordvik")
        capture("calendar")
    }

    @Test
    fun standings() {
        compose.launchApp()
        openTab("Standings")
        compose.waitForText("VANGEN A.")
        capture("standings")
    }

    @Test
    fun athlete() {
        compose.launchApp()
        openTab("Standings")
        compose.waitForText("VANGEN A.")
        compose.onNodeWithText("VANGEN A.").performClick()
        compose.waitForText("1 · 1000 points")
        capture("athlete")
    }

    @Test
    fun race() {
        compose.launchApp(links = flowOf(DeepLink.LatestResult))
        compose.waitForText("Results")
        capture("race")
    }

    @Test
    fun favorites() {
        follow()
        compose.launchApp(favorites = favorites)
        openTab("Favorites")
        compose.waitForText("Teams")
        capture("favorites")
    }

    @Test
    fun search() {
        follow()
        compose.launchApp(favorites = favorites)
        openTab("Search")
        compose.waitUntil(5_000L) { compose.onAllNodes(hasText("VANGEN", substring = true)).fetchSemanticsNodes().isNotEmpty() }
        capture("search")
    }

    @Test
    fun settings() {
        compose.launchApp()
        compose.onNodeWithContentDescription("Settings").performClick()
        capture("settings")
    }
}
