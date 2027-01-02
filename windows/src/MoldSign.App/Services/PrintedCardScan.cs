using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI;
using Microsoft.Windows.Media.Capture;
using MoldSign.Core;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;

namespace MoldSign.App.Services;

/// <summary>Recognize the MD document rows or the printed CEI access number locally, only at the user's request.</summary>
internal static class PrintedCardScan
{
    internal static async Task<IdentityDocumentFields?> ReadAsync(WindowId owner, bool camera, CancellationToken cancel) =>
        (await ScanAsync(owner, camera, cancel, accessNumber: false)).Fields;

    internal static async Task<string?> ReadCanAsync(WindowId owner, bool camera, CancellationToken cancel) =>
        (await ScanAsync(owner, camera, cancel, accessNumber: true)).Can;

    private static async Task<(IdentityDocumentFields? Fields, string? Can)> ScanAsync(
        WindowId owner, bool camera, CancellationToken cancel, bool accessNumber)
    {
        var engine = OcrEngine.TryCreateFromLanguage(new Language("en-US")) ?? OcrEngine.TryCreateFromUserProfileLanguages()
            ?? throw new NotSupportedException();
        StorageFile? capture = null;
        try
        {
            StorageFile file;
            if (camera)
            {
                var picker = new CameraCaptureUI(owner);
                picker.PhotoSettings.Format = CameraCaptureUIPhotoFormat.Jpeg;
                picker.PhotoSettings.AllowCropping = false;
                capture = await picker.CaptureFileAsync(CameraCaptureUIMode.Photo);
                if (capture is null) return default;
                file = capture;
            }
            else
            {
                var path = await WindowHelpers.PickFileAsync(owner, ".jpg", ".jpeg", ".png");
                if (path is null) return default;
                file = await StorageFile.GetFileFromPathAsync(path);
            }

            cancel.ThrowIfCancellationRequested();
            using var stream = await file.OpenReadAsync();
            if (stream.Size is 0 or > 16 * 1024 * 1024) throw new InvalidDataException();
            var decoder = await BitmapDecoder.CreateAsync(stream);
            var width = decoder.PixelWidth;
            var height = decoder.PixelHeight;
            if ((decoder.DecoderInformation.CodecId != BitmapDecoder.JpegDecoderId
                 && decoder.DecoderInformation.CodecId != BitmapDecoder.PngDecoderId)
                || decoder.FrameCount != 1 || width is 0 or > 12000 || height is 0 or > 12000
                || (long)width * height > 50_000_000) throw new InvalidDataException();
            var limit = Math.Min(2400u, OcrEngine.MaxImageDimension);
            var scale = Math.Min(1, (double)limit / Math.Max(width, height));
            var transform = new BitmapTransform
            {
                ScaledWidth = Math.Max(1, (uint)(width * scale)),
                ScaledHeight = Math.Max(1, (uint)(height * scale)),
            };
            using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
                ExifOrientationMode.RespectExifOrientation, ColorManagementMode.DoNotColorManage);
            cancel.ThrowIfCancellationRequested();
            var result = await engine.RecognizeAsync(bitmap);
            cancel.ThrowIfCancellationRequested();
            if (accessNumber)
            {
                var candidates = result.Lines.SelectMany(line => line.Words.Select(word => word.Text).Append(line.Text));
                return (null, IdentityDocumentRows.AccessNumber(candidates) ?? throw new InvalidDataException());
            }
            var rows = result.Lines.Select(line => new[] { string.Concat(line.Words.Select(word => word.Text)) }).ToArray();
            try { return (IdentityDocumentRows.Fields(rows, fast: true, cancellation: cancel), null); }
            catch (IdentityRowsException error) when (error.Failure == IdentityRowsFailure.UnreadableRows)
            {
                // Windows OCR can discard a whole line ending in two adjacent chevrons.
                // Use the fixed-width second line as a ruler. Retry only a single candidate.
                var candidates = result.Lines.Where((_, i) => rows[i][0].Length == 30 &&
                    rows[i][0].AsSpan(15, 3).SequenceEqual("MDA")).ToList();
                if (candidates.Count != 1 || result.TextAngle is < -2 or > 2) throw;
                using var spaced = SpaceLastColumns(bitmap, candidates[0]);
                if (spaced is null) throw;
                var retry = await engine.RecognizeAsync(spaced);
                cancel.ThrowIfCancellationRequested();
                var extra = retry.Lines.Select(line => new[] { string.Concat(line.Words.Select(word => word.Text)) });
                return (IdentityDocumentRows.Fields(rows.Concat(extra).ToArray(), fast: true, cancellation: cancel), null);
            }
        }
        finally
        {
            // Only the Windows camera's temporary capture belongs to us. Never remove the selected file.
            if (capture is not null) await capture.DeleteAsync(StorageDeleteOption.PermanentDelete);
        }
    }

    // Insert white gutters between the last printed cells. No character is supplied or guessed.
    private static SoftwareBitmap? SpaceLastColumns(SoftwareBitmap bitmap, OcrLine middle)
    {
        var left = middle.Words[0].BoundingRect.Left;
        var right = middle.Words[^1].BoundingRect.Right;
        var top = (int)middle.Words.Min(word => word.BoundingRect.Top);
        var pitch = (right - left) / 30;
        var first = (int)Math.Round(right - 2 * pitch);
        var second = (int)Math.Round(right - pitch);
        var gap = (int)Math.Round(pitch);
        int width = bitmap.PixelWidth, height = bitmap.PixelHeight;
        int start = Math.Max(0, top - 5 * gap), count = top - start;
        int expanded = width + 2 * gap;
        if (gap < 6 || first < 1 || second >= width || top > height || count < 1
            || expanded > OcrEngine.MaxImageDimension) return null;
        var source = new byte[width * height * 4];
        bitmap.CopyToBuffer(source.AsBuffer());
        var output = new byte[expanded * count * 4];
        Array.Fill(output, (byte)255);
        for (var y = 0; y < count; y++)
        {
            var row = source.AsSpan((start + y) * width * 4, width * 4);
            var dest = output.AsSpan(y * expanded * 4, expanded * 4);
            row[..(first * 4)].CopyTo(dest);
            row[(first * 4)..(second * 4)].CopyTo(dest[((first + gap) * 4)..]);
            row[(second * 4)..].CopyTo(dest[((second + 2 * gap) * 4)..]);
        }
        return SoftwareBitmap.CreateCopyFromBuffer(output.AsBuffer(), BitmapPixelFormat.Bgra8, expanded, count,
            BitmapAlphaMode.Premultiplied);
    }
}
