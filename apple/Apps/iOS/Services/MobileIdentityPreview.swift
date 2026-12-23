import Foundation
import Observation

/// The same document may come from the current physical read or from Keychain.
/// Only the former is a draft the user can finish saving after switching apps.
enum MobileIdentityResult {
    typealias Copy = MobileIdentityVault.Copy
    case empty, chip(Copy), saved(Copy), unlocking(String), locked(String)

    var copy: Copy? {
        switch self {
        case .chip(let copy), .saved(let copy): copy
        default: nil
        }
    }

    enum Page { case entry, list, review, savedCard }

    /// A signing certificate alone does not make a fresh scan a saved copy.
    /// The same result moves from review to saved when its exact account is persisted.
    func page(accounts: [String], adding: Bool) -> Page {
        if let copy { return accounts.contains(copy.account) ? .savedCard : .review }
        return !accounts.isEmpty && !adding ? .list : .entry
    }

    var fromSaved: Bool {
        if case .saved = self { return true }
        return false
    }

    mutating func background() {
        switch self {
        case .saved(let copy): self = .locked(copy.account)
        case .unlocking(let account): self = .locked(account)
        case .empty, .chip, .locked: break
        }
    }

    /// Only resume the original selection, once. Face ID itself can cause
    /// an inactive/active transition without actually backgrounding the app.
    mutating func takeLockedAccount(in accounts: [String]) -> String? {
        guard case .locked(let account) = self else { return nil }
        self = .empty
        return accounts.contains(account) ? account : nil
    }
}

/// Pick from opaque Keychain accounts only. v1 used a certificate fingerprint
/// as the account. v2 copies predating card registration have no binding until
/// another verified read of that exact document. Never infer a permanent link.
struct MobileIdentityIndex {
    let links: [String: String]
    let known: Set<String>

    init(_ links: [String: String] = [:], certificates: [Data] = []) {
        self.links = links
        known = Set(certificates.map { MobileIdentityVault.account(for: $0) })
    }

    private init(links: [String: String], known: Set<String>) {
        self.links = links
        self.known = known
    }

    func retaining(_ accounts: [String]) -> Self {
        Self(links: Dictionary(uniqueKeysWithValues: Set(accounts).map { ($0, links[$0] ?? "") }), known: known)
    }

    var accounts: [String] { links.keys.sorted() }

    /// A fresh scan remains a draft. Only a copy already present under
    /// its document key or original certificate key needs immediate repair.
    func containsDocument(_ copy: MobileIdentityVault.Copy) -> Bool {
        links[copy.account] != nil || copy.certificateReference.map { links[$0] != nil } == true
    }

    func confirmsSave(_ copy: MobileIdentityVault.Copy) -> Bool {
        guard let der = copy.certificateDER else { return links[copy.account] != nil }
        return copy.certificateReference != nil && confirmsLink(account: copy.account, certificate: der)
    }

    /// A possible legacy match for unlocking is insufficient proof of a saved association.
    func confirmsLink(account: String, certificate: Data) -> Bool {
        let reference = MobileIdentityVault.account(for: certificate)
        return known.contains(reference) && matches(account, reference: reference)
    }

    private func matches(_ account: String, reference: String) -> Bool {
        guard let link = links[account] else { return false }
        return (account == reference && (link.isEmpty || link == reference))
            || (link == reference && !known.contains(account))
    }

    func candidates(for certificate: Data?) -> [String] {
        guard let certificate else { return accounts }
        let reference = MobileIdentityVault.account(for: certificate)
        let exact = accounts.filter { matches($0, reference: reference) }
        if !exact.isEmpty { return exact }
        // A legacy document may be explicitly unlocked for a holder check,
        // but a confirmed binding to another card must never be borrowed.
        return accounts.filter { links[$0] == "" && !known.contains($0) }
    }
}

/// One foreground scene's unlocked copy. No link to the PIN, NFC transport or signing pipeline.
/// The automatic request is attempted once. Cancelling Face ID must not make it appear again.
@MainActor @Observable
final class MobileIdentityPreview {
    typealias Copy = MobileIdentityVault.Copy
    private(set) var copy: Copy?
    private(set) var index = MobileIdentityIndex()
    var accounts: [String] { index.accounts }
    // An unchecked index must not briefly offer setup to returning cardholders.
    private(set) var checkedAccounts = false
    private(set) var unlocking = false
    @ObservationIgnored private var automaticAttempted = false
    @ObservationIgnored private var operation: Task<Void, Never>?

    func refresh(_ saved: [String]) {
        refresh(index.retaining(saved))
    }

    func refresh(_ saved: MobileIdentityIndex) {
        index = saved
        checkedAccounts = true
        if let copy, saved.links[copy.account] == nil { self.copy = nil }
    }

    func show(_ result: Copy, accounts saved: [String]) {
        cancel()
        automaticAttempted = true
        refresh(saved)
        if saved.contains(result.account) { copy = result }
    }

    /// A certificate with a missing or different holder cannot borrow another card's portrait.
    func matching(requiresHolder: Bool, holder: String?, certificate: Data? = nil) -> Copy? {
        guard let copy else { return nil }
        if let certificate {
            guard index.candidates(for: certificate).contains(copy.account),
                  copy.certificateDER == nil || copy.certificateDER == certificate else { return nil }
        }
        guard requiresHolder else { return copy }
        guard let holder, !holder.isEmpty, copy.document.personalNumber == holder else { return nil }
        return copy
    }

    func check(saved: [String], load: @escaping @MainActor (String) async throws -> Copy?) {
        refresh(saved)
        check(index, certificate: nil, load: load)
    }

    func check(_ saved: MobileIdentityIndex, certificate: Data?,
               load: @escaping @MainActor (String) async throws -> Copy?) {
        refresh(saved)
        let candidates = saved.candidates(for: certificate)
        guard !automaticAttempted, !unlocking, copy == nil, candidates.count == 1,
              let account = candidates.first else { return }
        automaticAttempted = true
        unlocking = true
        operation = Task { @MainActor [weak self] in
            let result = try? await load(account)
            guard let self, !Task.isCancelled else { return }
            self.operation = nil
            self.unlocking = false
            guard self.index.candidates(for: certificate) == [account], result?.account == account else { return }
            self.copy = result
        }
    }

    func cancel() {
        operation?.cancel()
        operation = nil
        unlocking = false
    }

    /// Closing a computer's request must not trigger a second, unrelated Face ID prompt.
    func suppressAutomaticUnlock() {
        cancel()
        automaticAttempted = true
    }

    func clear() {
        cancel()
        copy = nil
        index = MobileIdentityIndex()
        checkedAccounts = false
        automaticAttempted = false
    }
}
