using System.Text.Json;
using MoldSign.Core;

namespace MoldSign.Core.Tests;

/// <summary>Shared synthetic contract vectors; never opens a provider or card.</summary>
public sealed class TokenPinManagementTests
{
    private static JsonDocument Spec() => JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "token-pin-change.json")));
    private static string Id<T>(T value) where T : Enum => char.ToLowerInvariant(value.ToString()[0]) + value.ToString()[1..];
    private static T EnumValue<T>(string value) where T : struct, Enum => Enum.Parse<T>(value, true);
    private sealed class Fixture(JsonElement basis, JsonElement patch = default)
    {
        private JsonElement Value(string key)
        {
            if (patch.ValueKind == JsonValueKind.Object && patch.TryGetProperty(key, out var found)) return found;
            var value = basis;
            foreach (var part in key.Split('.'))
            {
                if (value.ValueKind != JsonValueKind.Object || !value.TryGetProperty(part, out var child)) return default;
                value = child;
            }
            return value;
        }
        private string String(string key) => Value(key).ValueKind == JsonValueKind.String ? Value(key).GetString()! : "";
        private int? Int(string key) => Value(key).ValueKind == JsonValueKind.Number ? Value(key).GetInt32() : null;
        private bool Bool(string key) => Value(key).ValueKind == JsonValueKind.True;
        public TokenPinChangeTarget Target => new(String("target.profile") switch
            { "epass2003-cos400818" => TokenPinChangeProfile.EPass400818, "epass2003-cos403018" => TokenPinChangeProfile.EPass403018, "idprime-md940" => TokenPinChangeProfile.Md940, _ => TokenPinChangeProfile.Unsupported },
            EnumValue<TokenPinChangeRole>(String("target.role")), EnumValue<TokenPinChangeTransport>(String("target.transport")),
            String("target.reader"), String("target.insertion"), String("target.certificateSHA256"), String("target.keyBinding"), String("target.deviceBinding"));
        public TokenPinPolicy Policy => new(Int("policy.currentMinimum")!.Value, Int("policy.currentMaximum")!.Value,
            Int("policy.newMinimum")!.Value, Int("policy.newMaximum")!.Value, EnumValue<TokenPinAlphabet>(String("policy.currentAlphabet")),
            EnumValue<TokenPinAlphabet>(String("policy.newAlphabet")), Int("policy.storedLength")!.Value);
        public TokenPinRetries Retries => new(EnumValue<TokenPinCounterMeaning>(String("retries.meaning")), Int("retries.value"), Int("retries.maximum"), Bool("retries.low"));
        public TokenPinChangeEvidence Evidence
        {
            get
            {
                var method = Value("evidence.modeIndependentMethod");
                TokenPinModeIndependentMethod? independent = method.ValueKind == JsonValueKind.Object ? new(
                    method.GetProperty("methodID").GetString()!, method.GetProperty("evidenceID").GetString()!,
                    method.GetProperty("affectsOnlyUser").GetBoolean(), method.GetProperty("preservesModeAndPolicies").GetBoolean()) : null;
                return new(String("evidence.policyID"), String("evidence.methodID"), String("evidence.statusID"), Bool("evidence.nonConsumingStatus"),
                    EnumValue<TokenPinMaximumPreservation>(String("evidence.maximumPreservation")), independent);
            }
        }
        public TokenPinAffectedScope Scope => new(EnumValue<TokenPinScopeKind>(String("scope.kind")), String("scope.deviceBinding"),
            Value("scope.accountIDs").EnumerateArray().Select(x => x.GetString()!), String("scope.evidenceID"), Bool("scope.broaderInvalidationConsented"));
        public string[] Issues => TokenPinChangeContract.Assess(Target, Policy, Retries, Evidence, EnumValue<TokenPinLinkMode>(String("mode")), Scope).Select(Id).ToArray();
    }
    private static Fixture Build(JsonElement root, JsonElement row = default) => new(root.GetProperty("baselines").GetProperty(
        row.ValueKind == JsonValueKind.Object && row.TryGetProperty("base", out var name) ? name.GetString()! : "epass"),
        row.ValueKind == JsonValueKind.Object && row.TryGetProperty("patch", out var patch) ? patch : default);
    private static Fixture Patched(JsonElement root, string key, object value)
    {
        using var patch = JsonDocument.Parse(JsonSerializer.Serialize(new Dictionary<string, object> { [key] = value }));
        return new Fixture(root.GetProperty("baselines").GetProperty("epass"), patch.RootElement.Clone());
    }

    [Fact] public void SharedEvidenceAndScopeVectorsNeverEnableProduction()
    {
        using var spec = Spec(); var root = spec.RootElement;
        var rows = root.GetProperty("assessments");
        Assert.True(rows.GetArrayLength() > 40);
        foreach (var row in rows.EnumerateArray())
        {
            Assert.Equal(row.GetProperty("expectedIssues").EnumerateArray().Select(x => x.GetString()!), Build(root, row).Issues);
            Assert.False(new TokenPinChangeCapability().IsAvailable);
        }
        Assert.False(root.GetProperty("productionAvailable").GetBoolean());
        Assert.Equal("notImplemented", new TokenPinChangeCapability().Reason);
        Assert.Equal(7, Build(root).Retries.Maximum);
    }
    [Fact] public void SharedInputVectorsDoNotNormalizeValues()
    {
        using var spec = Spec(); var root = spec.RootElement;
        var applicationPolicy = root.GetProperty("applicationNewPINPolicy");
        Assert.Equal(8, applicationPolicy.GetProperty("minimum").GetInt32());
        Assert.Equal("digits", applicationPolicy.GetProperty("alphabet").GetString());
        Assert.Equal("newUSBHolderPINsOnly", applicationPolicy.GetProperty("scope").GetString());
        foreach (var row in root.GetProperty("inputs").EnumerateArray())
        {
            var result = TokenPinChangeContract.Validate(row.GetProperty("current").GetString()!, row.GetProperty("new").GetString()!,
                row.GetProperty("confirmation").GetString()!, Build(root, row).Policy);
            Assert.Equal(row.GetProperty("expectedIssue").GetString(), result is null ? null : Id(result.Value));
        }
    }
    [Fact] public void ApplicationNewPinRulePreservesIssuerPolicyAndExistingCurrentValues()
    {
        using var spec = Spec();
        var row = JsonSerializer.SerializeToElement(new { patch = new Dictionary<string, object>
            { ["policy.newMinimum"] = 4, ["policy.newMaximum"] = 12 } });
        var f = Build(spec.RootElement, row); var policy = f.Policy;
        Assert.Empty(f.Issues);
        Assert.Null(TokenPinChangeContract.Validate("Ab12", "24680246", "24680246", policy));
        Assert.Equal(TokenPinInputIssue.NewFormat, TokenPinChangeContract.Validate("Ab12", "2468024", "2468024", policy));
        Assert.Equal(TokenPinInputIssue.CurrentFormat, TokenPinChangeContract.Validate("Ab1", "24680246", "24680246", policy));
        Assert.Equal(4, policy.NewMinimum);
        Assert.Equal(12, policy.NewMaximum);
        Assert.Equal(TokenPinAlphabet.PrintableAscii, policy.CurrentAlphabet);
        Assert.Equal(7, f.Retries.Maximum);
        Assert.False(new TokenPinChangeCapability().IsAvailable);
    }
    [Fact] public void SharedOutcomeVectorsKeepDispatchUncertaintyAndConfirmedSuccess()
    {
        using var spec = Spec();
        foreach (var row in spec.RootElement.GetProperty("outcomes").EnumerateArray())
        {
            var expected = row.GetProperty("expected");
            var result = TokenPinChangeContract.Classify(EnumValue<TokenPinChangeStage>(row.GetProperty("stage").GetString()!),
                EnumValue<TokenPinChangeReply>(row.GetProperty("reply").GetString()!), row.GetProperty("trusted").GetBoolean(),
                row.GetProperty("refusalProvesNoMutation").GetBoolean(), row.GetProperty("remaining").ValueKind == JsonValueKind.Number ? row.GetProperty("remaining").GetInt32() : null,
                row.GetProperty("postcheckUnavailable").GetBoolean());
            Assert.Equal(expected.GetProperty("kind").GetString(), Id(result.Kind));
            Assert.Equal(expected.GetProperty("remaining").ValueKind == JsonValueKind.Number ? expected.GetProperty("remaining").GetInt32() : (int?)null, result.Remaining);
            Assert.Equal(expected.GetProperty("mayHaveChanged").GetBoolean(), result.MayHaveChanged);
            Assert.Equal(expected.GetProperty("vaultImpact").GetString(), Id(result.VaultImpact));
        }
    }
    [Fact] public void EveryBindingAndEvidenceRevisionMustMatch()
    {
        using var spec = Spec(); var root = spec.RootElement; var f = Build(root);
        var prepared = new TokenPinChangePreparation(f.Target, f.Policy, "fixture-revision-1");
        Assert.True(prepared.MatchesFresh(f.Target, f.Policy, "fixture-revision-1"));
        foreach (var pair in new Dictionary<string, object> { ["reader"] = "other", ["insertion"] = "other", ["certificateSHA256"] = new string('b', 64),
            ["keyBinding"] = "other", ["deviceBinding"] = "other", ["role"] = "signature", ["profile"] = "unsupported", ["transport"] = "phone" })
            Assert.False(prepared.MatchesFresh(Patched(root, "target." + pair.Key, pair.Value).Target, f.Policy, "fixture-revision-1"));
        Assert.False(prepared.MatchesFresh(f.Target, f.Policy with { NewMinimum = 9 }, "fixture-revision-1"));
        Assert.False(prepared.MatchesFresh(f.Target, f.Policy, "fixture-revision-2"));
        Assert.False(new TokenPinChangePreparation(f.Target, f.Policy, " ").MatchesFresh(f.Target, f.Policy, " "));
    }
    [Fact] public void CancellationAndUntrustedRepliesCannotUndoDispatchOrConfirmation()
    {
        foreach (var reply in new[] { TokenPinChangeReply.None, TokenPinChangeReply.Cancelled, TokenPinChangeReply.TransportFailure, TokenPinChangeReply.Malformed, TokenPinChangeReply.OtherRefusal })
            foreach (var trusted in new[] { false, true })
            {
                Assert.Equal(TokenPinChangeResultKind.ChangeOutcomeUnknown, TokenPinChangeContract.Classify(TokenPinChangeStage.ChangeDispatched, reply, trusted, refusalProvesNoMutation: true).Kind);
                Assert.Equal(TokenPinChangeResultKind.Changed, TokenPinChangeContract.Classify(TokenPinChangeStage.ChangeConfirmed, reply, trusted).Kind);
            }
    }
    [Fact] public void ScopeCopiesAccountsAndDefaultEvidenceCannotQualify()
    {
        using var spec = Spec(); var f = Build(spec.RootElement);
        var accounts = f.Scope.AccountIds.ToList();
        var scope = new TokenPinAffectedScope(TokenPinScopeKind.ExactDeviceRole, "fixture-device", accounts, "fixture");
        accounts.Clear();
        Assert.Single(scope.AccountIds);
        Assert.Throws<NotSupportedException>(() => ((IList<string>)scope.AccountIds).Clear());
        var issues = TokenPinChangeContract.Assess(f.Target, f.Policy, new(), new(), TokenPinLinkMode.NotApplicable, new());
        Assert.Contains(TokenPinChangeIssue.RetryMetadataUnsafe, issues);
        Assert.Contains(TokenPinChangeIssue.MaximumPreservationUnproven, issues);
        Assert.Contains(TokenPinChangeIssue.AffectedScopeUnproven, issues);
    }
    [Fact] public void UndefinedClrEnumValuesCannotQualifyOrConcealMutationUncertainty()
    {
        using var spec = Spec();
        var row = JsonSerializer.SerializeToElement(new { @base = "md940" });
        var f = Build(spec.RootElement, row);
        var evidence = f.Evidence with { MaximumPreservation = (TokenPinMaximumPreservation)255 };
        Assert.Contains(TokenPinChangeIssue.MaximumPreservationUnproven,
            TokenPinChangeContract.Assess(f.Target, f.Policy, f.Retries, evidence, TokenPinLinkMode.Unlinked, f.Scope));
        evidence = f.Evidence with { ModeIndependentMethod = new(f.Evidence.MethodId, "synthetic-method-proof", true, true) };
        Assert.Contains(TokenPinChangeIssue.ModeScopeUnproven,
            TokenPinChangeContract.Assess(f.Target, f.Policy, f.Retries, evidence, (TokenPinLinkMode)255, f.Scope));
        var result = TokenPinChangeContract.Classify((TokenPinChangeStage)255, TokenPinChangeReply.Cancelled, trusted: true);
        Assert.Equal(TokenPinChangeResultKind.ChangeOutcomeUnknown, result.Kind);
        Assert.True(result.MayHaveChanged);
        Assert.Equal(TokenPinVaultImpact.InvalidateAffected, result.VaultImpact);
    }
}
