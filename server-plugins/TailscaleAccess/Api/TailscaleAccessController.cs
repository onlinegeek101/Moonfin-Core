using System.Collections.Concurrent;
using System.Net.Mime;
using System.Security.Cryptography;
using Jellyfin.Plugin.TailscaleAccess.Configuration;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.TailscaleAccess.Api;

/// <summary>
/// The API apps use: read the setup, get a key, download the client library.
/// Admins also make invite links here.
/// </summary>
[ApiController]
[Route("TailscaleAccess")]
[Authorize]
[Produces(MediaTypeNames.Application.Json)]
public class TailscaleAccessController : ControllerBase
{
    /// <summary>The client library's file name in each ABI folder.</summary>
    public const string ClientLibraryName = "libroxytailnet.so";

    /// <summary>The header an app names itself in.</summary>
    public const string AppHeader = "X-Tailscale-Access-App";

    private static readonly string[] _abis = ["arm64-v8a", "armeabi-v7a", "x86_64"];
    private static readonly ConcurrentDictionary<string, (DateTime Stamp, string Sha256, long Size)> _hashCache = new();
    private static readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(20) };

    private readonly ILogger<TailscaleAccessController> _logger;

    public TailscaleAccessController(ILogger<TailscaleAccessController> logger)
    {
        _logger = logger;
    }

    private static PluginConfiguration Config =>
        Plugin.Instance?.Configuration ?? new PluginConfiguration();

    /// <summary>What an app needs to know before turning remote access on.</summary>
    [HttpGet("Info")]
    public ActionResult<object> GetInfo()
    {
        var c = Config;
        if (!IsAllowedApp(c))
        {
            return NotFound();
        }

        var clients = new Dictionary<string, object>();
        foreach (var abi in _abis)
        {
            var file = FindClientLibrary(abi);
            if (file == null)
            {
                continue;
            }

            var (sha, size) = Hash(file);
            clients[abi] = new { sha256 = sha, size, path = $"TailscaleAccess/Client/{abi}" };
        }

        return new
        {
            configured = IsConfigured(c),
            allowed = IsAllowed(c),
            target = c.TargetAddress,
            acceptRoutes = c.AcceptRoutes,
            controlUrl = c.ControlUrl,
            apiVersion = 1,
            clients,
        };
    }

    /// <summary>
    /// A fresh single-use key for this device. The app uses it once to join
    /// and keeps the node's identity after that.
    /// </summary>
    [HttpPost("Enroll")]
    public async Task<ActionResult<object>> Enroll([FromBody] EnrollRequest request, CancellationToken ct)
    {
        var c = Config;
        if (!IsConfigured(c))
        {
            return Problem("Tailscale Access isn't set up on this server yet.", statusCode: StatusCodes.Status409Conflict);
        }

        if (!IsAllowedApp(c))
        {
            return NotFound();
        }

        if (!IsAllowed(c))
        {
            return Forbid();
        }

        var device = string.IsNullOrWhiteSpace(request.DeviceName) ? "app" : request.DeviceName.Trim();
        var user = User.Identity?.Name ?? "unknown";
        try
        {
            var api = new TailscaleApi(_httpClient);
            var token = await api.GetOAuthTokenAsync(c.OAuthClientId, c.OAuthClientSecret, ct).ConfigureAwait(false);
            var (key, expires) = await api.CreateAuthKeyAsync(
                token,
                SplitTags(c.Tags),
                Math.Clamp(c.KeyExpirySeconds, 60, 86400),
                Describe($"{user} {device}"),
                ct).ConfigureAwait(false);
            _logger.LogInformation("Tailscale Access: issued a key to {User} for {Device}", user, device);
            return new
            {
                authKey = key,
                expires,
                target = c.TargetAddress,
                acceptRoutes = c.AcceptRoutes,
                controlUrl = c.ControlUrl,
            };
        }
        catch (Exception e) when (e is TailscaleApiException or HttpRequestException or TaskCanceledException)
        {
            _logger.LogWarning("Tailscale Access: key request failed: {Message}", e.Message);
            return Problem(e.Message, statusCode: StatusCodes.Status502BadGateway);
        }
    }

    /// <summary>The client library for one Android ABI.</summary>
    [HttpGet("Client/{abi}")]
    [Produces(MediaTypeNames.Application.Octet)]
    public ActionResult GetClient([FromRoute] string abi)
    {
        var c = Config;
        if (!_abis.Contains(abi) || !IsAllowedApp(c) || !IsAllowed(c))
        {
            return NotFound();
        }

        var file = FindClientLibrary(abi);
        if (file == null)
        {
            return NotFound();
        }

        var (sha, _) = Hash(file);
        Response.Headers["X-Sha256"] = sha;
        return PhysicalFile(file, MediaTypeNames.Application.Octet, ClientLibraryName);
    }

    /// <summary>
    /// A device-sharing invite link for people who use the official Tailscale
    /// app, e.g. on an iPhone running the web app.
    /// </summary>
    [HttpPost("Invite")]
    [Authorize(Policy = "RequiresElevation")]
    public async Task<ActionResult<object>> Invite([FromBody] InviteRequest request, CancellationToken ct)
    {
        var c = Config;
        if (string.IsNullOrWhiteSpace(c.ApiAccessToken))
        {
            return Problem("Add a Tailscale API access token in the plugin settings first.", statusCode: StatusCodes.Status409Conflict);
        }

        var deviceName = string.IsNullOrWhiteSpace(c.ShareDeviceName) ? TargetHost(c.TargetAddress) : c.ShareDeviceName.Trim();
        if (string.IsNullOrEmpty(deviceName))
        {
            return Problem("Set the device to share in the plugin settings.", statusCode: StatusCodes.Status409Conflict);
        }

        try
        {
            var api = new TailscaleApi(_httpClient);
            var id = await api.FindDeviceIdAsync(c.ApiAccessToken, deviceName, ct).ConfigureAwait(false);
            var url = await api.CreateDeviceInviteAsync(c.ApiAccessToken, id, request.Email, request.MultiUse, ct).ConfigureAwait(false);
            return new { inviteUrl = url, device = deviceName };
        }
        catch (Exception e) when (e is TailscaleApiException or HttpRequestException or TaskCanceledException)
        {
            _logger.LogWarning("Tailscale Access: invite failed: {Message}", e.Message);
            return Problem(e.Message, statusCode: StatusCodes.Status502BadGateway);
        }
    }

    private static bool IsConfigured(PluginConfiguration c) =>
        !string.IsNullOrWhiteSpace(c.OAuthClientId)
        && !string.IsNullOrWhiteSpace(c.OAuthClientSecret)
        && !string.IsNullOrWhiteSpace(c.TargetAddress)
        && SplitTags(c.Tags).Count > 0;

    // Other apps (stock Moonfin, Jellyfin web, Infuse...) get a 404, as if
    // the plugin weren't installed. The header is self-reported, so this
    // keeps the feature to Roxy rather than defending against a hostile
    // client: that is the tailnet policy's job (tag:roxy reaches Jellyfin's
    // port and nothing else).
    private bool IsAllowedApp(PluginConfiguration c)
    {
        var allowed = c.AllowedApps
            .Split([' ', ','], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (allowed.Length == 0)
        {
            return true;
        }

        var app = Request.Headers[AppHeader].ToString().Trim();
        return app.Length > 0 && allowed.Contains(app, StringComparer.OrdinalIgnoreCase);
    }

    private bool IsAllowed(PluginConfiguration c)
    {
        if (c.AllowedUserIds.Length == 0)
        {
            return true;
        }

        var id = User.Claims.FirstOrDefault(x => x.Type == "Jellyfin-UserId")?.Value;
        return Guid.TryParse(id, out var g)
            && c.AllowedUserIds.Any(a => Guid.TryParse(a, out var ag) && ag == g);
    }

    private static List<string> SplitTags(string tags) =>
        tags.Split([' ', ','], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(t => t.StartsWith("tag:", StringComparison.Ordinal) ? t : "tag:" + t)
            .ToList();

    private static string TargetHost(string target)
    {
        var host = target.Trim();
        var colon = host.LastIndexOf(':');
        if (colon > 0)
        {
            host = host[..colon];
        }

        return host.Split('.')[0];
    }

    // Tailscale limits key descriptions to 50 letters, digits, spaces and dashes.
    private static string Describe(string s)
    {
        var clean = new string(s.Select(ch => char.IsLetterOrDigit(ch) || ch == ' ' || ch == '-' ? ch : '-').ToArray());
        return clean.Length > 50 ? clean[..50] : clean;
    }

    /// <summary>
    /// Looks in the plugin's data folder first (where an admin can drop newer
    /// builds), then next to the plugin's DLL (where the release zip puts them).
    /// </summary>
    private static string? FindClientLibrary(string abi)
    {
        var plugin = Plugin.Instance;
        if (plugin == null)
        {
            return null;
        }

        var roots = new[]
        {
            plugin.DataFolderPath,
            Path.GetDirectoryName(plugin.AssemblyFilePath) ?? string.Empty,
        };
        foreach (var root in roots)
        {
            var file = Path.Combine(root, "clients", abi, ClientLibraryName);
            if (System.IO.File.Exists(file))
            {
                return file;
            }
        }

        return null;
    }

    private static (string Sha256, long Size) Hash(string file)
    {
        var info = new FileInfo(file);
        var stamp = info.LastWriteTimeUtc;
        if (_hashCache.TryGetValue(file, out var hit) && hit.Stamp == stamp)
        {
            return (hit.Sha256, hit.Size);
        }

        using var stream = System.IO.File.OpenRead(file);
        var sha = Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
        _hashCache[file] = (stamp, sha, info.Length);
        return (sha, info.Length);
    }
}

public class EnrollRequest
{
    public string? DeviceName { get; set; }
}

public class InviteRequest
{
    public string? Email { get; set; }

    public bool MultiUse { get; set; }
}
