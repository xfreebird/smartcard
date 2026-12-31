import XCTest
@testable import MoldSignKit

final class TokenPINManagementTests: XCTestCase {
    private func spec() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
            VectorTests.repoRoot.appendingPathComponent("spec/vectors/token-pin-change.json"))) as? [String: Any])
    }

    private struct Fixture {
        let base: [String: Any]
        let patch: [String: Any]
        func value(_ key: String) -> Any {
            if let value = patch[key] { return value }
            return key.split(separator: ".").reduce(base as Any) { value, part in
                (value as? [String: Any])?[String(part)] ?? NSNull()
            }
        }
        func string(_ key: String) -> String { value(key) as? String ?? "" }
        func integer(_ key: String) -> Int? { value(key) as? Int }
        func boolean(_ key: String) -> Bool { value(key) as? Bool ?? false }
        var target: TokenPINChangeTarget {
            .init(profile: TokenPINChangeProfile(rawValue: string("target.profile"))!,
                  role: TokenPINChangeRole(rawValue: string("target.role"))!,
                  transport: TokenPINChangeTransport(rawValue: string("target.transport"))!,
                  reader: string("target.reader"), insertion: string("target.insertion"),
                  certificateSHA256: string("target.certificateSHA256"), keyBinding: string("target.keyBinding"),
                  deviceBinding: string("target.deviceBinding"))
        }
        var policy: TokenPINPolicy {
            .init(currentMinimum: integer("policy.currentMinimum")!, currentMaximum: integer("policy.currentMaximum")!,
                  newMinimum: integer("policy.newMinimum")!, newMaximum: integer("policy.newMaximum")!,
                  currentAlphabet: TokenPINAlphabet(rawValue: string("policy.currentAlphabet"))!,
                  newAlphabet: TokenPINAlphabet(rawValue: string("policy.newAlphabet"))!, storedLength: integer("policy.storedLength")!)
        }
        var retries: TokenPINRetries {
            .init(meaning: TokenPINCounterMeaning(rawValue: string("retries.meaning"))!,
                  value: integer("retries.value"), maximum: integer("retries.maximum"), low: boolean("retries.low"))
        }
        var evidence: TokenPINChangeEvidence {
            let method = value("evidence.modeIndependentMethod") as? [String: Any]
            let independent = method.map {
                TokenPINModeIndependentMethod(methodID: $0["methodID"] as? String ?? "", evidenceID: $0["evidenceID"] as? String ?? "",
                    affectsOnlyUser: $0["affectsOnlyUser"] as? Bool ?? false, preservesModeAndPolicies: $0["preservesModeAndPolicies"] as? Bool ?? false)
            }
            return .init(policyID: string("evidence.policyID"), methodID: string("evidence.methodID"),
                statusID: string("evidence.statusID"), nonConsumingStatus: boolean("evidence.nonConsumingStatus"),
                maximumPreservation: TokenPINMaximumPreservation(rawValue: string("evidence.maximumPreservation"))!,
                modeIndependentMethod: independent)
        }
        var scope: TokenPINAffectedScope {
            .init(kind: TokenPINScopeKind(rawValue: string("scope.kind"))!, deviceBinding: string("scope.deviceBinding"),
                accountIDs: Set(value("scope.accountIDs") as? [String] ?? []), evidenceID: string("scope.evidenceID"),
                broaderInvalidationConsented: boolean("scope.broaderInvalidationConsented"))
        }
        var issues: [String] {
            TokenPINChangeContract.assess(target: target, policy: policy, retries: retries, evidence: evidence,
                mode: TokenPINLinkMode(rawValue: string("mode"))!, scope: scope).map(\.rawValue)
        }
    }

    private func fixture(_ root: [String: Any], _ row: [String: Any]) throws -> Fixture {
        let bases = try XCTUnwrap(root["baselines"] as? [String: [String: Any]])
        return Fixture(base: try XCTUnwrap(bases[row["base"] as? String ?? "epass"]), patch: row["patch"] as? [String: Any] ?? [:])
    }

    func testSharedEvidenceAndScopeVectorsNeverEnableProduction() throws {
        let root = try spec()
        let rows = try XCTUnwrap(root["assessments"] as? [[String: Any]])
        XCTAssertGreaterThan(rows.count, 40)
        for row in rows {
            let f = try fixture(root, row)
            XCTAssertEqual(f.issues, row["expectedIssues"] as? [String], row["id"] as? String ?? "")
            XCTAssertFalse(TokenPINChangeCapability().isAvailable, "Consistent synthetic evidence is not feature enablement")
        }
        XCTAssertEqual(root["productionAvailable"] as? Bool, false)
        XCTAssertEqual(TokenPINChangeCapability().reason, "notImplemented")
        XCTAssertEqual(try fixture(root, ["base": "epass"]).retries.maximum, 7, "A non-default maximum must not be replaced")
    }

    func testSharedInputVectorsAreLocalAndDoNotNormalizeValues() throws {
        let root = try spec()
        let applicationPolicy = try XCTUnwrap(root["applicationNewPINPolicy"] as? [String: Any])
        XCTAssertEqual(applicationPolicy["minimum"] as? Int, 8)
        XCTAssertEqual(applicationPolicy["alphabet"] as? String, "digits")
        XCTAssertEqual(applicationPolicy["scope"] as? String, "newUSBHolderPINsOnly")
        for row in try XCTUnwrap(root["inputs"] as? [[String: Any]]) {
            let f = try fixture(root, row)
            let result = TokenPINChangeContract.validate(current: try XCTUnwrap(row["current"] as? String),
                new: try XCTUnwrap(row["new"] as? String), confirmation: try XCTUnwrap(row["confirmation"] as? String), policy: f.policy)
            XCTAssertEqual(result?.rawValue, row["expectedIssue"] as? String, row["id"] as? String ?? "")
        }
    }

    func testApplicationNewPINRulePreservesIssuerPolicyAndExistingCurrentValues() throws {
        let f = try fixture(try spec(), ["patch": ["policy.newMinimum": 4, "policy.newMaximum": 12]])
        let policy = f.policy
        XCTAssertTrue(f.issues.isEmpty)
        XCTAssertNil(TokenPINChangeContract.validate(current: "Ab12", new: "24680246", confirmation: "24680246", policy: policy))
        XCTAssertEqual(TokenPINChangeContract.validate(current: "Ab12", new: "2468024", confirmation: "2468024", policy: policy), .newFormat)
        XCTAssertEqual(TokenPINChangeContract.validate(current: "Ab1", new: "24680246", confirmation: "24680246", policy: policy), .currentFormat)
        XCTAssertEqual(policy.newMinimum, 4)
        XCTAssertEqual(policy.newMaximum, 12)
        XCTAssertEqual(policy.currentAlphabet, .printableASCII)
        XCTAssertEqual(f.retries.maximum, 7)
        XCTAssertFalse(TokenPINChangeCapability().isAvailable)
    }

    func testSharedOutcomeVectorsKeepDispatchUncertaintyAndConfirmedSuccess() throws {
        for row in try XCTUnwrap(try spec()["outcomes"] as? [[String: Any]]) {
            let expected = try XCTUnwrap(row["expected"] as? [String: Any])
            let result = TokenPINChangeContract.classify(stage: TokenPINChangeStage(rawValue: row["stage"] as! String)!,
                reply: TokenPINChangeReply(rawValue: row["reply"] as! String)!, trusted: row["trusted"] as? Bool ?? false,
                refusalProvesNoMutation: row["refusalProvesNoMutation"] as? Bool ?? false, remaining: row["remaining"] as? Int,
                postcheckUnavailable: row["postcheckUnavailable"] as? Bool ?? false)
            let label = row["id"] as? String ?? ""
            XCTAssertEqual(result.kind.rawValue, expected["kind"] as? String, label)
            XCTAssertEqual(result.remaining, expected["remaining"] as? Int, label)
            XCTAssertEqual(result.mayHaveChanged, expected["mayHaveChanged"] as? Bool, label)
            XCTAssertEqual(result.vaultImpact.rawValue, expected["vaultImpact"] as? String, label)
        }
    }

    func testEveryBindingAndEvidenceRevisionMustMatchBeforeAnyFutureAdapter() throws {
        let root = try spec(), f = try fixture(root, [:])
        let prepared = TokenPINChangePreparation(target: f.target, policy: f.policy, evidenceRevision: "fixture-revision-1")
        XCTAssertTrue(prepared.matchesFresh(target: f.target, policy: f.policy, evidenceRevision: "fixture-revision-1"))
        for (key, value) in ["reader": "other", "insertion": "other", "certificateSHA256": String(repeating: "b", count: 64),
                             "keyBinding": "other", "deviceBinding": "other", "role": "signature", "profile": "unsupported", "transport": "phone"] {
            let other = try fixture(root, ["patch": ["target." + key: value]])
            XCTAssertFalse(prepared.matchesFresh(target: other.target, policy: f.policy, evidenceRevision: "fixture-revision-1"), key)
        }
        let changedPolicy = try fixture(root, ["patch": ["policy.newMinimum": 9]])
        XCTAssertFalse(prepared.matchesFresh(target: f.target, policy: changedPolicy.policy, evidenceRevision: "fixture-revision-1"))
        XCTAssertFalse(prepared.matchesFresh(target: f.target, policy: f.policy, evidenceRevision: "fixture-revision-2"))
        XCTAssertFalse(TokenPINChangePreparation(target: f.target, policy: f.policy, evidenceRevision: " ").matchesFresh(
            target: f.target, policy: f.policy, evidenceRevision: " "))
    }

    func testUntrustedRepliesAndCancellationCannotUndoDispatchedOrConfirmedChanges() {
        for reply in [TokenPINChangeReply.none, .cancelled, .transportFailure, .malformed, .otherRefusal] {
            for trusted in [false, true] {
                XCTAssertEqual(TokenPINChangeContract.classify(stage: .changeDispatched, reply: reply, trusted: trusted,
                    refusalProvesNoMutation: true).kind, .changeOutcomeUnknown)
                XCTAssertEqual(TokenPINChangeContract.classify(stage: .changeConfirmed, reply: reply, trusted: trusted).kind, .changed)
            }
        }
    }

    func testScopeHasValueSemanticsAndDefaultEvidenceCannotQualify() throws {
        let f = try fixture(try spec(), [:])
        var accounts = f.scope.accountIDs
        let scope = TokenPINAffectedScope(kind: .exactDeviceRole, deviceBinding: "fixture-device", accountIDs: accounts, evidenceID: "fixture")
        accounts.removeAll()
        XCTAssertEqual(scope.accountIDs.count, 1)
        let issues = TokenPINChangeContract.assess(target: f.target, policy: f.policy, retries: .init(),
            evidence: .init(), mode: .notApplicable, scope: .init())
        XCTAssertTrue(issues.contains(.retryMetadataUnsafe) && issues.contains(.maximumPreservationUnproven) && issues.contains(.affectedScopeUnproven))
    }
}
