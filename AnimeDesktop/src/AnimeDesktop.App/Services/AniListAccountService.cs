using System.Diagnostics;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using AnimeDesktop_App.Configuration;

namespace AnimeDesktop_App.Services;

public sealed class AniListAccountService
{
    private const string AuthorizeEndpoint = "https://anilist.co/api/v2/oauth/authorize";
    private const string TokenEndpoint = "https://anilist.co/api/v2/oauth/token";
    private const string GraphQlEndpoint = "https://graphql.anilist.co";
    private const int CallbackPort = 47621;
    private const int MaximumHeaderBytes = 16 * 1024;
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(20) };
    private readonly SecureAniListTokenStore _tokenStore = new();
    private readonly SecureAniListClientSecretStore _secretStore = new();

    public bool IsLinked => _tokenStore.HasToken;

    public string? LinkedUserName =>
        File.Exists(Path.Combine(AppSettings.AppDataDirectory, "anilist-account-name.txt"))
            ? File.ReadAllText(Path.Combine(AppSettings.AppDataDirectory, "anilist-account-name.txt")).Trim()
            : null;

    public string? GetAccessToken() => _tokenStore.Read();

    public string? GetClientSecret() => _secretStore.Read();

    public void SaveClientSecret(string secret) => _secretStore.Save(secret);

    public async Task<string> ConnectAsync(
        string clientId,
        string clientSecret,
        CancellationToken cancellationToken = default)
    {
        if (!int.TryParse(clientId, out _))
            throw new InvalidOperationException("Enter the numeric Client ID from your AniList developer app.");
        if (string.IsNullOrWhiteSpace(clientSecret))
            throw new InvalidOperationException("Enter the Client Secret from your AniList developer app.");

        var state = Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
        var callback = new Uri(AppSettings.AniListRedirectUri);
        var listener = new TcpListener(System.Net.IPAddress.Loopback, CallbackPort);
        listener.Start(4);

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromMinutes(5));

        try
        {
            var authorizeUri = new UriBuilder(AuthorizeEndpoint)
            {
                Query = string.Join("&", new[]
                {
                    $"client_id={Uri.EscapeDataString(clientId)}",
                    $"redirect_uri={Uri.EscapeDataString(callback.AbsoluteUri)}",
                    "response_type=code",
                    $"state={Uri.EscapeDataString(state)}"
                })
            };

            Process.Start(new ProcessStartInfo(authorizeUri.Uri.AbsoluteUri) { UseShellExecute = true });
            string? code = null;
            while (!timeout.IsCancellationRequested && code is null)
            {
                using var client = await listener.AcceptTcpClientAsync(timeout.Token);
                code = await ReadAuthorizationCodeAsync(client, state, timeout.Token);
            }

            if (string.IsNullOrWhiteSpace(code))
                throw new TimeoutException(
                    $"AniList did not return to Mangazine. Set your AniList app's Redirect URL to exactly {AppSettings.AniListRedirectUri}, then try again.");

            var accessToken = await ExchangeCodeAsync(clientId, clientSecret, callback.AbsoluteUri, code, timeout.Token);
            _tokenStore.Save(accessToken);
            try
            {
                var userName = await GetViewerNameAsync(accessToken, timeout.Token);
                Directory.CreateDirectory(AppSettings.AppDataDirectory);
                File.WriteAllText(Path.Combine(AppSettings.AppDataDirectory, "anilist-account-name.txt"), userName);
                _secretStore.Save(clientSecret);
                return userName;
            }
            catch
            {
                _tokenStore.Delete();
                throw;
            }
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new TimeoutException(
                $"AniList did not return to Mangazine. Set your AniList app's Redirect URL to exactly {AppSettings.AniListRedirectUri}, then try again.");
        }
        finally
        {
            listener.Stop();
        }
    }

    public void Disconnect()
    {
        _tokenStore.Delete();
        _secretStore.Delete();
        var userPath = Path.Combine(AppSettings.AppDataDirectory, "anilist-account-name.txt");
        if (File.Exists(userPath)) File.Delete(userPath);
    }

    private static async Task<string?> ReadAuthorizationCodeAsync(
        TcpClient client,
        string expectedState,
        CancellationToken cancellationToken)
    {
        await using var stream = client.GetStream();
        using var reader = new StreamReader(stream, Encoding.ASCII, leaveOpen: true);
        var requestLine = await reader.ReadLineAsync(cancellationToken);
        if (string.IsNullOrWhiteSpace(requestLine)) return null;

        var headerBytes = requestLine.Length;
        while (true)
        {
            var line = await reader.ReadLineAsync(cancellationToken);
            if (line is null || line.Length == 0) break;
            headerBytes += line.Length;
            if (headerBytes > MaximumHeaderBytes)
            {
                await WriteResponseAsync(stream, 413, "Request too large", cancellationToken);
                return null;
            }
        }

        var requestParts = requestLine.Split(' ', 3, StringSplitOptions.RemoveEmptyEntries);
        if (requestParts.Length < 2 || requestParts[0] != "GET")
        {
            await WriteResponseAsync(stream, 400, "Invalid AniList callback", cancellationToken);
            return null;
        }

        var target = requestParts[1];
        var path = target.Split('?', 2)[0];
        if (path != "/oauth/callback/")
        {
            await WriteResponseAsync(stream, 404, "Not found", cancellationToken);
            return null;
        }

        var query = ParseQuery(target);
        if (query.TryGetValue("error", out var error))
        {
            await WriteResponseAsync(stream, 400, $"AniList authorization failed: {error}", cancellationToken);
            throw new InvalidOperationException($"AniList authorization failed: {error}");
        }

        if (!query.TryGetValue("code", out var code) || string.IsNullOrWhiteSpace(code))
        {
            await WriteResponseAsync(stream, 400, "AniList did not return an authorization code.", cancellationToken);
            throw new InvalidOperationException("AniList did not return an authorization code.");
        }

        if (!query.TryGetValue("state", out var state)
            || !CryptographicOperations.FixedTimeEquals(
                Encoding.UTF8.GetBytes(expectedState),
                Encoding.UTF8.GetBytes(state)))
        {
            await WriteResponseAsync(stream, 400, "Sign-in verification failed.", cancellationToken);
            throw new InvalidOperationException("AniList sign-in verification failed. Try linking again.");
        }

        await WriteResponseAsync(stream, 200, "Authorization received. Return to Mangazine.", cancellationToken);
        return code;
    }

    private static Dictionary<string, string> ParseQuery(string requestTarget)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        var queryStart = requestTarget.IndexOf('?');
        if (queryStart < 0) return result;
        var query = requestTarget[(queryStart + 1)..];
        foreach (var pair in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var separator = pair.IndexOf('=');
            var key = separator < 0 ? pair : pair[..separator];
            var value = separator < 0 ? string.Empty : pair[(separator + 1)..];
            result[Uri.UnescapeDataString(key.Replace('+', ' '))] = Uri.UnescapeDataString(value.Replace('+', ' '));
        }

        return result;
    }

    private static async Task<string> ExchangeCodeAsync(
        string clientId,
        string clientSecret,
        string redirectUri,
        string code,
        CancellationToken cancellationToken)
    {
        using var response = await Http.PostAsJsonAsync(TokenEndpoint, new TokenRequest(
            "authorization_code", clientId, clientSecret, redirectUri, code), cancellationToken);
        var payload = await response.Content.ReadFromJsonAsync<TokenResponse>(cancellationToken: cancellationToken);
        if (!response.IsSuccessStatusCode)
        {
            var detail = payload?.Message ?? payload?.ErrorDescription ?? payload?.Error ?? "AniList rejected the authorization code.";
            throw new InvalidOperationException(detail);
        }

        return !string.IsNullOrWhiteSpace(payload?.AccessToken)
            ? payload.AccessToken
            : throw new InvalidOperationException("AniList did not return an access token.");
    }

    private static async Task WriteResponseAsync(
        NetworkStream stream,
        int statusCode,
        string body,
        CancellationToken cancellationToken)
    {
        var bodyBytes = Encoding.UTF8.GetBytes(body);
        var phrase = statusCode switch { 200 => "OK", 400 => "Bad Request", 404 => "Not Found", 413 => "Payload Too Large", _ => "Error" };
        var header = Encoding.ASCII.GetBytes(
            $"HTTP/1.1 {statusCode} {phrase}\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {bodyBytes.Length}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n");
        await stream.WriteAsync(header, cancellationToken);
        await stream.WriteAsync(bodyBytes, cancellationToken);
        await stream.FlushAsync(cancellationToken);
    }

    private static async Task<string> GetViewerNameAsync(string accessToken, CancellationToken cancellationToken)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, GraphQlEndpoint)
        {
            Content = JsonContent.Create(new GraphQlRequest("query { Viewer { name } }", new { }))
        };
        request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
        using var response = await Http.SendAsync(request, cancellationToken);
        var payload = await response.Content.ReadFromJsonAsync<ViewerResponse>(cancellationToken: cancellationToken);
        if (!response.IsSuccessStatusCode || string.IsNullOrWhiteSpace(payload?.Data?.Viewer?.Name))
            throw new InvalidOperationException("AniList could not verify the linked account.");
        return payload.Data.Viewer.Name;
    }

    private sealed record TokenRequest(
        [property: JsonPropertyName("grant_type")] string GrantType,
        [property: JsonPropertyName("client_id")] string ClientId,
        [property: JsonPropertyName("client_secret")] string ClientSecret,
        [property: JsonPropertyName("redirect_uri")] string RedirectUri,
        [property: JsonPropertyName("code")] string Code);

    private sealed record GraphQlRequest(string Query, object Variables);

    private sealed class TokenResponse
    {
        [JsonPropertyName("access_token")] public string? AccessToken { get; init; }
        [JsonPropertyName("error")] public string? Error { get; init; }
        [JsonPropertyName("error_description")] public string? ErrorDescription { get; init; }
        [JsonPropertyName("message")] public string? Message { get; init; }
    }

    private sealed class ViewerResponse
    {
        [JsonPropertyName("data")] public ViewerData? Data { get; init; }
    }

    private sealed class ViewerData
    {
        [JsonPropertyName("Viewer")] public Viewer? Viewer { get; init; }
    }

    private sealed class Viewer
    {
        [JsonPropertyName("name")] public string Name { get; init; } = string.Empty;
    }
}
