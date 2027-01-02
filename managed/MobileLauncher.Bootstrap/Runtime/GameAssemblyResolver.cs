using System.Collections.Concurrent;
using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Runtime.Loader;

namespace MobileLauncher.Bootstrap.Runtime;

/// <summary>Resolves game dependencies while keeping launcher detours isolated from release copies.</summary>
public sealed class GameAssemblyResolver : IDisposable
{
    private readonly ConcurrentDictionary<string, AssemblyName?> _identities = new(StringComparer.Ordinal);
    private readonly string _assemblyDirectory;
    private readonly string? _compatibilityDirectory;
    private readonly string? _overrideDirectory;
    private readonly Lazy<IReadOnlyDictionary<string, string[]>> _assemblyIndex;

    public GameAssemblyResolver(
        string assemblyDirectory,
        string? compatibilityDirectory = null,
        string? overrideDirectory = null)
    {
        _assemblyDirectory = Path.GetFullPath(assemblyDirectory);
        _compatibilityDirectory = compatibilityDirectory;
        _overrideDirectory = string.IsNullOrWhiteSpace(overrideDirectory)
            ? null
            : Path.GetFullPath(overrideDirectory);
        _assemblyIndex = new Lazy<IReadOnlyDictionary<string, string[]>>(
            () => BuildAssemblyIndex(Path.Combine(_assemblyDirectory, "Libraries")),
            LazyThreadSafetyMode.ExecutionAndPublication);
        AssemblyLoadContext.Default.Resolving += OnResolving;
        AppDomain.CurrentDomain.AssemblyResolve += OnAssemblyResolve;
    }

    internal string? FindAssemblyPath(AssemblyName requestedAssembly)
    {
        var name = requestedAssembly.Name;
        if (string.IsNullOrWhiteSpace(name) || name.AsSpan().IndexOfAny('/', '\\', ':') >= 0)
            return null;

        string? fallback = null;
        var token = requestedAssembly.GetPublicKeyToken();
        foreach (string path in Candidates(name + ".dll"))
        {
            var actual = _identities.GetOrAdd(path, ReadIdentity);
            if (actual is null || !string.Equals(actual.Name, name, StringComparison.OrdinalIgnoreCase))
                continue;
            if (token is { Length: > 0 } && !token.AsSpan().SequenceEqual(actual.GetPublicKeyToken()))
                continue;
            if (requestedAssembly.Version is null or { Major: 0, Minor: 0, Build: 0, Revision: 0 } ||
                requestedAssembly.Version == actual.Version)
                return path;
            fallback ??= path;
        }
        return fallback;
    }

    private IEnumerable<string> Candidates(string file)
    {
        // A cache hit should not enumerate the imported release at all.
        foreach (var root in new[] { _overrideDirectory, _compatibilityDirectory, _assemblyDirectory })
        {
            if (string.IsNullOrWhiteSpace(root)) continue;
            string path = Path.Combine(root, file);
            if (File.Exists(path)) yield return path;
        }
        if (_assemblyIndex.Value.TryGetValue(file, out var paths))
            foreach (string path in paths) yield return path;
    }

    private Assembly? OnResolving(AssemblyLoadContext context, AssemblyName requestedAssembly)
    {
        var path = FindAssemblyPath(requestedAssembly);
        if (path is null)
        {
            return null;
        }

        Console.WriteLine($"[MobileLauncher.Bootstrap] Resolved {requestedAssembly.FullName} from {path}");
        return context.LoadFromAssemblyPath(path);
    }

    private Assembly? OnAssemblyResolve(object? sender, ResolveEventArgs args) =>
        OnResolving(AssemblyLoadContext.Default, new AssemblyName(args.Name));

    public void Dispose()
    {
        AssemblyLoadContext.Default.Resolving -= OnResolving;
        AppDomain.CurrentDomain.AssemblyResolve -= OnAssemblyResolve;
    }

    private static IReadOnlyDictionary<string, string[]> BuildAssemblyIndex(string libraryDirectory)
    {
        if (!Directory.Exists(libraryDirectory))
        {
            return new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase);
        }

        bool ios = IsIosRuntime();
        bool android = IsAndroidRuntime();
        return Directory.EnumerateFiles(libraryDirectory, "*.dll", SearchOption.AllDirectories)
            .Select(path => (Path: path, Rank: Rank(Path.GetRelativePath(libraryDirectory, path), ios, android)))
            .Where(item => item.Rank >= 0)
            .GroupBy(item => Path.GetFileName(item.Path), StringComparer.OrdinalIgnoreCase)
            .ToDictionary(group => group.Key, group => group.OrderBy(item => item.Rank)
                .ThenBy(item => item.Path, StringComparer.Ordinal).Select(item => item.Path).ToArray(),
                StringComparer.OrdinalIgnoreCase);
    }

    private static int Rank(string relativePath, bool ios, bool android)
    {
        string[] parts = relativePath.ToLowerInvariant().Split(Path.DirectorySeparatorChar);
        if (parts.Contains("ref") || parts.Contains("native")) return -1;
        int runtime = Array.IndexOf(parts, "runtimes");
        if (runtime < 0 || runtime + 1 >= parts.Length) return 2;
        string rid = parts[runtime + 1];
        if (!ios) return android && rid == "linux" ? 0 : 1;
        // Never prefer a Windows implementation to a portable one on iOS.
        return rid switch
        {
            "ios" or "ios-arm64" => 0,
            "unix" or "unix-arm64" => 1,
            "osx" or "osx-arm64" => 3,
            _ => -1
        };
    }

    private static bool IsAndroidRuntime()
    {
        return OperatingSystem.IsAndroid() ||
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("ANDROID_ROOT"));
    }

    private static bool IsIosRuntime()
    {
        return OperatingSystem.IsIOS() ||
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("TML_IOS"));
    }

    // Read metadata only. Loading the whole release into throwaway contexts
    // can allocate tens of MiB before the first game dependency is requested.
    private static AssemblyName? ReadIdentity(string path)
    {
        try
        {
            using var pe = new PEReader(File.OpenRead(path), PEStreamOptions.PrefetchMetadata);
            if (!pe.HasMetadata) return null;
            var reader = pe.GetMetadataReader();
            if (!reader.IsAssembly) return null;
            var definition = reader.GetAssemblyDefinition();
            foreach (var handle in definition.GetCustomAttributes())
            {
                var ctor = reader.GetCustomAttribute(handle).Constructor;
                EntityHandle type = ctor.Kind switch
                {
                    HandleKind.MemberReference => reader.GetMemberReference((MemberReferenceHandle)ctor).Parent,
                    HandleKind.MethodDefinition => reader.GetMethodDefinition((MethodDefinitionHandle)ctor).GetDeclaringType(),
                    _ => default
                };
                if (type.IsNil) continue;
                if (type.Kind == HandleKind.TypeReference)
                {
                    var reference = reader.GetTypeReference((TypeReferenceHandle)type);
                    if (IsMarker(reference.Namespace, reference.Name)) return null;
                }
                else if (type.Kind == HandleKind.TypeDefinition)
                {
                    var local = reader.GetTypeDefinition((TypeDefinitionHandle)type);
                    if (IsMarker(local.Namespace, local.Name)) return null;
                }
            }
            return definition.GetAssemblyName();

            bool IsMarker(StringHandle ns, StringHandle name) =>
                reader.StringComparer.Equals(name, "ReferenceAssemblyAttribute") &&
                reader.StringComparer.Equals(ns, "System.Runtime.CompilerServices");
        }
        catch (Exception ex) when (ex is IOException or BadImageFormatException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}
