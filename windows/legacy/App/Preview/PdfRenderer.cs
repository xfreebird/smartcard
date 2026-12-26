using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32.SafeHandles;

namespace MoldSign.Legacy;

// One-shot renderer. No filenames, document contents, PINs or user settings in
// command lines or logs. A job object bounds resources, it is not a security sandbox.
internal static class PdfRenderer
{
    private const string Worker = "--pdf-preview-worker";
    private const int MaxPages = PdfPreviewFrame.MaxPages;
    // CLR 4 and the native library can start slowly on older 32-bit systems.
    // Keep one finite deadline; never restart a failed renderer automatically.
    private const int TimeoutMs = 45_000;
    private static readonly object Gate = new();

    internal static bool TryRunWorker(string[] args)
    {
        if (args.Length != 2 || args[1] != Worker) return false;
        Environment.ExitCode = 1;
        try
        {
            SetErrorMode(0x0001 | 0x0002); // No critical-error or crash dialogs.
            // Raw bytes only: no text reader and no console encoding change. The whole
            // header (tag, version, bounds) is validated before any payload is read.
            using var input = Console.OpenStandardInput();
            PdfPreviewFrame.ReadHeader(input, out int index, out int size);
            // The parent assigns the job before writing the frame. Only a text preamble
            // emitted by Process.Start itself can arrive earlier, and it is not a header.
            if (!IsProcessInJob(GetCurrentProcess(), IntPtr.Zero, out bool inJob) || !inJob) return true;
            var bytes = PdfPreviewFrame.ReadPayload(input, size);
            using var output = new BinaryWriter(Console.OpenStandardOutput());
            Pdfium.Render(bytes, index, output);
            output.Flush();
            Environment.ExitCode = 0;
        }
        catch (Exception) { Environment.ExitCode = 1; }
        return true;
    }

    internal static (BitmapSource Image, int PageCount, double Width, double Height) Render(byte[] pdf, int pageIndex)
    {
        if (!Monitor.TryEnter(Gate, TimeoutMs)) throw Unavailable();
        try
        {
            PdfPreviewFrame.Check(pageIndex, pdf.Length);
            var executable = Assembly.GetExecutingAssembly().Location;
            if (!Path.IsPathRooted(executable) || executable.StartsWith(@"\\", StringComparison.Ordinal))
                throw Unavailable();
            var launch = new ProcessStartInfo(executable, Worker)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            // Never pass the application's environment (it could contain credentials).
            launch.EnvironmentVariables.Clear();
            foreach (var key in new[] { "SystemRoot", "windir", "TEMP", "TMP" })
                if (Environment.GetEnvironmentVariable(key) is string value)
                    launch.EnvironmentVariables[key] = value;

            using var job = CreateJobObjectW(IntPtr.Zero, null);
            var limits = new Limits
            {
                // One process, per-process committed memory, terminate on last job handle close.
                Flags = 0x8 | 0x100 | 0x2000,
                ProcessCount = 1,
                MemoryLimit = new UIntPtr(384U * 1024 * 1024)
            };
            if (job.IsInvalid || !SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(Limits))))
                throw Unavailable();
            using var worker = Process.Start(launch) ?? throw Unavailable();
            if (!AssignProcessToJobObject(job, worker.Handle))
            {
                worker.Kill();
                throw Unavailable();
            }

            // Send nothing until job assignment succeeds. Drain the binary output
            // concurrently to avoid filling the pipe while waiting for process exit.
            Task<(byte[] Pixels, int Count, double Width, double Height)> transfer =
                Task.Factory.StartNew(() => Exchange(worker, pdf, pageIndex), CancellationToken.None,
                    TaskCreationOptions.LongRunning, TaskScheduler.Default);
            try
            {
                if (!worker.WaitForExit(TimeoutMs) || worker.ExitCode != 0) throw Unavailable();
                var result = transfer.GetAwaiter().GetResult();
                var (w, h) = Dimensions(result.Width, result.Height);
                var image = BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgr32, null, result.Pixels, w * 4);
                image.Freeze();
                return (image, result.Count, result.Width, result.Height);
            }
            finally
            {
                // Closing the job interrupts blocked pipe I/O on timeout or native failure.
                job.Dispose();
                try { transfer.Wait(1000); }
                catch (AggregateException) { /* Do not expose worker data. */ }
            }
        }
        catch (Exception) { throw Unavailable(); }
        finally { Monitor.Exit(Gate); }
    }

    private static InvalidOperationException Unavailable() => new("PDF preview unavailable.");

    private static (byte[] Pixels, int Count, double Width, double Height) Exchange(Process worker, byte[] pdf, int index)
    {
        // Binary frame on the raw pipe. Process.Start may already have put a text
        // preamble there (console input code page 65001); the worker accepts exactly one.
        PdfPreviewFrame.Write(worker.StandardInput.BaseStream, index, pdf);
        using var response = new BinaryReader(worker.StandardOutput.BaseStream);
        int count = response.ReadInt32();
        CheckPage(index, count);
        double width = response.ReadDouble(), height = response.ReadDouble();
        var (w, h) = Dimensions(width, height);
        int size = checked(w * h * 4);
        var pixels = response.ReadBytes(size);
        if (pixels.Length != size) throw Unavailable();
        return (pixels, count, width, height);
    }

    internal static void CheckPage(int index, int count)
    {
        if (count > MaxPages || index < 0 || index >= count) throw Unavailable();
    }

    // Apply these bounds twice, before native allocation and again on receipt.
    internal static (int Width, int Height) Dimensions(double width, double height)
    {
        if (!(width >= 1 && width <= 1_000_000 && height >= 1 && height <= 1_000_000))
            throw Unavailable();
        double scale = 1600 / Math.Max(width, height);
        int w = (int)Math.Round(width * scale), h = (int)Math.Round(height * scale);
        if (w < 1 || w > 1600 || h < 1 || h > 1600) throw Unavailable();
        return (w, h);
    }

    // JOBOBJECT_EXTENDED_LIMIT_INFORMATION. SIZE_T fields are pointer-sized on x86/x64.
    [StructLayout(LayoutKind.Sequential)]
    private struct Limits
    {
        internal long ProcessTime, JobTime;
        internal uint Flags;
        internal UIntPtr WorkingSetMin, WorkingSetMax;
        internal uint ProcessCount;
        internal UIntPtr Affinity;
        internal uint Priority, Scheduling;
        internal ulong Reads, Writes, Other, BytesRead, BytesWritten, OtherBytes;
        internal UIntPtr MemoryLimit, JobMemoryLimit, PeakMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern SafeFileHandle CreateJobObjectW(IntPtr attributes, string? name);
    [DllImport("kernel32.dll")]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref Limits limits, int size);
    [DllImport("kernel32.dll")]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")]
    private static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool inJob);
    [DllImport("kernel32.dll")]
    private static extern uint SetErrorMode(uint mode);
}
