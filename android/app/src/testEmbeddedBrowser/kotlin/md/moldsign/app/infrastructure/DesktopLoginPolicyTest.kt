package md.moldsign.app.infrastructure

import md.moldsign.app.infrastructure.DesktopLoginPolicy.Step
import org.junit.Assert.assertEquals
import org.junit.Test

class DesktopLoginPolicyTest {
    private val posted = "https://mpass.gov.md/login/saml"
    private val list = "https://mpass.gov.md/login"
    private val card = "https://mpass.gov.md/moldsign/login?authenticationType=IdCard"
    private val portal = "https://evms.md/"

    @Test
    fun onlyTheSignInServicesListOfMethodsIsADesktopPage() {
        assertEquals("mpass.gov.md", DesktopLoginPolicy.methodList(posted))
        assertEquals("mpass.gov.md", DesktopLoginPolicy.methodList("https://MPASS.gov.md/login/?lang=ru"))
        assertEquals("testmpass.gov.md", DesktopLoginPolicy.methodList("https://testmpass.gov.md/login"))
        for (other in listOf(card, portal, "https://mpass.gov.md/", "https://mpass.gov.md/login/cancel",
            "https://mpass.gov.md/password/login", "http://mpass.gov.md/login", "https://mpass.gov.md.example.com/login",
            "https://example.com/login", "https://mpass.gov.md:8443/login", "https://user@mpass.gov.md/login", "about:blank", "", "not an address")) {
            assertEquals(other, null, DesktopLoginPolicy.methodList(other))
        }
    }

    @Test
    fun aPortalsPostToTheSignInServiceIsAnsweredOnceMoreAsADesktopPageAndThenTheWebViewIsItselfAgain() {
        val policy = DesktopLoginPolicy()
        policy.started(portal); assertEquals(Step.None, policy.finished(portal))
        policy.started(posted)
        assertEquals(Step.RequestDesktop(posted), policy.finished(posted))
        // MPass answers the GET with a redirect to its list.
        policy.started(list)
        assertEquals(Step.RestoreStock, policy.finished(list))
        // The card page and the way back to the portal go out as the web view itself.
        policy.started(card); assertEquals(Step.None, policy.finished(card))
        policy.started(portal); assertEquals(Step.None, policy.finished(portal))
    }

    @Test
    fun thePageThatWasThereMayReportAgainBeforeTheDesktopPageStarts() {
        val policy = DesktopLoginPolicy()
        policy.started(posted)
        assertEquals(Step.RequestDesktop(posted), policy.finished(posted))
        assertEquals(Step.None, policy.finished(posted))
        policy.started(list)
        assertEquals(Step.RestoreStock, policy.finished(list))
    }

    @Test
    fun theListIsAskedForOncePerVisitSoAReloadByTheWebViewCannotLoop() {
        val policy = DesktopLoginPolicy()
        policy.started(list)
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
        policy.started(list)
        assertEquals(Step.RestoreStock, policy.finished(list))
        // Should turning the mode off make the web view load the page again, it stays as it comes.
        policy.started(list)
        assertEquals(Step.None, policy.finished(list))
    }

    @Test
    fun comingBackToTheListFromAnotherPageAsksForTheDesktopPageAgain() {
        val policy = DesktopLoginPolicy()
        policy.started(list); policy.finished(list); policy.started(list); policy.finished(list)
        policy.started(card); assertEquals(Step.None, policy.finished(card))
        policy.started(list)
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
    }

    @Test
    fun goingSomewhereElseWhileTheDesktopPageIsOnItsWayTurnsTheModeOff() {
        val policy = DesktopLoginPolicy()
        policy.started(list)
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
        assertEquals(Step.RestoreStock, policy.userNavigated())
        assertEquals(Step.None, policy.userNavigated())
        policy.started(portal); assertEquals(Step.None, policy.finished(portal))
    }

    @Test
    fun selectingAUsableNativeTokenRefreshesOnlyAnAlreadyRenderedGenuineMethodListOnce() {
        val policy = DesktopLoginPolicy()
        assertEquals(Step.None, policy.tokenAvailabilityChanged(list, false))
        policy.started(list)
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
        policy.started(list)
        assertEquals(Step.RestoreStock, policy.finished(list))
        assertEquals(Step.RequestDesktop(list), policy.tokenAvailabilityChanged(list, true))
        assertEquals(Step.None, policy.tokenAvailabilityChanged(list, true))
        policy.started(list)
        assertEquals(Step.RestoreStock, policy.finished(list))
        assertEquals(Step.None, policy.finished(list))
        assertEquals(Step.None, policy.tokenAvailabilityChanged(portal, false))
        assertEquals(Step.None, policy.tokenAvailabilityChanged(portal, true))
    }

    @Test
    fun aTokenConnectedWhileTheMethodListIsLoadingDoesNotCreateAnotherRequestOrAUserAction() {
        val policy = DesktopLoginPolicy()
        policy.started(list)
        assertEquals(Step.None, policy.tokenAvailabilityChanged(list, true))
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
        policy.started(list)
        assertEquals(Step.None, policy.tokenAvailabilityChanged(list, true))
        assertEquals(Step.RestoreStock, policy.finished(list))
        assertEquals(Step.None, policy.tokenAvailabilityChanged(list, true))
        assertEquals(Step.None, policy.finished("https://mpass.gov.md/moldsign/login?authenticationType=MoldSign"))
    }

    @Test
    fun reloadingTheListByHandAsksForTheDesktopPageAgain() {
        val policy = DesktopLoginPolicy()
        policy.started(list); policy.finished(list); policy.started(list); policy.finished(list)
        assertEquals(Step.None, policy.userNavigated())
        policy.started(list)
        assertEquals(Step.RequestDesktop(list), policy.finished(list))
    }
}
