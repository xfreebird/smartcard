using System.Security;
#if NETFRAMEWORK
using System.Security.AccessControl;
using System.Security.Principal;
#endif

namespace MoldSign.Core;

internal static class LegacyPinFileAccess
{
    internal static void Secure(string path, bool directory)
    {
#if NETFRAMEWORK
        using var identity = WindowsIdentity.GetCurrent();
        var sid = identity.User ?? throw new SecurityException("Current-user storage is unavailable.");
        if (directory && !Directory.Exists(path))
        {
            var security = new DirectorySecurity();
            security.SetOwner(sid);
            security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
            security.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            Directory.CreateDirectory(path, security);
        }
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new SecurityException("Saved PIN storage cannot use links.");
        FileSystemSecurity access = directory
            ? (FileSystemSecurity)Directory.GetAccessControl(path, AccessControlSections.Owner | AccessControlSections.Access)
            : File.GetAccessControl(path, AccessControlSections.Owner | AccessControlSections.Access);
        if (!sid.Equals(access.GetOwner(typeof(SecurityIdentifier))))
            throw new SecurityException("Saved PIN storage belongs to another account.");
        // A file just created in our protected directory already inherits this one rule.
        // Seal it explicitly too so moving the directory never broadens access.
        access.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        foreach (FileSystemAccessRule rule in access.GetAccessRules(true, false, typeof(SecurityIdentifier)))
            access.RemoveAccessRuleSpecific(rule);
        access.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl,
            directory ? InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit : InheritanceFlags.None,
            PropagationFlags.None, AccessControlType.Allow));
        if (directory) Directory.SetAccessControl(path, (DirectorySecurity)access);
        else File.SetAccessControl(path, (FileSecurity)access);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    internal static void WriteNew(string path, byte[] bytes, Action<string, bool> secure)
    {
#if NETFRAMEWORK
        using var identity = WindowsIdentity.GetCurrent();
        var sid = identity.User ?? throw new SecurityException("Current-user storage is unavailable.");
        var access = new FileSecurity();
        access.SetOwner(sid);
        access.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        access.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl, AccessControlType.Allow));
        using (var file = new FileStream(path, FileMode.CreateNew, FileSystemRights.FullControl, FileShare.None,
                   4096, FileOptions.WriteThrough, access))
#else
        using (var file = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
#endif
        {
            file.Write(bytes, 0, bytes.Length);
            file.Flush(flushToDisk: true);
        }
        secure(path, false);
    }
}
