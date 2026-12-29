namespace MoldSign.Core;

/// <summary>Pure review contract. No token PIN-change adapter is implemented or enabled.</summary>
public sealed class TokenPinChangeCapability
{
    public bool IsAvailable => false;
    public string Reason => "notImplemented";
}

public enum TokenPinChangeProfile { EPass400818, Md940, Unsupported }
public enum TokenPinChangeRole { User, Signature, Administrator, Unknown }
public enum TokenPinChangeTransport { LocalReader, Nfc, Phone, Bridge, Mcp, Unattended, Shortcut }
public enum TokenPinLinkMode { NotApplicable, Unlinked, Linked, Unknown }
public enum TokenPinAlphabet { Digits, PrintableAscii, Unknown }
public enum TokenPinCounterMeaning { Remaining, AttemptsUsed, Unknown }
public enum TokenPinMaximumPreservation { Unknown, MethodContract, AuthoritativeMaximum }
public enum TokenPinScopeKind { ExactDeviceRole, ConsentedBroader, Ambiguous }

public sealed record TokenPinChangeTarget(TokenPinChangeProfile Profile, TokenPinChangeRole Role,
    TokenPinChangeTransport Transport, string Reader, string Insertion, string CertificateSha256,
    string KeyBinding, string DeviceBinding);

/// <summary>Representation bounds and confirmed new-value policy are separate; contains no PIN.</summary>
public sealed record TokenPinPolicy(int CurrentMinimum, int CurrentMaximum, int NewMinimum, int NewMaximum,
    TokenPinAlphabet CurrentAlphabet, TokenPinAlphabet NewAlphabet, int StoredLength)
{
    public bool IsWellFormed => CurrentMinimum > 0 && CurrentMinimum <= CurrentMaximum && CurrentMaximum <= 64 &&
        NewMinimum > 0 && NewMinimum <= NewMaximum && NewMaximum <= 64 &&
        CurrentAlphabet is TokenPinAlphabet.Digits or TokenPinAlphabet.PrintableAscii &&
        NewAlphabet is TokenPinAlphabet.Digits or TokenPinAlphabet.PrintableAscii &&
        (StoredLength == 0 || (StoredLength >= Math.Max(CurrentMaximum, NewMaximum) && StoredLength <= 64));
}

public sealed record TokenPinRetries(TokenPinCounterMeaning Meaning = TokenPinCounterMeaning.Unknown,
    int? Value = null, int? Maximum = null, bool Low = false)
{
    public bool HasExactRemaining => Meaning == TokenPinCounterMeaning.Remaining && Value is >= 0 and <= 255 &&
        (Maximum is null || (Maximum is >= 1 and <= 255 && Value <= Maximum));
}

public sealed record TokenPinModeIndependentMethod(string MethodId, string EvidenceId,
    bool AffectsOnlyUser = false, bool PreservesModeAndPolicies = false);

/// <summary>IDs name reviewed evidence. A reader, issuer, ATR or arbitrary ID is not proof.</summary>
public sealed record TokenPinChangeEvidence(string PolicyId = "", string MethodId = "", string StatusId = "",
    bool NonConsumingStatus = false,
    TokenPinMaximumPreservation MaximumPreservation = TokenPinMaximumPreservation.Unknown,
    TokenPinModeIndependentMethod? ModeIndependentMethod = null);

/// <summary>Describes a future invalidation decision; performs no vault operation.</summary>
public sealed class TokenPinAffectedScope
{
    public TokenPinScopeKind Kind { get; }
    public string DeviceBinding { get; }
    public IReadOnlyList<string> AccountIds { get; }
    public string EvidenceId { get; }
    public bool BroaderInvalidationConsented { get; }
    public TokenPinAffectedScope(TokenPinScopeKind kind = TokenPinScopeKind.Ambiguous, string deviceBinding = "",
        IEnumerable<string>? accountIds = null, string evidenceId = "", bool broaderInvalidationConsented = false)
    {
        Kind = kind; DeviceBinding = deviceBinding;
        AccountIds = Array.AsReadOnly((accountIds ?? Array.Empty<string>()).Distinct(StringComparer.Ordinal).ToArray());
        EvidenceId = evidenceId; BroaderInvalidationConsented = broaderInvalidationConsented;
    }
}

public sealed record TokenPinChangePreparation(TokenPinChangeTarget Target, TokenPinPolicy Policy, string EvidenceRevision)
{
    public bool MatchesFresh(TokenPinChangeTarget target, TokenPinPolicy policy, string evidenceRevision) =>
        !string.IsNullOrWhiteSpace(EvidenceRevision) && Target == target && Policy == policy && EvidenceRevision == evidenceRevision;
}

public enum TokenPinChangeIssue
{
    UnsupportedProfile, RoleNotUser, TransportNotLocal, IdentityUnbound, InvalidPolicy,
    PolicyEvidenceMissing, MethodEvidenceMissing, RetryMetadataUnsafe, RetryBudgetUnsafe,
    MaximumPreservationUnproven, ModeScopeUnproven, AffectedScopeUnproven,
}
public enum TokenPinInputIssue { InvalidPolicy, CurrentFormat, NewFormat, ConfirmationMismatch, SameAsCurrent }
public enum TokenPinChangeStage { BeforeSecret, AuthenticationDispatched, AuthenticationConfirmed, ChangeDispatched, ChangeConfirmed }
public enum TokenPinChangeReply { None, Success, WrongCurrent, Blocked, PolicyRefused, Cancelled, TransportFailure, Malformed, OtherRefusal }
public enum TokenPinChangeResultKind
{
    NotStarted, CancelledBeforeSecret, StoppedBeforeChange, WrongCurrent, Blocked, PolicyRefusedUnchanged,
    AuthenticationUnknown, ChangeOutcomeUnknown, Changed, ChangedPostcheckUnavailable,
}
public enum TokenPinVaultImpact { Keep, InvalidateAffected }

public sealed record TokenPinChangeResult(TokenPinChangeResultKind Kind, int? Remaining = null)
{
    public bool MayHaveChanged => Kind is TokenPinChangeResultKind.ChangeOutcomeUnknown or
        TokenPinChangeResultKind.Changed or TokenPinChangeResultKind.ChangedPostcheckUnavailable;
    public TokenPinVaultImpact VaultImpact => Kind is TokenPinChangeResultKind.WrongCurrent or
        TokenPinChangeResultKind.Blocked or TokenPinChangeResultKind.AuthenticationUnknown or
        TokenPinChangeResultKind.ChangeOutcomeUnknown or TokenPinChangeResultKind.Changed or
        TokenPinChangeResultKind.ChangedPostcheckUnavailable ? TokenPinVaultImpact.InvalidateAffected : TokenPinVaultImpact.Keep;
}

public static class TokenPinChangeContract
{
    private const int MinimumNewPinLength = 8;
    private static bool Present(string? value) => !string.IsNullOrWhiteSpace(value);
    private static bool Digest(string? value) => value is { Length: 64 } && value.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
    private static bool Account(string value, string? family = null, string? role = null)
    {
        var p = value.Split(':');
        return p.Length == 4 && p[0] == "token-v1" && p[1] is "epass2003" or "idprime" &&
            p[2] is "user" or "signature" && Digest(p[3]) && (family is null || family == p[1]) && (role is null || role == p[2]);
    }

    /// <summary>Empty issues means consistent evidence for adapter review, never enabled support.</summary>
    public static IReadOnlyList<TokenPinChangeIssue> Assess(TokenPinChangeTarget target, TokenPinPolicy policy,
        TokenPinRetries retries, TokenPinChangeEvidence evidence, TokenPinLinkMode mode, TokenPinAffectedScope scope)
    {
        var issues = new List<TokenPinChangeIssue>();
        if (target.Profile is not (TokenPinChangeProfile.EPass400818 or TokenPinChangeProfile.Md940)) issues.Add(TokenPinChangeIssue.UnsupportedProfile);
        if (target.Role != TokenPinChangeRole.User) issues.Add(TokenPinChangeIssue.RoleNotUser);
        if (target.Transport != TokenPinChangeTransport.LocalReader) issues.Add(TokenPinChangeIssue.TransportNotLocal);
        if (!Present(target.Reader) || !Present(target.Insertion) || !Digest(target.CertificateSha256) || !Present(target.KeyBinding)) issues.Add(TokenPinChangeIssue.IdentityUnbound);
        var profilePolicy = policy.IsWellFormed && policy.NewMaximum >= MinimumNewPinLength &&
            policy.CurrentMinimum >= 4 && policy.CurrentMaximum <= 16 &&
            policy.NewMinimum >= 4 && policy.NewMaximum <= 16 && (target.Profile != TokenPinChangeProfile.Md940 ||
            (policy.CurrentAlphabet == TokenPinAlphabet.Digits && policy.NewAlphabet == TokenPinAlphabet.Digits && policy.StoredLength == 16)) &&
            (target.Profile != TokenPinChangeProfile.EPass400818 || policy.StoredLength == 0);
        if (!profilePolicy) issues.Add(TokenPinChangeIssue.InvalidPolicy);
        if (!Present(evidence.PolicyId)) issues.Add(TokenPinChangeIssue.PolicyEvidenceMissing);
        if (!Present(evidence.MethodId)) issues.Add(TokenPinChangeIssue.MethodEvidenceMissing);
        if (!evidence.NonConsumingStatus || !Present(evidence.StatusId) || !retries.HasExactRemaining) issues.Add(TokenPinChangeIssue.RetryMetadataUnsafe);
        if (!retries.HasExactRemaining || (retries.Value ?? 0) < 2 || retries.Low) issues.Add(TokenPinChangeIssue.RetryBudgetUnsafe);
        if (evidence.MaximumPreservation is not (TokenPinMaximumPreservation.MethodContract or TokenPinMaximumPreservation.AuthoritativeMaximum) ||
            (evidence.MaximumPreservation == TokenPinMaximumPreservation.AuthoritativeMaximum && retries.Maximum is null) ||
            (target.Profile == TokenPinChangeProfile.EPass400818 && evidence.MaximumPreservation != TokenPinMaximumPreservation.AuthoritativeMaximum)) issues.Add(TokenPinChangeIssue.MaximumPreservationUnproven);
        var independent = evidence.ModeIndependentMethod is { } method && method.MethodId == evidence.MethodId &&
            Present(method.MethodId) && Present(method.EvidenceId) && method.AffectsOnlyUser && method.PreservesModeAndPolicies;
        if ((target.Profile == TokenPinChangeProfile.Md940 && !(mode == TokenPinLinkMode.Unlinked ||
            (mode is TokenPinLinkMode.Linked or TokenPinLinkMode.Unknown && independent))) ||
            (target.Profile == TokenPinChangeProfile.EPass400818 && mode != TokenPinLinkMode.NotApplicable)) issues.Add(TokenPinChangeIssue.ModeScopeUnproven);
        var family = target.Profile == TokenPinChangeProfile.EPass400818 ? "epass2003" : "idprime";
        var exact = scope.Kind == TokenPinScopeKind.ExactDeviceRole && Present(target.DeviceBinding) &&
            scope.DeviceBinding == target.DeviceBinding && scope.AccountIds.All(a => Account(a, family, "user"));
        var broader = scope.Kind == TokenPinScopeKind.ConsentedBroader && scope.BroaderInvalidationConsented && scope.AccountIds.All(a => Account(a));
        if (!Present(scope.EvidenceId) || !(exact || broader)) issues.Add(TokenPinChangeIssue.AffectedScopeUnproven);
        return issues.AsReadOnly();
    }

    /// <summary>No normalization, logging, retention or authentication of values.</summary>
    public static TokenPinInputIssue? Validate(string current, string replacement, string confirmation, TokenPinPolicy policy)
    {
        if (!policy.IsWellFormed || policy.NewMaximum < MinimumNewPinLength) return TokenPinInputIssue.InvalidPolicy;
        static bool Accepts(string value, int minimum, int maximum, TokenPinAlphabet alphabet) =>
            value is not null && value.Length >= minimum && value.Length <= maximum &&
            value.All(c => alphabet == TokenPinAlphabet.Digits ? c is >= '0' and <= '9' : c is >= ' ' and <= '~');
        if (!Accepts(current, policy.CurrentMinimum, policy.CurrentMaximum, policy.CurrentAlphabet)) return TokenPinInputIssue.CurrentFormat;
        // Intersect the issued policy with the application proposal; never rewrite either bound.
        if (!Accepts(replacement, policy.NewMinimum, policy.NewMaximum, policy.NewAlphabet) ||
            !Accepts(replacement, MinimumNewPinLength, policy.NewMaximum, TokenPinAlphabet.Digits)) return TokenPinInputIssue.NewFormat;
        if (replacement != confirmation) return TokenPinInputIssue.ConfirmationMismatch;
        return current == replacement ? TokenPinInputIssue.SameAsCurrent : null;
    }

    /// <summary>A future adapter supplies a phase snapshot; performs no device or vault operation.</summary>
    public static TokenPinChangeResult Classify(TokenPinChangeStage stage, TokenPinChangeReply reply,
        bool trusted = false, bool refusalProvesNoMutation = false, int? remaining = null, bool postcheckUnavailable = false)
    {
        if (stage is not (TokenPinChangeStage.BeforeSecret or TokenPinChangeStage.AuthenticationDispatched or
            TokenPinChangeStage.AuthenticationConfirmed or TokenPinChangeStage.ChangeDispatched or TokenPinChangeStage.ChangeConfirmed))
            return new(TokenPinChangeResultKind.ChangeOutcomeUnknown);
        var known = trusted && remaining is >= 0 and <= 255 ? remaining : null;
        TokenPinChangeResult Result(TokenPinChangeResultKind kind, int? count = null) => new(kind, count);
        TokenPinChangeResult Success() => Result(postcheckUnavailable ? TokenPinChangeResultKind.ChangedPostcheckUnavailable : TokenPinChangeResultKind.Changed);
        if (stage == TokenPinChangeStage.ChangeConfirmed) return Success();
        if (stage == TokenPinChangeStage.BeforeSecret) return Result(reply == TokenPinChangeReply.Cancelled ? TokenPinChangeResultKind.CancelledBeforeSecret : TokenPinChangeResultKind.NotStarted);
        if (stage == TokenPinChangeStage.AuthenticationConfirmed) return Result(TokenPinChangeResultKind.StoppedBeforeChange);
        if (stage == TokenPinChangeStage.ChangeDispatched && trusted && reply == TokenPinChangeReply.Success) return Success();
        if (trusted && (stage != TokenPinChangeStage.ChangeDispatched || refusalProvesNoMutation))
        {
            if (reply == TokenPinChangeReply.WrongCurrent) return known == 0 ? Result(TokenPinChangeResultKind.Blocked, 0) : Result(TokenPinChangeResultKind.WrongCurrent, known);
            if (reply == TokenPinChangeReply.Blocked) return Result(TokenPinChangeResultKind.Blocked, 0);
            if (reply == TokenPinChangeReply.PolicyRefused) return Result(TokenPinChangeResultKind.PolicyRefusedUnchanged);
        }
        if (stage == TokenPinChangeStage.AuthenticationDispatched && trusted && reply == TokenPinChangeReply.Success) return Result(TokenPinChangeResultKind.StoppedBeforeChange);
        return Result(stage == TokenPinChangeStage.ChangeDispatched ? TokenPinChangeResultKind.ChangeOutcomeUnknown : TokenPinChangeResultKind.AuthenticationUnknown);
    }
}
