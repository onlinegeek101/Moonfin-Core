using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Jellyfin.Plugin.TailscaleAccess;

/// <summary>The few Tailscale API calls the plugin makes.</summary>
public sealed class TailscaleApi
{
    private const string Base = "https://api.tailscale.com/api/v2";

    private readonly HttpClient _http;

    public TailscaleApi(HttpClient http) => _http = http;

    /// <summary>OAuth client-credentials exchange. Tokens last an hour.</summary>
    public async Task<string> GetOAuthTokenAsync(string clientId, string clientSecret, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, Base + "/oauth/token")
        {
            Content = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["client_id"] = clientId,
                ["client_secret"] = clientSecret,
                ["grant_type"] = "client_credentials",
            }),
        };
        using var res = await _http.SendAsync(req, ct).ConfigureAwait(false);
        await EnsureOk(res, "OAuth token", ct).ConfigureAwait(false);
        var body = await res.Content.ReadFromJsonAsync<JsonObject>(ct).ConfigureAwait(false);
        return body?["access_token"]?.GetValue<string>()
            ?? throw new TailscaleApiException("OAuth token: no access_token in reply");
    }

    /// <summary>
    /// A single-use, pre-approved, tagged key. Tagged devices don't expire,
    /// so the app keeps working without signing in again.
    /// </summary>
    public async Task<(string Key, DateTimeOffset? Expires)> CreateAuthKeyAsync(
        string token, IReadOnlyList<string> tags, int expirySeconds, string description, CancellationToken ct)
    {
        var payload = new JsonObject
        {
            ["capabilities"] = new JsonObject
            {
                ["devices"] = new JsonObject
                {
                    ["create"] = new JsonObject
                    {
                        ["reusable"] = false,
                        ["ephemeral"] = false,
                        ["preauthorized"] = true,
                        ["tags"] = new JsonArray(tags.Select(t => (JsonNode)JsonValue.Create(t)!).ToArray()),
                    },
                },
            },
            ["expirySeconds"] = expirySeconds,
            ["description"] = description,
        };
        using var req = new HttpRequestMessage(HttpMethod.Post, Base + "/tailnet/-/keys")
        {
            Content = new StringContent(payload.ToJsonString(), Encoding.UTF8, "application/json"),
        };
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        using var res = await _http.SendAsync(req, ct).ConfigureAwait(false);
        await EnsureOk(res, "create key", ct).ConfigureAwait(false);
        var body = await res.Content.ReadFromJsonAsync<JsonObject>(ct).ConfigureAwait(false);
        var key = body?["key"]?.GetValue<string>()
            ?? throw new TailscaleApiException("create key: no key in reply");
        DateTimeOffset? expires = DateTimeOffset.TryParse(body?["expires"]?.GetValue<string>(), out var e) ? e : null;
        return (key, expires);
    }

    /// <summary>The device id (nodeId) of the tailnet device called <paramref name="hostname"/>.</summary>
    public async Task<string> FindDeviceIdAsync(string token, string hostname, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, Base + "/tailnet/-/devices");
        req.Headers.Authorization = BasicToken(token);
        using var res = await _http.SendAsync(req, ct).ConfigureAwait(false);
        await EnsureOk(res, "list devices", ct).ConfigureAwait(false);
        var body = await res.Content.ReadFromJsonAsync<JsonObject>(ct).ConfigureAwait(false);
        foreach (var d in body?["devices"]?.AsArray() ?? [])
        {
            var host = d?["hostname"]?.GetValue<string>();
            var name = d?["name"]?.GetValue<string>(); // holonet.tailXXXX.ts.net
            if (string.Equals(host, hostname, StringComparison.OrdinalIgnoreCase)
                || (name != null && name.Split('.')[0].Equals(hostname, StringComparison.OrdinalIgnoreCase)))
            {
                return d?["nodeId"]?.GetValue<string>() ?? d?["id"]?.GetValue<string>()
                    ?? throw new TailscaleApiException("list devices: device has no id");
            }
        }

        throw new TailscaleApiException($"No tailnet device named \"{hostname}\"");
    }

    /// <summary>
    /// A device-sharing invite link. Whoever opens it (signed in to any
    /// Tailscale account) gets this one device in their Tailscale app.
    /// </summary>
    public async Task<string> CreateDeviceInviteAsync(string token, string deviceId, string? email, bool multiUse, CancellationToken ct)
    {
        var one = new JsonObject { ["multiUse"] = multiUse, ["allowExitNode"] = false };
        if (!string.IsNullOrWhiteSpace(email))
        {
            one["email"] = email;
        }

        using var req = new HttpRequestMessage(HttpMethod.Post, $"{Base}/device/{Uri.EscapeDataString(deviceId)}/device-invites")
        {
            Content = new StringContent(new JsonArray(one).ToJsonString(), Encoding.UTF8, "application/json"),
        };
        req.Headers.Authorization = BasicToken(token);
        using var res = await _http.SendAsync(req, ct).ConfigureAwait(false);
        await EnsureOk(res, "create invite", ct).ConfigureAwait(false);
        var node = await res.Content.ReadFromJsonAsync<JsonNode>(ct).ConfigureAwait(false);
        var first = node is JsonArray arr ? arr.FirstOrDefault() : node;
        return first?["inviteUrl"]?.GetValue<string>()
            ?? throw new TailscaleApiException("create invite: no inviteUrl in reply");
    }

    // API access tokens go as basic auth with an empty password, which works
    // for both "tskey-api-" tokens and OAuth access tokens.
    private static AuthenticationHeaderValue BasicToken(string token) =>
        new("Basic", Convert.ToBase64String(Encoding.UTF8.GetBytes(token + ":")));

    private static async Task EnsureOk(HttpResponseMessage res, string what, CancellationToken ct)
    {
        if (res.IsSuccessStatusCode)
        {
            return;
        }

        var text = await res.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        string? message = null;
        try
        {
            message = JsonNode.Parse(text)?["message"]?.GetValue<string>();
        }
        catch (JsonException)
        {
        }

        throw new TailscaleApiException($"{what}: HTTP {(int)res.StatusCode} {message ?? string.Empty}".Trim());
    }
}

public sealed class TailscaleApiException(string message) : Exception(message);
