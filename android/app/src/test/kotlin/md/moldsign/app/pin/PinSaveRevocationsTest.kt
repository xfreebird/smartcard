package md.moldsign.app.pin

import org.junit.Assert.*
import org.junit.Test

class PinSaveRevocationsTest {
    @Test fun aLateBiometricResultCannotRestoreADeletedAccountOrAnotherRole() {
        val revocations = PinSaveRevocations()
        val user = "token-v1:idprime:user:certificate"
        val signature = "token-v1:idprime:signature:certificate"
        val beforeBiometrics = revocations.authorize()
        revocations.revoke(user)
        assertFalse(beforeBiometrics(user))
        assertTrue(beforeBiometrics(signature))
        val explicitNewApproval = revocations.authorize()
        assertTrue(explicitNewApproval(user))
        assertTrue(explicitNewApproval(signature))
        // Finishing a queued deletion also revokes approvals captured before its completion.
        revocations.revoke(user)
        assertFalse(explicitNewApproval(user))
        assertTrue(explicitNewApproval(signature))
    }

    @Test fun deletingTheVaultRevokesEveryExistingApprovalAndAllowsALaterExplicitSave() {
        val revocations = PinSaveRevocations()
        val accounts = listOf("eid", "token-v1:epass2003:user:certificate", "token-v1:idprime:signature:certificate")
        val before = revocations.authorize()
        revocations.revokeAll()
        accounts.forEach { assertFalse(before(it)) }
        val whileDeleting = revocations.authorize()
        revocations.revokeAll()
        accounts.forEach { assertFalse(whileDeleting(it)) }
        val after = revocations.authorize()
        accounts.forEach { assertTrue(after(it)) }
    }
}
