namespace MoldSign.Core;

/// <summary>
/// Review-gated availability of a native PIN-change adapter. The default constructor is the
/// historical "notImplemented" placeholder; the evidence-driven constructor reports the first
/// gate issue, the pending owner acceptance, or availability.
/// </summary>
public sealed class TokenPinChangeCapability
{
    public bool IsAvailable { get; }
    public string Reason { get; }

    public TokenPinChangeCapability()
    {
        IsAvailable = false;
        Reason = "notImplemented";
    }

    /// <summary>
    /// Empty issues alone never enable the feature: the owner must also have physically accepted
    /// the native change on this platform (spec/token-pin-change.md "Evidence and preparation").
    /// </summary>
    public TokenPinChangeCapability(IReadOnlyList<TokenPinChangeIssue> issues, bool platformAccepted)
    {
        if (issues.Count > 0)
        {
            IsAvailable = false;
            Reason = IssueId(issues[0]);
        }
        else if (!platformAccepted)
        {
            IsAvailable = false;
            Reason = "ownerAcceptancePending";
        }
        else
        {
            IsAvailable = true;
            Reason = "available";
        }
    }

    /// <summary>The cross-core camelCase issue identifier (the Swift enum raw value).</summary>
    internal static string IssueId(TokenPinChangeIssue issue)
    {
        var name = issue.ToString();
        return char.ToLowerInvariant(name[0]) + name[1..];
    }
}

/// <summary>
/// Owner physical acceptance of the native adapter per platform.
/// Owner override (2026-12-30): the owner enables PIN change for hardware validation and accepts
/// the open evidence gaps — the issuer PIN policy is unconfirmed and the ePass remaining-probe's
/// non-consuming behavior is unverified, so a probe or a wrong PIN can spend a retry. Set
/// <see cref="OwnerValidating"/> false to restore the evidence gate. Use dedicated test tokens.
/// </summary>
public static class TokenPinChangeAcceptance
{
    public static bool OwnerValidating { get; set; } = true;
    public static IReadOnlyCollection<string> AcceptedPlatforms { get; } =
        Array.AsReadOnly(new[] { "macOS", "iOS", "linux", "android", "windows", "windows-legacy" });
#if LEGACY
    public static string CurrentPlatform => "windows-legacy";
#else
    public static string CurrentPlatform => "windows";
#endif
    public static bool PlatformAccepted => AcceptedPlatforms.Contains(CurrentPlatform);
}

/// <summary>
/// Reviewed evidence for the native user-role PIN-change adapters. Identifiers name reviewed
/// capture reports, not proof inferred from a reader, issuer or ATR. The complete issuer policy
/// is still unconfirmed, so policyID stays empty and the evidence gate keeps the capability
/// unavailable unless the owner override (<see cref="TokenPinChangeAcceptance.OwnerValidating"/>) is set.
/// </summary>
public static class TokenPinChangeEvidenceRegistry
{
    public const string CaptureReport = "docs/reports/safenet-pin-change-capture-2026-12-30.md";

    public static TokenPinChangeEvidence Md940User { get; } = new(
        PolicyId: "",
        MethodId: CaptureReport + "#findings",
        StatusId: CaptureReport + "#findings",
        NonConsumingStatus: true,
        MaximumPreservation: TokenPinMaximumPreservation.MethodContract,
        ModeIndependentMethod: new TokenPinModeIndependentMethod(
            CaptureReport + "#findings", CaptureReport, AffectsOnlyUser: true, PreservesModeAndPolicies: true));

    public static TokenPinLinkMode Md940UserMode => TokenPinLinkMode.Unknown;

    /// <summary>Conservative representation envelope, not confirmed issuer policy.</summary>
    public static TokenPinPolicy Md940UserPolicy { get; } = new(4, 16, 4, 16,
        TokenPinAlphabet.Digits, TokenPinAlphabet.Digits, StoredLength: 16);

    /// <summary>Profile-level gate for menu enablement, without a card.</summary>
    public static IReadOnlyList<TokenPinChangeIssue> Md940UserGateIssues
    {
        get
        {
            var issues = new List<TokenPinChangeIssue>();
            var evidence = Md940User;
            if (string.IsNullOrWhiteSpace(evidence.PolicyId)) issues.Add(TokenPinChangeIssue.PolicyEvidenceMissing);
            if (string.IsNullOrWhiteSpace(evidence.MethodId)) issues.Add(TokenPinChangeIssue.MethodEvidenceMissing);
            if (!evidence.NonConsumingStatus || string.IsNullOrWhiteSpace(evidence.StatusId)) issues.Add(TokenPinChangeIssue.RetryMetadataUnsafe);
            if (evidence.MaximumPreservation == TokenPinMaximumPreservation.Unknown) issues.Add(TokenPinChangeIssue.MaximumPreservationUnproven);
            var independent = evidence.ModeIndependentMethod is { } method &&
                method.MethodId == evidence.MethodId && !string.IsNullOrWhiteSpace(method.EvidenceId) &&
                method.AffectsOnlyUser && method.PreservesModeAndPolicies;
            if (Md940UserMode != TokenPinLinkMode.Unlinked && !independent) issues.Add(TokenPinChangeIssue.ModeScopeUnproven);
            return issues.AsReadOnly();
        }
    }

    public const string EPassCaptureReport = "docs/reports/epass2003-pin-change-capture-2026-12-30.md";

    public static TokenPinChangeEvidence EPass2003User { get; } = new(
        PolicyId: "",
        MethodId: EPassCaptureReport + "#findings",
        StatusId: EPassCaptureReport + "#findings",
        NonConsumingStatus: false,
        MaximumPreservation: TokenPinMaximumPreservation.AuthoritativeMaximum,
        ModeIndependentMethod: null);

    /// <summary>
    /// COS 40 30 18. OpenSC 0.27.1 sends the same change through its TDEA channel; there is no vendor
    /// capture and no owner change on this model yet.
    /// </summary>
    public const string EPassTdeaReview = "docs/epass2003.md#pin-change-on-cos-40-30-18";

    public static TokenPinChangeEvidence EPass2003TdeaUser { get; } = EPass2003User with
    {
        MethodId = EPassTdeaReview,
        StatusId = EPassTdeaReview,
    };

    /// <summary>
    /// Conservative envelope: current keeps the signing rule (4–16 printable ASCII); new follows
    /// the application's 8–16 digit proposal. No fixed stored length.
    /// </summary>
    public static TokenPinPolicy EPass2003UserPolicy { get; } = new(4, 16, 8, 16,
        TokenPinAlphabet.PrintableAscii, TokenPinAlphabet.Digits, StoredLength: 0);

    public static IReadOnlyList<TokenPinChangeIssue> EPass2003UserGateIssues
    {
        get
        {
            var issues = new List<TokenPinChangeIssue>();
            var evidence = EPass2003User;
            if (string.IsNullOrWhiteSpace(evidence.PolicyId)) issues.Add(TokenPinChangeIssue.PolicyEvidenceMissing);
            if (string.IsNullOrWhiteSpace(evidence.MethodId)) issues.Add(TokenPinChangeIssue.MethodEvidenceMissing);
            if (!evidence.NonConsumingStatus || string.IsNullOrWhiteSpace(evidence.StatusId)) issues.Add(TokenPinChangeIssue.RetryMetadataUnsafe);
            if (evidence.MaximumPreservation != TokenPinMaximumPreservation.AuthoritativeMaximum) issues.Add(TokenPinChangeIssue.MaximumPreservationUnproven);
            return issues.AsReadOnly();
        }
    }
}

/// <summary>Why a token PIN change stopped before any secret was dispatched.</summary>
public enum TokenPinChangeStopKind
{
    UnsupportedProfile, NotLocalReader, CardChanged, ConsentRequired, Input, StatusUnknown, RetryBudgetUnsafe, Preparation,
}

/// <summary>A categorical pre-dispatch stop. Carries the input issue, remaining budget or gate issues.</summary>
public sealed class TokenPinChangeStop : Exception
{
    public TokenPinChangeStopKind Kind { get; }
    public TokenPinInputIssue? InputIssue { get; }
    public int? Remaining { get; }
    public IReadOnlyList<TokenPinChangeIssue> Issues { get; }

    public TokenPinChangeStop(TokenPinChangeStopKind kind, TokenPinInputIssue? inputIssue = null,
        int? remaining = null, IReadOnlyList<TokenPinChangeIssue>? issues = null)
        : base(Describe(kind, inputIssue, remaining, issues))
    {
        Kind = kind;
        InputIssue = inputIssue;
        Remaining = remaining;
        Issues = issues ?? Array.AsReadOnly(Array.Empty<TokenPinChangeIssue>());
    }

    public static TokenPinChangeStop Input(TokenPinInputIssue issue) => new(TokenPinChangeStopKind.Input, inputIssue: issue);
    public static TokenPinChangeStop RetryBudgetUnsafe(int? remaining) => new(TokenPinChangeStopKind.RetryBudgetUnsafe, remaining: remaining);
    public static TokenPinChangeStop Preparation(IReadOnlyList<TokenPinChangeIssue> issues) => new(TokenPinChangeStopKind.Preparation, issues: issues);

    private static string Describe(TokenPinChangeStopKind kind, TokenPinInputIssue? inputIssue, int? remaining, IReadOnlyList<TokenPinChangeIssue>? issues) => kind switch
    {
        TokenPinChangeStopKind.UnsupportedProfile => "This token profile does not support a native user-PIN change.",
        TokenPinChangeStopKind.NotLocalReader => "A native user-PIN change requires a locally attached reader.",
        TokenPinChangeStopKind.CardChanged => "The selected token identity changed or this session has ended.",
        TokenPinChangeStopKind.ConsentRequired => "The holder must consent before a PIN change.",
        TokenPinChangeStopKind.Input => $"Invalid PIN proposal ({inputIssue}).",
        TokenPinChangeStopKind.StatusUnknown => "The public PIN status could not be read.",
        TokenPinChangeStopKind.RetryBudgetUnsafe => $"The PIN retry budget is unsafe (remaining {remaining?.ToString() ?? "unknown"}).",
        TokenPinChangeStopKind.Preparation => "The evidence gate refused the change: " + string.Join(", ", issues ?? Array.AsReadOnly(Array.Empty<TokenPinChangeIssue>())),
        _ => "The PIN change stopped.",
    };
}

/// <summary>A dispatched change's categorical result and the saved accounts it affects.</summary>
public sealed record TokenPinChangeOutcome(TokenPinChangeResult Result, IReadOnlyList<string> AffectedAccounts);

/// <summary>Progress steps of a native user-PIN change.</summary>
public enum TokenPinChangeStep { CheckingCard, ReadingStatus, Changing, Done }

public enum TokenPinChangeProfile { EPass400818, EPass403018, Md940, Unsupported }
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
        var ePass = target.Profile is TokenPinChangeProfile.EPass400818 or TokenPinChangeProfile.EPass403018;
        if (target.Profile is not (TokenPinChangeProfile.EPass400818 or TokenPinChangeProfile.EPass403018 or TokenPinChangeProfile.Md940)) issues.Add(TokenPinChangeIssue.UnsupportedProfile);
        if (target.Role != TokenPinChangeRole.User) issues.Add(TokenPinChangeIssue.RoleNotUser);
        if (target.Transport != TokenPinChangeTransport.LocalReader) issues.Add(TokenPinChangeIssue.TransportNotLocal);
        if (!Present(target.Reader) || !Present(target.Insertion) || !Digest(target.CertificateSha256) || !Present(target.KeyBinding)) issues.Add(TokenPinChangeIssue.IdentityUnbound);
        var profilePolicy = policy.IsWellFormed && policy.NewMaximum >= MinimumNewPinLength &&
            policy.CurrentMinimum >= 4 && policy.CurrentMaximum <= 16 &&
            policy.NewMinimum >= 4 && policy.NewMaximum <= 16 && (target.Profile != TokenPinChangeProfile.Md940 ||
            (policy.CurrentAlphabet == TokenPinAlphabet.Digits && policy.NewAlphabet == TokenPinAlphabet.Digits && policy.StoredLength == 16)) &&
            (!ePass || policy.StoredLength == 0);
        if (!profilePolicy) issues.Add(TokenPinChangeIssue.InvalidPolicy);
        if (!Present(evidence.PolicyId)) issues.Add(TokenPinChangeIssue.PolicyEvidenceMissing);
        if (!Present(evidence.MethodId)) issues.Add(TokenPinChangeIssue.MethodEvidenceMissing);
        if (!evidence.NonConsumingStatus || !Present(evidence.StatusId) || !retries.HasExactRemaining) issues.Add(TokenPinChangeIssue.RetryMetadataUnsafe);
        if (!retries.HasExactRemaining || (retries.Value ?? 0) < 2 || retries.Low) issues.Add(TokenPinChangeIssue.RetryBudgetUnsafe);
        if (evidence.MaximumPreservation is not (TokenPinMaximumPreservation.MethodContract or TokenPinMaximumPreservation.AuthoritativeMaximum) ||
            (evidence.MaximumPreservation == TokenPinMaximumPreservation.AuthoritativeMaximum && retries.Maximum is null) ||
            (ePass && evidence.MaximumPreservation != TokenPinMaximumPreservation.AuthoritativeMaximum)) issues.Add(TokenPinChangeIssue.MaximumPreservationUnproven);
        var independent = evidence.ModeIndependentMethod is { } method && method.MethodId == evidence.MethodId &&
            Present(method.MethodId) && Present(method.EvidenceId) && method.AffectsOnlyUser && method.PreservesModeAndPolicies;
        if ((target.Profile == TokenPinChangeProfile.Md940 && !(mode == TokenPinLinkMode.Unlinked ||
            (mode is TokenPinLinkMode.Linked or TokenPinLinkMode.Unknown && independent))) ||
            (ePass && mode != TokenPinLinkMode.NotApplicable)) issues.Add(TokenPinChangeIssue.ModeScopeUnproven);
        var family = ePass ? "epass2003" : "idprime";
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
