import Foundation

/// Authority is captured before asking for a PIN. Deleting all credentials also revokes
/// pending new accounts that have never had a stored value.
struct PINPersistenceAuthority {
    struct Grant: Equatable {
        let account: String?
        fileprivate let epoch: UInt64
        fileprivate let revision: UInt64
        fileprivate let unidentifiedRevisions: [String: UInt64]
    }

    private var epoch: UInt64 = 0
    private var revisions: [String: UInt64] = [:]

    func capture(account: String?) -> Grant {
        Grant(account: account, epoch: epoch, revision: account.map { revisions[$0, default: 0] } ?? 0,
              unidentifiedRevisions: account == nil ? revisions : [:])
    }

    func permits(_ grant: Grant, account: String?) -> Bool {
        guard grant.epoch == epoch, grant.account == nil || grant.account == account else { return false }
        let expected = grant.account == nil ? account.map { grant.unidentifiedRevisions[$0, default: 0] } ?? 0 : grant.revision
        return (account.map { revisions[$0, default: 0] } ?? 0) == expected
    }

    mutating func revoke(account: String) { revisions[account, default: 0] &+= 1 }
    mutating func revokeAll() { epoch &+= 1 }
}
