namespace MoldSign.Core;

/// <summary>
/// A card that is not in this computer: a paired phone holds it and signs on request (spec/phone-signer.md §5,
/// PS-08). The owner approves on that device, which is told the page's origin; no consent and no PIN exist on
/// the computer. While it is chosen it is the only card: pages see no reader's card and none is asked in its place.
/// </summary>
/// <param name="Sign">One card signature over a DigestInfo. Blocks until the other device answered.</param>
public sealed record BridgeRemoteCard(CertificateSummary Certificate, Func<byte[], BridgeRemoteRequest, byte[]> Sign);

/// <summary>What the other device is told about one signature.</summary>
/// <param name="Origin">The page that asks.</param>
/// <param name="Document">A name for what is signed; pages often send unnamed content, the format then stands for it.</param>
/// <param name="Batch">The same for the documents of one portal batch: one approval and one PIN entry there.</param>
public sealed record BridgeRemoteRequest(string Origin, string Document, string Batch);
