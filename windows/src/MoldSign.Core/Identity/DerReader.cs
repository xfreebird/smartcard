namespace MoldSign.Core;

/// <summary>
/// The document's bytes do not follow the format, or a saved copy is damaged or belongs to another card.
/// Never carries document bytes or identifying fields.
/// </summary>
public sealed class IdentityDocumentException() : Exception("The identity document data cannot be used");

/// <summary>A fully bounded element: callers slice only after the declared payload has been checked.</summary>
internal readonly record struct DerElement(byte Tag, int Start, int ContentStart, int End)
{
    public int HeaderLength => ContentStart - Start;
    public int Length => End - ContentStart;

    /// <summary>(header length, content length) of the element at <paramref name="offset"/>; the content may lie outside <paramref name="data"/>.</summary>
    public static (int Header, int Length) Header(ReadOnlySpan<byte> data, int offset)
    {
        if (offset < 0 || data.Length - offset < 2) throw new IdentityDocumentException();
        int first = data[offset + 1];
        if (first < 0x80) return (2, first);
        var width = first & 0x7F;
        if (width is < 1 or > 3 || offset + 1 + width >= data.Length) throw new IdentityDocumentException();
        var length = 0;
        for (var i = 0; i < width; i++) length = length << 8 | data[offset + 2 + i];
        return (2 + width, length);
    }

    public static DerElement At(ReadOnlySpan<byte> data, int offset)
    {
        var (header, length) = Header(data, offset);
        if (length > data.Length - offset - header) throw new IdentityDocumentException();
        return new DerElement(data[offset], offset, offset + header, offset + header + length);
    }
}

/// <summary>
/// Forward-only DER cursor. Each reader is confined to its parent's payload: nothing here searches for object
/// identifiers inside opaque bytes. Lengths must be in their shortest form.
/// </summary>
internal struct DerReader(ReadOnlyMemory<byte> data)
{
    private readonly ReadOnlyMemory<byte> _data = data;
    private int _position;

    public readonly bool Done => _position == _data.Length;

    /// <summary>The next element's tag, or -1 at the end.</summary>
    public readonly int Tag => Done ? -1 : _data.Span[_position];

    public ReadOnlyMemory<byte> Read(byte expected, bool encoded = false)
    {
        var item = DerElement.At(_data.Span, _position);
        var header = item.Length < 0x80 ? 2 : item.Length < 0x100 ? 3 : item.Length < 0x10000 ? 4 : 5;
        if (item.Tag != expected || item.HeaderLength != header) throw new IdentityDocumentException();
        _position = item.End;
        return encoded ? _data[item.Start..item.End] : _data[item.ContentStart..item.End];
    }

    public DerReader Child(byte tag) => new(Read(tag));

    /// <summary>Exactly one element must remain at the current level.</summary>
    public readonly ReadOnlyMemory<byte> OnlyValue(byte tag)
    {
        var copy = this;
        var value = copy.Read(tag);
        copy.Finish();
        return value;
    }

    public readonly DerReader Only(byte tag) => new(OnlyValue(tag));

    public readonly void Finish()
    {
        if (!Done) throw new IdentityDocumentException();
    }

    /// <summary>A non-negative integer of one byte.</summary>
    public int Number()
    {
        var value = Read(0x02).Span;
        return value.Length == 1 && value[0] < 128 ? value[0] : throw new IdentityDocumentException();
    }
}
