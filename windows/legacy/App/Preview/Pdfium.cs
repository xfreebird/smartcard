using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace MoldSign.Legacy;

// Worker process only. One invocation and one thread per process. The preview uses the
// same bytes selected for signing and neither runs actions nor opens paths from the PDF.
internal static class Pdfium
{
    private const string X86 = "1b6527cd7a9d07bf50489369434ab2bc70b4a71a5a046a781256562700d1a5c3";
    private const string X64 = "1e87882fd4e480fc1ced12d6fb5c1b39f0d920f00a228832422cc8bbc128cb8f";

    internal static void Render(byte[] pdf, int index, BinaryWriter output)
    {
        var root = AppDomain.CurrentDomain.BaseDirectory;
        var directory = Path.Combine(root, "native");
        var path = Path.Combine(directory, "pdfium.dll");
        if (!Path.IsPathRooted(root) || root.StartsWith(@"\\", StringComparison.Ordinal) ||
            (File.GetAttributes(directory) & FileAttributes.ReparsePoint) != 0 ||
            (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException();

        // Keep the file read-locked until the module has been released. No PATH,
        // working-directory or machine-wide PDFium discovery. On older systems
        // without LOAD_LIBRARY_SEARCH_SYSTEM32, fail closed.
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var sha = SHA256.Create();
        var digest = BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
        if (!digest.Equals(IntPtr.Size == 8 ? X64 : X86, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException();
        var library = Require(LoadLibraryExW(path, IntPtr.Zero, 0x800));
        try
        {
            T Api<T>(string name) where T : Delegate =>
                (T)Marshal.GetDelegateForFunctionPointer(Require(GetProcAddress(library, name)), typeof(T));

            var destroy = Api<Library>("FPDF_DestroyLibrary");
            var closeDocument = Api<Close>("FPDF_CloseDocument");
            var closePage = Api<Close>("FPDF_ClosePage");
            var closeBitmap = Api<Close>("FPDFBitmap_Destroy");
            var renderClose = Api<Close>("FPDF_RenderPage_Close");
            var source = GCHandle.Alloc(pdf, GCHandleType.Pinned);
            GCHandle pixels = default;
            IntPtr document = IntPtr.Zero, page = IntPtr.Zero, bitmap = IntPtr.Zero;
            bool started = false, initialized = false;
            try
            {
                Api<Library>("FPDF_InitLibrary")();
                initialized = true;
                document = Require(Api<Load>("FPDF_LoadMemDocument")(source.AddrOfPinnedObject(), pdf.Length, IntPtr.Zero));
                int count = Api<Count>("FPDF_GetPageCount")(document);
                PdfRenderer.CheckPage(index, count);
                page = Require(Api<Page>("FPDF_LoadPage")(document, index));
                // PDFium already uses the rotated CropBox. Request no *additional* rotation.
                double width = Api<Measure>("FPDF_GetPageWidthF")(page);
                double height = Api<Measure>("FPDF_GetPageHeightF")(page);
                var (w, h) = PdfRenderer.Dimensions(width, height);
                var data = new byte[checked(w * h * 4)];
                pixels = GCHandle.Alloc(data, GCHandleType.Pinned);
                const int bgrx = 3, annotations = 1, more = 1, complete = 2;
                bitmap = Require(Api<Create>("FPDFBitmap_CreateEx")(w, h, bgrx, pixels.AddrOfPinnedObject(), w * 4));
                if (Api<Fill>("FPDFBitmap_FillRect")(bitmap, 0, 0, w, h, 0xffffffff) == 0)
                    throw new InvalidDataException();

                // Unlike the void rendering API, the progressive entry point
                // reports failure. Render static annotations, never form actions.
                var render = Api<Start>("FPDF_RenderPageBitmap_Start");
                var resume = Api<Resume>("FPDF_RenderPage_Continue");
                var pause = new Pause { Version = 1, Callback = Marshal.GetFunctionPointerForDelegate(Continue) };
                started = true;
                int status = render(bitmap, page, 0, 0, w, h, 0, annotations, ref pause);
                for (int step = 0; status == more && step < 2048; step++)
                    status = resume(page, ref pause);
                if (status != complete) throw new InvalidDataException();
                output.Write(count);
                output.Write(width);
                output.Write(height);
                output.Write(data);
            }
            finally
            {
                if (started) renderClose(page);
                if (bitmap != IntPtr.Zero) closeBitmap(bitmap);
                if (pixels.IsAllocated) pixels.Free();
                if (page != IntPtr.Zero) closePage(page);
                if (document != IntPtr.Zero) closeDocument(document);
                if (initialized) destroy();
                source.Free();
            }
        }
        finally { FreeLibrary(library); }
    }

    private static IntPtr Require(IntPtr value) => value != IntPtr.Zero ? value : throw new InvalidDataException();

    // The pinned no-V8 build exports cdecl, including on Win32.
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate void Library();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate void Close(IntPtr handle);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate IntPtr Load(IntPtr data, int size, IntPtr password);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Count(IntPtr document);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate IntPtr Page(IntPtr document, int index);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate float Measure(IntPtr page);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate IntPtr Create(int w, int h, int format, IntPtr data, int stride);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Fill(IntPtr bitmap, int x, int y, int w, int h, uint color);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Start(IntPtr bitmap, IntPtr page,
        int x, int y, int w, int h, int rotation, int flags, ref Pause pause);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Resume(IntPtr page, ref Pause pause);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int CheckPause(IntPtr pause);
    private static readonly CheckPause Continue = _ => 0;
    [StructLayout(LayoutKind.Sequential)]
    private struct Pause { internal int Version; internal IntPtr Callback, User; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, ExactSpelling = true)]
    private static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll")]
    private static extern bool FreeLibrary(IntPtr module);
}
